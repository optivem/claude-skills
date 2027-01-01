#!/usr/bin/env bash
# Whether a commit's files belong to the ticket it names (optivem/claude-skills#974). guard-shell.sh runs it with the
# PreToolUse hook JSON on stdin. A commit command is `gh optivem commit`, or any command with `--paths`, `--yes` and
# `--repo` (a custom commitCommand). The files being committed (`--paths`, `--paths-from`; neither: the changed tracked
# files) are compared with the `Touches:` line of each `<owner>/<repo>#N` in its arguments; a directory or glob covers
# the files under it. `.` and a glob in `--paths` stand for the changed files they match; a rename counts under both
# names.
# Exit 2, both lists on stdout: no named ticket overlaps. When a ticket can't be judged (unreadable, or of another
# repo), only the tickets in the message's first line decide: all of them judged, without overlap. Exit 0: a ticket
# overlaps or has no `Touches:` line, or there is nothing to check (no ticket named; only LAYOUT.md, README.md,
# CONTRIBUTING.md and .claude-plugin/plugin.json, the run's docs and version-bump commits; an `Acceptance test:`
# commit). What can't be checked (a variable, `$(...)` or braces in `--paths`, a failed awk, git or gh call) exits 0
# with a note on stdout.
# Tests: scripts/tests/commit-scope.test.sh.
set -uo pipefail
set -f
shopt -s extglob
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"
export OPTIVEM_GH_WAIT=0   # a PreToolUse hook: a limited call fails at once and is noted, never waited out (#1106)

notes=""
say() { notes+="${notes:+$'\n'}optivem: the commit was not compared with a ticket's Touches line: $1"; }
give_up() { say "$1"; echo "$notes"; exit 0; }

input="$(cat)"
cmd="$(jqr '.tool_input.command // empty' <<<"$input")" || give_up "jq can't read the hook input"
tool="$(jqr '.tool_name // empty' <<<"$input")" || give_up "jq can't read the hook input"
cwd="$(jqr '.cwd // empty' <<<"$input")" || give_up "jq can't read the hook input"

# The command line as words, one per line (a newline inside a word becomes \002), \001 alone after each command.
# Quotes are removed, comments and heredoc bodies are dropped. A quoted "$(...)" stays inside its word; an unquoted
# one is read as commands of its own and leaves `$()` in the outer word, so the outer command stays whole. An unquoted
# backtick substitution stays inside its word.
words_of() {
  awk -v esc="$1" '
    function put() { if (has) { gsub(/\r/, "", w); gsub(/\n/, "\002", w); buf[lv] = buf[lv] w "\n" }; w = ""; has = 0 }
    function flush() { put(); printf "%s\001\n", buf[lv]; buf[lv] = "" }
    function leave() { flush(); lv--; w = sw[lv] "$()"; has = 1 }
    { s = s $0 "\n" }
    END {
      n = length(s); h = 0; lv = 0
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == esc) { i++; d = substr(s, i, 1); if (d != "\n") { w = w d; has = 1 } }
        else if (c == "$" && substr(s, i + 1, 1) == "(") { sw[lv] = w; lv++; par[lv] = 0; w = ""; has = 0; i++ }
        else if (c == ")" && lv > 0 && par[lv] == 0) leave()
        else if (c == "`") { has = 1; w = w c; for (i++; i <= n; i++) { d = substr(s, i, 1); w = w d; if (d == "`") break } }
        else if (c == "\047") { has = 1; for (i++; i <= n && (d = substr(s, i, 1)) != "\047"; i++) w = w d }
        else if (c == "\"") {
          has = 1; depth = 0
          for (i++; i <= n; i++) {
            d = substr(s, i, 1)
            if (d == esc) { i++; w = w substr(s, i, 1); continue }
            if (depth == 0 && d == "\"") break
            if (d == "$" && substr(s, i + 1, 1) == "(") { depth++; w = w "$("; i++; continue }
            if (depth > 0 && d == "(") depth++
            if (depth > 0 && d == ")") depth--
            w = w d
          }
        }
        else if (c == "#" && !has) { while (i < n && substr(s, i + 1, 1) != "\n") i++ }
        else if (substr(s, i, 3) == "<<<") { put(); i += 2 }
        else if (substr(s, i, 2) == "<<") {
          put(); rest = substr(s, i + 2)
          if (match(rest, /^-?[ \t]*[\047"\\]?[A-Za-z_][A-Za-z0-9_]*[\047"]?/)) {
            word = substr(rest, 1, RLENGTH); gsub(/^-?[ \t]*|[\047"\\]/, "", word); end[++h] = word
          }
          i += 1 + (RLENGTH > 0 ? RLENGTH : 0)
        }
        else if (c == " " || c == "\t" || c == "\r") put()
        else if (index(";&|()\n", c)) {
          if (c == "(") par[lv]++
          if (c == ")") par[lv]--
          flush()
          if (c == "\n" && h > 0) {
            for (k = 1; k <= h; k++)
              while (i < n) {
                rest = substr(s, i + 1); p = index(rest, "\n"); line = substr(rest, 1, p - 1); i += p
                sub(/\r$/, "", line); sub(/^\t+/, "", line)
                if (line == end[k]) break
              }
            h = 0
          }
        }
        else { w = w c; has = 1 }
      }
      while (lv > 0) leave()
      flush()
    }'
}

# The first line of a message word: blank lines, a here-string `@` and a `$(cat <<...` opener are not it.
first_line() {
  local l rest="$1"$'\002'
  while [ -n "$rest" ]; do
    l="${rest%%$'\002'*}"; rest="${rest#*$'\002'}"
    [[ "$l" =~ ^[[:space:]]*(@|\$\(cat[[:space:]]*\<\<.*)?[[:space:]]*$ ]] || { printf '%s' "$l"; return; }
  done
}

# git in $dir, quiet; the caller reads the exit status.
gitd() { git -C "$dir" -c core.quotepath=false "$@" 2>/dev/null; }

# One command's words: compare when it commits and names a ticket. Exits 2 itself on no overlap.
check_command() {
  local -a w=("$@") paths=() refs=() words=()
  local i n=$# a val optivem=0 yes=0 repo="" listed=0 from="" untracked=0 text="" head="" unread="" all
  local dir ref list others line t f g p shown="" unjudged=""
  local -a why=()
  for ((i = 0; i + 2 < n; i++)); do
    [ "${w[i]}" = gh ] && [ "${w[i+1]}" = optivem ] && [ "${w[i+2]}" = commit ] && optivem=1
  done
  for ((i = 0; i < n; i++)); do
    a="${w[i]}" val=""
    case "$a" in
      --paths=*|--paths-from=*|--repo=*) val="${a#*=}"; a="${a%%=*}" ;;
      --paths|--paths-from|--repo|--trailer) i=$((i + 1)); val="${w[i]:-}" ;;
      --workspace*) continue ;;
    esac
    case "$a" in
      --paths)
        listed=1
        case "$val" in
          *'$'*|*'`'*) unread="--paths holds a shell variable or substitution (${val//$'\002'/ })" ;;
          *'{'*'}'*) unread="--paths holds braces (${val//$'\002'/ })" ;;
        esac
        val="${val//$'\002'/ }"; read -r -d '' -a p <<<"${val//,/ }" || true; paths+=("${p[@]:-}") ;;
      --paths-from) listed=1; from="$val" ;;
      --repo) repo="$val" ;;
      --trailer) ;;
      --yes) yes=1 ;;
      --include-untracked) untracked=1 ;;
      *) text+=" $a"; words+=("$a") ;;
    esac
  done
  [ "$optivem" = 1 ] || { [ "$listed" = 1 ] && [ "$yes" = 1 ] && [ -n "$repo" ]; } || return 0
  while [[ "$text" =~ [A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+ ]]; do
    ref="${BASH_REMATCH[0]}"; text="${text#*"$ref"}"
    [[ " ${refs[*]:-} " == *" $ref "* ]] || refs+=("$ref")
  done
  [ ${#refs[@]} -gt 0 ] || return 0
  all="${w[*]}"
  [[ " ${all//$'\002'/ } " != *" Acceptance test: "* ]] || return 0
  [ -z "$unread" ] || { say "$unread"; return 0; }
  for a in "${words[@]:-}"; do head+=" $(first_line "$a")"; done  # only now: a subshell per word

  dir="$cwd"
  if [ -n "$repo" ] && [ -d "$repo" ]; then dir="$repo"; fi
  if [ -n "$from" ]; then
    case "$from" in /*|[A-Za-z]:*) ;; *) from="$dir/$from" ;; esac
    [ -f "$from" ] || { say "--paths-from $from can't be read"; return 0; }
    list="$(tr -d '\r' <"$from")" || { say "--paths-from $from can't be read"; return 0; }
    mapfile -t p <<<"$list"; paths+=("${p[@]:-}")
  fi
  if [ "$listed" = 0 ]; then
    [ -z "$repo" ] || [ -d "$repo" ] || { say "the files of repo $repo can't be told"; return 0; }
    list="$(gitd diff --name-only --no-renames HEAD)" || { say "git can't list the changed files of $dir"; return 0; }
    if [ "$untracked" = 1 ]; then
      others="$(gitd ls-files --full-name --others --exclude-standard)" || { say "git can't list the untracked files of $dir"; return 0; }
      list+=$'\n'"$others"
    fi
    mapfile -t paths <<<"${list//$'\r'/}"
  fi
  local -a files=()
  for f in "${paths[@]:-}"; do
    [ -n "$f" ] || continue
    f="${f//\\//}"; g="${dir//\\//}"; f="${f%/}"; [ "$f" != "$g" ] || f=.
    f="${f#"$g"/}"; f="${f#./}"; [ -n "$f" ] || f=.
    if [ "$listed" = 1 ] && { [ "$f" = . ] || [[ "$f" == *[*?[]* ]]; }; then
      list="$(gitd diff --name-only --no-renames HEAD -- "$f")" && others="$(gitd ls-files --full-name --others --exclude-standard -- "$f")" \
        || { say "git can't list the files of $f in $dir"; return 0; }
      list+="${others:+$'\n'$others}"; list="${list#$'\n'}"
      [ -n "$list" ] || { say "$f matches no changed file of $dir"; return 0; }
      mapfile -t p <<<"${list//$'\r'/}"; files+=("${p[@]}")
    else
      files+=("$f")
    fi
  done
  local other=0
  for f in "${files[@]:-}"; do
    case "$f" in ''|LAYOUT.md|README.md|CONTRIBUTING.md|.claude-plugin/plugin.json) ;; *) other=1 ;; esac
  done
  [ "$other" = 1 ] || return 0

  local origin=""
  origin="$(gitd remote get-url origin)" || { say "git can't tell the origin repo of $dir"; return 0; }
  [[ "$origin" =~ github\.com[:/]([^/]+/[^/]+)$ ]] && origin="${BASH_REMATCH[1]%.git}" || origin=""
  for ref in "${refs[@]}"; do
    if [ -n "$origin" ] && [[ "${ref,,}" != "${origin,,}#"* ]]; then
      unjudged+=" $ref "; why+=("$ref is a ticket of another repo than $origin"); continue
    fi
    line="$(OPTIVEM_GH_TIMEOUT=8 gh_t api "repos/${ref%%#*}/issues/${ref#*#}" --jq '.body // ""' 2>"$errf")" \
      || { unjudged+=" $ref "; why+=("$ref can't be read ($(tail -n1 "$errf" | tr -d '\r'))"); continue; }
    line="$(touches_line <<<"$line")"
    t="$(touches_words "$line")" || { unjudged+=" $ref "; why+=("awk can't read the Touches line of $ref"); continue; }
    [ -n "$t" ] || return 0
    local -a globs=()
    read -r -a globs <<<"$t"
    for f in "${files[@]}"; do
      for p in "${globs[@]}"; do
        p="${p%%::*}"; p="${p#./}"; p="${p//\*\*\//\*}"  # `**/` is any number of directories, none too (`*` crosses `/` here)
        # The file is the entry, is under it (a directory or glob), or is a directory around it.
        # shellcheck disable=SC2053
        if [[ "$f" == $p || "$f" == $p/* || "$p" == "$f"/* || "$f" == */$p ]]; then return 0; fi
      done
    done
    shown+=$'\n'"  $ref Touches: $t"
  done
  # Block when every ticket was judged, or else when the first line's tickets all were; else pass with the reasons.
  if [ -n "$unjudged" ]; then
    local decides=0
    for ref in "${refs[@]}"; do
      [[ " $head " =~ [^A-Za-z0-9_.-]"$ref"[^0-9] ]] || continue
      if [[ "$unjudged" == *" $ref "* ]]; then decides=0; break; fi
      decides=1
    done
    if [ "$decides" = 0 ] || [ -z "$shown" ]; then for t in "${why[@]}"; do say "$t"; done; return 0; fi
  fi
  printf '%s\n' "commit stopped: none of its files are in the \`Touches:\` line of the ticket it names (optivem/claude-skills#974).
  committed: ${files[*]}$shown
Go on: put the right ticket number in the message. When these files are that ticket's work (a small edit of the final pass too), add the file to the ticket's Touches line and commit again (a worker reports this as a blocker)."
  exit 2
}

esc='\'
[ "$tool" != PowerShell ] || esc='`'
command_words=()
words="$(printf '%s' "$cmd" | words_of "$esc")" || give_up "awk can't read the command line"
while IFS= read -r word; do
  if [ "$word" = $'\001' ]; then
    [ ${#command_words[@]} -eq 0 ] || check_command "${command_words[@]}"
    command_words=()
  else
    command_words+=("$word")
  fi
done <<<"$words"
[ -z "$notes" ] || echo "$notes"
exit 0
