#!/usr/bin/env bash
# One risk level per ticket: low, normal or high (optivem/claude-skills#1113). It says who reviews the ticket's change
# and whether the user looks before the push; it replaces the separate large-change and hard-to-undo review rules.
# /optivem:refine writes the level on the ticket as one `Risk:` line; /optivem:implement only reads that line.
#
# Usage: risk.sh level -C <clone> [--kind <kind>]... [--files "<file> <file>"] [--body <file>]
#   Prints the ticket's line for refine: `Risk: <level> - <why> (auto)`.
#   Kinds, the kind of change (refine's judgment): texts, looks (low); code (normal); mail, deletions, permissions,
#   migrations, public-interface, money, security (high: a hard-to-undo area). The highest wins; low only when every
#   kind is texts or looks. No kind: normal. The files only raise: a migration file is high, and more files than
#   `largeChange.files` is at least normal.
#   --body <file>   the ticket's body: a Risk line the user wrote or corrected (any without `(auto)`) is printed
#                   unchanged and wins over everything else
# Usage: risk.sh check -C <clone> (<owner/repo>#<N> | --body <file>) (--staged [--since <commit>] | --range <a>..<b>)
#                     [--area <kind>]...
#   Prints what implement does with the ticket's change:
#     level: <level> - <why>
#     review: none|code|code+security
#     look: yes|no         yes: the user looks at the change before it is pushed
#     change: <id>         level high only: the id of the judged diff (line numbers left out, so a rebase keeps it)
#   --since <commit>  with --staged: the diff from <commit> to the index (an ATDD ticket's red commit: <red>~1)
#   An empty diff (nothing staged, an empty range) is an error, never "not large".
#   The level is the ticket's Risk line; no line, or an unclear one, is normal, never low, and an unclear one that
#   says `high` anywhere is high. The user's own line wins.
#   On any other, a large change (`largeChange`: more changed lines, added plus deleted, or more files) is at least
#   normal and a hard-to-undo area (--area, the high kinds) is high.
#   review: high: always, even with `reviewGate: "none"`; normal: the `reviewGate` review, with "none" only a large
#   change is reviewed; low: none. look: high, until `## Decisions` approves the push of this change id:
#   `- Push high-risk change <id> of this ticket (commit <sha>)?: approve (<date>, ...)`; an answer with anything more
#   than approve or yes is no approval. The id stands before the `?`, so prework.sh counts each change as its own question.
#   An outside author's ticket body is not read (issue.sh view): its Risk line and the approval are read from the
#   comments of the repo's own people instead (comments.sh), where refine posts them.
# Exit codes: 0 ok, 1 a setting, the ticket or the diff could not be read, 2 bad arguments or an unknown kind.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n 's/^# \(Usage: \)/\1/p' "${BASH_SOURCE[0]}" >&2; exit 2; }
die() { echo "optivem: risk.sh: $*" >&2; exit 1; }
rank() { case "$1" in low) echo 0 ;; normal) echo 1 ;; high) echo 2 ;; esac; }
kind_level() {
  case "$1" in
    texts|looks) echo low ;;
    code) echo normal ;;
    mail|deletions|permissions|migrations|public-interface|money|security) echo high ;;
    *) echo "optivem: risk.sh: unknown kind '$1' (texts, looks, code, mail, deletions, permissions, migrations, public-interface, money, security)" >&2; exit 2 ;;
  esac
}

# The body's Risk lines, outside code blocks: sets line_level (empty: no line), line_src (user|auto|unclear|missing),
# line_text (the line itself when the user's or the script's own line is clear).
read_line() {
  local all lines l v lv user="" auto="" top="" bad=no n=0 first="" src=user
  line_level="" line_src=missing line_text=""
  [ -r "$1" ] || die "the ticket body '$1' can't be read"
  all="$(tr -d '\r' < "$1" | awk '/^[[:space:]]*(```|~~~)/ { fence = !fence; next } !fence' \
    | grep -iE '^(\*\*)?risk(\*\*)?[[:space:]]*:' || true)"
  [ -n "$all" ] || return 0
  user="$(grep -viE '\(auto\)[[:space:]]*$' <<<"$all" || true)"
  auto="$(grep -iE '\(auto\)[[:space:]]*$' <<<"$all" || true)"
  lines="$user"; [ -n "$user" ] || { lines="$auto"; src=auto; }
  while IFS= read -r l; do
    v="$(sed -E 's/^[^:]*:(\*\*)?[[:space:]]*//; s/\*\*//g' <<<"$l" | tr '[:upper:]' '[:lower:]')"
    if [[ "$v" =~ ^(low|normal|high)([[:space:]]*$|[[:space:]]+-[[:space:]]|[[:space:]]*[\(.,\;:!]|[[:space:]]*(—|–)) ]]; then
      lv="${BASH_REMATCH[1]}"
      [ -z "$top" ] || [ "$lv" = "$top" ] || bad=yes
      if [ -z "$top" ] || [ "$(rank "$lv")" -gt "$(rank "$top")" ]; then top="$lv"; fi
      [ -n "$first" ] || first="$l"
    else bad=yes; fi
    n=$((n + 1))
  done <<<"$lines"
  if [ "$bad" = yes ]; then
    line_src=unclear line_level=normal
    # The safe side: `high` in any Risk line, the user's or the script's, wins over what can't be read.
    ! grep -qiE '(^|[^[:alpha:]])high' <<<"$all" || line_level=high
  else line_src="$src" line_level="$top" line_text="$first"; fi
}

# large_over <lines> <files>: is the change above the clone's largeChange setting (null: never)
large_over() {
  local cfg max_l max_f
  cfg="$(bash "$here/config.sh" --get largeChange "$clone")" || die "largeChange could not be read (see above)"
  [ -n "$cfg" ] || return 1
  max_l="$(jq -r '.lines // empty' <<<"$cfg" | tr -d '\r')" && max_f="$(jq -r '.files // empty' <<<"$cfg" | tr -d '\r')" \
    || die "largeChange is '$cfg': set { \"lines\": N, \"files\": N } or null"
  [[ "$max_l$max_f" =~ ^[0-9]*$ ]] || die "largeChange is '$cfg': lines and files are whole numbers"
  { [ -n "$max_l" ] && [ "$1" -gt "$max_l" ]; } || { [ -n "$max_f" ] && [ "$2" -gt "$max_f" ]; }
}

cmd="${1:-}"; case "$cmd" in level|check) shift ;; *) usage ;; esac
clone="" body="" ref="" range="" staged=no since="" files="" kinds=()
while [ $# -gt 0 ]; do
  case "$cmd:$1" in
    *:-C) [ -n "${2:-}" ] || usage; clone="$2"; shift 2 ;;
    *:--body) [ -n "${2:-}" ] || usage; body="$2"; shift 2 ;;
    level:--kind|check:--area) [ -n "${2:-}" ] || usage; kinds+=("$2"); shift 2 ;;
    level:--files) [ $# -ge 2 ] || usage; files="$2"; shift 2 ;;
    check:--staged) staged=yes; shift ;;
    check:--since) [ -n "${2:-}" ] || usage; since="$2"; shift 2 ;;
    check:--range) [ -n "${2:-}" ] || usage; range="$2"; shift 2 ;;
    check:*'#'[0-9]*) [ -z "$ref" ] || usage; ref="$1"; shift ;;
    *) usage ;;
  esac
done
[ -n "$clone" ] || usage
git -C "$clone" rev-parse --git-dir >/dev/null 2>&1 || die "$clone is not a git clone"
[ -z "$body" ] || [ -f "$body" ] || die "the body file '$body' is missing"
for k in ${kinds[@]+"${kinds[@]}"}; do kind_level "$k" >/dev/null; done

if [ "$cmd" = level ]; then
  level="" why=()
  [ -z "$body" ] || read_line "$body"
  if [ -n "$body" ] && [ "$line_src" = user ]; then printf '%s\n' "$line_text"; exit 0; fi
  for k in ${kinds[@]+"${kinds[@]}"}; do
    lv="$(kind_level "$k")"
    if [ -z "$level" ] || [ "$(rank "$lv")" -gt "$(rank "$level")" ]; then level="$lv" why=("$k")
    elif [ "$lv" = "$level" ]; then why+=("$k"); fi
  done
  [ -n "$level" ] || level=normal why=("kind of change unknown")
  read -ra list <<<"${files//,/ }"
  for f in ${list[@]+"${list[@]}"}; do
    case "/$f" in */migrations/*|*.sql)
      [ "$level" = high ] || why=(); level=high why+=("migration file $f"); break ;;
    esac
  done
  if [ "$level" = low ] && large_over 0 "${#list[@]}"; then level=normal why=("large: ${#list[@]} files"); fi
  if [ "${body:+set}" = set ] && [ "$line_src" = unclear ]; then
    echo "optivem: risk.sh: the body's Risk line is unclear, so it is replaced" >&2
    [ "$(rank "$level")" -ge "$(rank "$line_level")" ] || level="$line_level" why=("was unclear")
  fi
  joined="$(printf '%s, ' "${why[@]}")"
  echo "Risk: $level - ${joined%, } (auto)"
  exit 0
fi

{ [ -n "$ref" ] && [ -z "$body" ]; } || { [ -z "$ref" ] && [ -n "$body" ]; } || usage
{ [ "$staged" = yes ] && [ -z "$range" ]; } || { [ "$staged" = no ] && [ -n "$range" ]; } || usage
[ -z "$since" ] || [ "$staged" = yes ] || usage
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
outside=no
if [ -n "$ref" ]; then
  body="$tmp/body"
  # view, not body: body prints nothing for an outside author's ticket, the same as for an empty one.
  bash "$here/issue.sh" view "$ref" >"$tmp/view" || die "could not read the body of $ref (see above)"
  tail -n +3 "$tmp/view" >"$body" || die "could not read the body of $ref"
  if [ "$(tr -d '\r' <"$body")" = "outside: true" ]; then
    outside=yes
    bash "$here/comments.sh" "$ref" >"$tmp/comments" || die "could not read the comments of $ref (see above)"
    { grep '^{' "$tmp/comments" || true; } | jq -r .body >"$body" || die "could not read the comments of $ref"
  fi
fi
if [ "$staged" = yes ]; then
  rc=0; git -C "$clone" diff --cached --quiet -- || rc=$?
  [ "$rc" -le 1 ] || die "could not read the staged diff in $clone"
  [ "$rc" -eq 1 ] || die "the diff is empty: nothing is staged in $clone (stage the ticket's files first)"
  diff=(--cached ${since:+"$since"})
else diff=("$range"); fi
git -C "$clone" diff --numstat "${diff[@]}" -- >"$tmp/numstat" || die "could not read the diff ${diff[*]} in $clone"
[ -s "$tmp/numstat" ] || die "the diff ${diff[*]} is empty in $clone, so there is no change to judge"
read -r n_lines n_files < <(awk -F'\t' 'NF >= 3 { l += ($1 == "-" ? 0 : $1) + ($2 == "-" ? 0 : $2); f++ } END { print l + 0, f + 0 }' "$tmp/numstat")
large=no; ! large_over "$n_lines" "$n_files" || large=yes

read_line "$body"
case "$line_src" in
  user|auto) level="$line_level" why="the ticket's Risk line" ;;
  unclear) level="$line_level" why="an unclear Risk line on the ticket" ;;
  *) level=normal why="no Risk line on the ticket" ;;
esac
[ "$outside" = no ] || why+=" (an outside author's ticket: only the comments of the repo's own people are read)"
areas=""
for k in ${kinds[@]+"${kinds[@]}"}; do [ "$(kind_level "$k")" != high ] || areas+="${areas:+, }$k"; done
if [ "$line_src" != user ]; then
  if [ "$large" = yes ] && [ "$level" = low ]; then level=normal why="large change: $n_lines lines, $n_files files"; fi
  if [ -n "$areas" ] && [ "$level" != high ]; then level=high why="hard-to-undo area: $areas"; fi
fi

gate="$(bash "$here/config.sh" --get reviewGate "$clone")" || die "reviewGate could not be read (see above)"
case "$gate" in none|code|code+security) ;; *) die "reviewGate is '$gate': set none, code or code+security" ;; esac
review=none look=no id=""
case "$level" in
  high)
    review=code
    [ "$gate" != code+security ] || review=code+security
    if [[ " $areas $(grep -i -m1 '^\(\*\*\)\?risk' "$body" || true) " =~ (security|permissions) ]]; then review=code+security; fi
    # The id of the judged diff: the diff without its line numbers, so a rebase keeps it; a binary file by its blob.
    git -C "$clone" -c core.quotepath=false diff --no-ext-diff --no-textconv --no-color --no-renames \
      --diff-algorithm=myers -U3 --full-index --src-prefix=a/ --dst-prefix=b/ "${diff[@]}" -- >"$tmp/diff" \
      || die "could not read the diff ${diff[*]} in $clone"
    id="$(awk '/^index / { split($2, o, "[.][.]"); oid = o[2]; next } /^Binary files / { print "binary " oid }
      /^@@ / { print "@@"; next } { print }' "$tmp/diff" | git -C "$clone" hash-object --stdin)" \
      || die "could not work out the id of the change"
    id="${id:0:12}"
    # The user's answer to the run's question for this change, as refine records it under `## Decisions`; the last one
    # counts. Only a plain approve or yes, with refine's date note, is an approval.
    answer="$(tr -d '\r' < "$body" | grep -E "^[[:space:]]*- +Push high-risk change $id of this ticket \([^)]*\)\?" | tail -n1 || true)"
    if ! grep -qiE "\)\?[[:space:]]*:[[:space:]]*(approved?|yes)[.!]?[[:space:]]*(\(20[0-9]{2}-[0-9]{2}-[0-9]{2}[^()]*\))?[[:space:]]*$" <<<"$answer"; then look=yes; fi ;;
  normal)
    if [ "$gate" != none ]; then review="$gate"
    elif [ "$large" = yes ]; then review=code; fi ;;
esac
echo "level: $level - $why"
echo "review: $review"
echo "look: $look"
[ -z "$id" ] || echo "change: $id"
