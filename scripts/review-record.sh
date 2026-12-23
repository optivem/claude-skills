#!/usr/bin/env bash
# The review of a ticket as evidence triage can reuse (optivem/claude-skills#946). implement's review already checked every
# Done-when line against the code; its comment on the ticket records each line with its evidence and the reviewed commits, so
# a later triage closes the ticket from that record instead of reading the code again.
#
# Usage: review-record.sh write -C <clone> <owner/repo#N> --review <review file> --commits "<sha>..." --out <comment file>
#          make the comment to post on the ticket from the saved review (agents/reviewer.md → Return). --commits: every commit
#          of the ticket that was reviewed, fixes included. Prints `recorded <ref>: <K> of <T> Done-when lines met` and one
#          `open <line> | <why>` per line triage will still have to check, e.g. a line the review did not copy word for word
#        review-record.sh check -C <clone> --list <open-list --body file> [--only "<N>..."]
#          for each ticket of the list that a commit on origin's default branch names (commit-map.sh, which fetches):
#            reviewed #<N> <sha7>[,<sha7>...] <K>/<T>    the newest record covers every commit naming the ticket; then per
#                                                        Done-when line of the ticket's body as it is now
#            met #<N> <line> | evidence: <evidence>      shown met by the review: no code read
#            open #<N> <line> | <why>                    not in the record, not met, or no evidence: check it in the code
#            unreviewed #<N> <why>                       no usable record: check every line in the code
#          A ticket no commit names, or opened by an outside account, gets no line.
# A record is used only when it stands in a comment of the repo's own people (comments.sh: OWNER, MEMBER, COLLABORATOR), names
# this ticket, has no important finding left, and covers every commit naming the ticket: a later commit (a fix, a revert) or
# one the review never saw means `unreviewed`. A commit is recognised by its SHA or, since the pull before a push may rebase it,
# by its patch id (the same change). The newest record counts, never an older one behind it.
#
# Exit codes: 0 ok, 1 failure (check: a ticket's comments could not be read, its line says so, the others hold), 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '6,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

cmd="${1:-}"; [ $# -eq 0 ] || shift
case "$cmd" in write|check) ;; *) usage ;; esac
dir="" ref="" review="" commits="" out="" list="" only=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --review) [ -n "${2:-}" ] || usage; review="$2"; shift 2 ;;
    --commits) [ -n "${2:-}" ] || usage; commits="$2"; shift 2 ;;
    --out) [ -n "${2:-}" ] || usage; out="$2"; shift 2 ;;
    --list) [ -n "${2:-}" ] || usage; list="$2"; shift 2 ;;
    --only) [ $# -ge 2 ] || usage; only=" $(tr ',#' '  ' <<<"$2") "; shift 2 ;;
    -*) usage ;;
    *) [ -z "$ref" ] || usage; ref="$1"; shift ;;
  esac
done
[ -n "$dir" ] || usage
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" "$errf"' EXIT

# The patch id of a commit (empty: no change of its own, e.g. a merge).
patch_of() { git -C "$dir" diff-tree -p --root --no-color "$1" | git patch-id --stable | cut -d' ' -f1 | tr -d '\r'; }

# stdin: an issue body; prints its Done-when lines, one per line: bullets and checkboxes stripped, a wrapped line joined, code
# blocks left out. The section is a heading or a bold `**Done when**` line (text on it counts), up to the next such line.
done_when() {
  tr -d '\r' | awk '
    function flush() { gsub(/[ \t]+/, " ", cur); sub(/^ /, "", cur); sub(/ $/, "", cur); if (cur != "") print cur; cur = "" }
    /^[ \t]*```/ { fence = !fence; next }
    fence { next }
    {
      l = tolower($0)
      if (l ~ /^(##+[ \t]*done when|\*\*[ \t]*done when[ \t]*:?[ \t]*\*\*)/) {
        if (seen++) { flush(); on = 0; next }
        on = 1; rest = $0
        if (l ~ /^\*\*/) { sub(/^\*\*[^*]*\*\*:?[ \t]*/, "", rest); cur = rest }
        next
      }
      if (on && ($0 ~ /^#+[ \t]/ || $0 ~ /^\*\*[^*]+\*\*:?[ \t]*$/ || $0 ~ /^\*\*[^*]+:\*\*/)) { flush(); on = 0 }
      if (!on) next
      if ($0 ~ /^[ \t]*$/) { flush(); next }
      if ($0 ~ /^[ \t]*([-*]|[0-9]+[.)])[ \t]+/) { flush(); sub(/^[ \t]*([-*]|[0-9]+[.)])[ \t]+/, ""); sub(/^\[[ xX]\][ \t]*/, "") }
      cur = cur " " $0
    }
    END { flush() }'
}

# compare <body lines file> <record or review file>: `met <line> | evidence: <e>` or `open <line> | <why>` per body line.
compare() {
  tr -d '\r' <"$2" | awk -v linesf="$1" '
    function norm(s) { gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    match($0, /^[ \t]*- (met|not met|can.t tell): /) {
      v = $0; sub(/^[ \t]*- /, "", v); sub(/: .*/, "", v)
      t = substr($0, RLENGTH + 1); e = ""; p = 0
      while ((i = index(substr(t, p + 1), " | evidence:")) > 0) p += i
      if (p) { e = norm(substr(t, p + 12)); t = substr(t, 1, p - 1) }
      t = norm(t); sub(/^\[[ xX]\] /, "", t); verdict[t] = v; ev[t] = e
    }
    END {
      while ((getline l < linesf) > 0) {
        if (!(l in verdict)) print "open " l " | not in the review"
        else if (verdict[l] != "met") print "open " l " | the review says " verdict[l] (ev[l] == "" ? "" : ": " ev[l])
        else if (ev[l] == "" || tolower(ev[l]) ~ /^(none|-|n\/a)$/) print "open " l " | the review gives no evidence"
        else print "met " l " | evidence: " ev[l]
      }
    }'
}

if [ "$cmd" = write ]; then
  [ -n "$ref" ] && [ -n "$review" ] && [ -n "$commits" ] && [ -n "$out" ] && [ -z "$list$only" ] || usage
  [[ "$ref" =~ ^[^/[:space:]]+/[^#[:space:]]+#[0-9]+$ ]] || { echo "optivem: '$ref' is not an issue ref (owner/repo#N)" >&2; exit 2; }
  [ -r "$review" ] || die "cannot read the review $review"
  grep -qE '^Findings:' "$review" && grep -qE "^[[:space:]]*- (met|not met|can.t tell): " "$review" \
    || die "$review has no Done-when lines or no Findings line in the format of agents/reviewer.md (Return): ask the reviewer for it"
  ids="" shorts=""
  for c in ${commits//,/ }; do
    sha="$(git -C "$dir" rev-parse -q --verify "$c^{commit}" | tr -d '\r')" || die "no commit $c in $dir"
    pid="$(patch_of "$sha")" || die "could not read the change of $c"
    [ -n "$pid" ] || die "$c has no change of its own (a merge or an empty commit): name the ticket's own commits"
    ids+="${ids:+,}$sha:$pid" shorts+="${shorts:+, }${sha:0:7}"
  done
  body="$(ghs api "repos/${ref%%#*}/issues/${ref##*#}" --jq '.body // ""')" || die "could not read $ref"
  done_when <<<"$body" >"$tmp/lines"
  [ -s "$tmp/lines" ] || die "$ref has no Done when: nothing to record"
  # The findings, one per line, on the Findings line itself or below it.
  tr -d '\r' <"$review" | sed -n '/^Findings:/,$p' | sed 's/^Findings:[[:space:]]*//; s/^- //' | grep -E '^(important|minor) ' >"$tmp/findings" || true
  imp="$(grep -c '^important ' "$tmp/findings")"; min="$(grep -c '^minor ' "$tmp/findings")"
  compare "$tmp/lines" "$review" >"$tmp/cmp" || die "could not compare the review with the Done when"
  {
    echo "<!-- optivem-review ref=$ref important=$imp commits=$ids -->"
    echo "Review: $imp important, $min minor. Reviewed: $shorts"
    grep '^important ' "$tmp/findings" || true
    echo; echo "Done when:"
    tr -d '\r' <"$review" | grep -E "^[[:space:]]*- (met|not met|can.t tell): " | sed 's/^[[:space:]]*//'
  } >"$out" || die "could not write $out"
  echo "recorded $ref: $(grep -c '^met ' "$tmp/cmp") of $(wc -l <"$tmp/lines" | tr -d ' ') Done-when lines met"
  grep '^open ' "$tmp/cmp" || true
  exit 0
fi

[ -n "$list" ] && [ -z "$ref$review$commits$out" ] || usage
[ -r "$list" ] || die "cannot read the issue list $list"
repo="$(repo_of "$dir")" || die "could not resolve the repo of $dir from its origin remote"
bash "$here/commit-map.sh" -C "$dir" --repo "$repo" | tr -d '\r' >"$tmp/map" || die "commit-map.sh failed"
! head -n1 "$tmp/map" | grep -q 'behind=unknown' || die "no origin branch to check in $dir (commit-map.sh: $(head -n1 "$tmp/map"))"
jq -r 'select((.outside // false) | not) | [.number, (.comments // 0), ((.body // "") | @base64)] | @tsv' "$list" 2>"$tmp/err" | tr -d '\r' >"$tmp/issues" \
  || die "cannot read the issue list $list: $(head -n1 "$tmp/err")"
rc=0
while IFS=$'\t' read -r n ncom body64; do
  [ -z "$only" ] || [[ "$only" == *" $n "* ]] || continue
  # The commits naming it: "<sha> <subject>[; <sha> <subject>]" (a word after "; " in a subject is only a sha if git knows it).
  shas=()
  row="$(awk -F'\t' -v k="#$n" '$1 == k { print $2 }' "$tmp/map")"
  [ -n "$row" ] || continue
  while read -r w _; do
    [[ "$w" =~ ^[0-9a-f]{7,40}$ ]] && s="$(git -C "$dir" rev-parse -q --verify "$w^{commit}" 2>/dev/null | tr -d '\r')" && [ -n "$s" ] && shas+=("$s")
  done < <(sed 's/; /\n/g' <<<"$row")
  [ ${#shas[@]} -gt 0 ] || die "could not read the commits of #$n from commit-map.sh"
  [ "$ncom" -gt 0 ] || { echo "unreviewed #$n no review record"; continue; }
  if ! bash "$here/comments.sh" "$repo#$n" >"$tmp/comments" 2>"$tmp/err"; then
    echo "unreviewed #$n its comments could not be read ($(head -n1 "$tmp/err" | tr -d '\r'))"; rc=1; continue
  fi
  # The newest record: its marker is the comment's first line and names this ticket.
  grep '^{' "$tmp/comments" | jq -rs --arg r "$repo#$n" '[.[].body | gsub("\r"; "")
    | select(startswith("<!-- optivem-review ref=" + $r + " "))] | last // ""' | tr -d '\r' >"$tmp/record"
  grep -q . "$tmp/record" || { echo "unreviewed #$n no review record"; continue; }
  mark="$(head -n1 "$tmp/record")"
  if ! [[ "$mark" =~ ^\<!--\ optivem-review\ ref=[^\ ]+\ important=([0-9]+)\ commits=([0-9a-f:,]+)\ --\>$ ]]; then
    echo "unreviewed #$n its review record is malformed"; continue
  fi
  imp="${BASH_REMATCH[1]}" ids=",${BASH_REMATCH[2]},"
  [ "$imp" -eq 0 ] || { echo "unreviewed #$n its last review has $imp important findings"; continue; }
  missing="" shorts=""
  for s in "${shas[@]}"; do
    shorts+="${shorts:+,}${s:0:7}"
    [[ "$ids" != *",$s:"* ]] || continue
    pid="$(patch_of "$s")" || die "could not read the change of $s in $dir"
    [ -n "$pid" ] && [[ "$ids" == *":$pid,"* ]] || missing+="${missing:+, }${s:0:7}"
  done
  [ -z "$missing" ] || { echo "unreviewed #$n a commit naming it was not reviewed: $missing"; continue; }
  base64 -d <<<"$body64" | done_when >"$tmp/lines"
  [ -s "$tmp/lines" ] || { echo "unreviewed #$n it has no Done when"; continue; }
  compare "$tmp/lines" "$tmp/record" >"$tmp/cmp" || die "could not compare the record of #$n with its Done when"
  echo "reviewed #$n $shorts $(grep -c '^met ' "$tmp/cmp")/$(wc -l <"$tmp/lines" | tr -d ' ')"
  sed -E "s/^(met|open) /\1 #$n /" "$tmp/cmp"
done <"$tmp/issues"
exit "$rc"
