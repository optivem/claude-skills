#!/usr/bin/env bash
# Whether a commit's files belong to the ticket it names (optivem/claude-skills#974). guard-shell.sh runs it with the
# PreToolUse hook JSON on stdin. A commit command is `gh optivem commit`, or any command with `--paths`, `--yes` and
# `--repo` (a custom commitCommand). The files being committed (`--paths`, `--paths-from`; neither: the changed tracked
# files) are compared with the `Touches:` line of each `<owner>/<repo>#N` in its arguments; a directory or glob covers
# the files under it.
# Exit 2, both lists on stdout: no named ticket overlaps. Exit 0: a ticket overlaps or has no `Touches:` line, or there
# is nothing to check (no ticket named; only LAYOUT.md, README.md and .claude-plugin/plugin.json, the run's docs-row
# and version-bump commits; an `Acceptance test:` commit). What can't be checked (a ticket that can't be read, one of
# another repo, files that can't be told) exits 0 with a note on stdout.
# Tests: scripts/tests/commit-scope.test.sh.
set -uo pipefail
set -f
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"

input="$(cat)"
cmd="$(jqr '.tool_input.command // empty' <<<"$input")"
tool="$(jqr '.tool_name // empty' <<<"$input")"
cwd="$(jqr '.cwd // empty' <<<"$input")"

# The command line as words, one per line (newlines inside a word become spaces), \001 alone between two commands.
# Quotes are removed, a "$(...)" stays inside its word, comments and heredoc bodies are dropped.
words_of() {
  awk -v esc="$1" '
    function put() { if (has) { gsub(/[\n\r]/, " ", w); print w }; w = ""; has = 0 }
    { s = s $0 "\n" }
    END {
      n = length(s); h = 0
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (c == esc) { i++; d = substr(s, i, 1); if (d != "\n") { w = w d; has = 1 } }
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
          put(); print "\001"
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
      put()
    }'
}

notes=""
say() { notes+="${notes:+$'\n'}optivem: the commit was not compared with a ticket's Touches line: $1"; }

# One command's words: compare when it commits and names a ticket. Exits 2 itself on no overlap.
check_command() {
  local -a w=("$@") paths=() refs=()
  local i n=$# a val optivem=0 yes=0 repo="" listed=0 from="" untracked=0 text="" dir ref list line t f p hit="" shown=""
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
      --paths) listed=1; read -r -d '' -a p <<<"${val//,/ }" || true; paths+=("${p[@]:-}") ;;
      --paths-from) listed=1; from="$val" ;;
      --repo) repo="$val" ;;
      --trailer) ;;
      --yes) yes=1 ;;
      --include-untracked) untracked=1 ;;
      *) text+=" $a" ;;
    esac
  done
  [ "$optivem" = 1 ] || { [ "$listed" = 1 ] && [ "$yes" = 1 ] && [ -n "$repo" ]; } || return 0
  while [[ "$text" =~ [A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+ ]]; do
    ref="${BASH_REMATCH[0]}"; text="${text#*"$ref"}"
    [[ " ${refs[*]:-} " == *" $ref "* ]] || refs+=("$ref")
  done
  [ ${#refs[@]} -gt 0 ] || return 0
  [[ " ${w[*]} " != *" Acceptance test: "* ]] || return 0

  dir="$cwd"
  if [ -n "$repo" ] && [ -d "$repo" ]; then dir="$repo"; fi
  if [ -n "$from" ]; then
    case "$from" in /*|[A-Za-z]:*) ;; *) from="$dir/$from" ;; esac
    [ -f "$from" ] || { say "--paths-from $from can't be read"; return 0; }
    mapfile -t p < <(tr -d '\r' <"$from"); paths+=("${p[@]:-}")
  fi
  if [ "$listed" = 0 ]; then
    [ -z "$repo" ] || [ -d "$repo" ] || { say "the files of repo $repo can't be told"; return 0; }
    list="$(git -C "$dir" -c core.quotepath=false diff --name-only HEAD 2>/dev/null)" || { say "git can't list the changed files of $dir"; return 0; }
    [ "$untracked" = 0 ] || list+=$'\n'"$(git -C "$dir" -c core.quotepath=false ls-files --others --exclude-standard 2>/dev/null)"
    mapfile -t paths <<<"${list//$'\r'/}"
  fi
  local -a files=()
  for f in "${paths[@]:-}"; do
    f="${f//\\//}"; f="${f#"${dir//\\//}"/}"; f="${f#./}"; f="${f%/}"
    [ -n "$f" ] || continue
    [[ "$f" != *'$'* ]] || { say "the path $f is a shell variable"; return 0; }
    files+=("$f")
  done
  local other=0
  for f in "${files[@]:-}"; do
    case "$f" in ''|LAYOUT.md|README.md|.claude-plugin/plugin.json) ;; *) other=1 ;; esac
  done
  [ "$other" = 1 ] || return 0

  local origin=""
  origin="$(git -C "$dir" remote get-url origin 2>/dev/null)" || origin=""
  [[ "$origin" =~ github\.com[:/]([^/]+/[^/]+)$ ]] && origin="${BASH_REMATCH[1]%.git}" || origin=""
  for ref in "${refs[@]}"; do
    if [ -n "$origin" ] && [[ "${ref%%#*}" != "$origin" ]] && ! grep -qix -- "${ref%%#*}" <<<"$origin"; then
      say "$ref is a ticket of another repo than $origin"; return 0
    fi
    line="$(OPTIVEM_GH_TIMEOUT=8 gh_t api "repos/${ref%%#*}/issues/${ref#*#}" --jq '.body // ""' 2>"$errf")" \
      || { say "$ref can't be read ($(tail -n1 "$errf" | tr -d '\r'))"; return 0; }
    t="$(touches_words "$(touches_line <<<"$line")")"
    [ -n "$t" ] || return 0
    local -a globs=()
    read -r -a globs <<<"$t"
    for f in "${files[@]}"; do
      for p in "${globs[@]}"; do
        p="${p%%::*}"; p="${p#./}"
        # The file is the entry, is under it (a directory or glob), or is a directory around it.
        # shellcheck disable=SC2053
        if [[ "$f" == $p || "$f" == $p/* || "$p" == "$f"/* || "$f" == */"$p" ]]; then return 0; fi
      done
    done
    shown+=$'\n'"  $ref Touches: $t"
  done
  printf '%s\n' "commit stopped: none of its files are in the \`Touches:\` line of the ticket it names (optivem/claude-skills#974).
  committed: ${files[*]}$shown
Go on: put the right ticket number in the message; or, when these files are that ticket's work, correct its Touches line and commit again (a worker reports this as a blocker)."
  exit 2
}

esc='\'
[ "$tool" != PowerShell ] || esc='`'
command_words=()
while IFS= read -r word; do
  if [ "$word" = $'\001' ]; then
    [ ${#command_words[@]} -eq 0 ] || check_command "${command_words[@]}"
    command_words=()
  else
    command_words+=("$word")
  fi
done < <(printf '%s' "$cmd" | words_of "$esc"; printf '\001\n')
[ -z "$notes" ] || echo "$notes"
exit 0
