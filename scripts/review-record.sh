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
# by its patch id (the same change). The newest record counts, never an older one behind it. In doubt it is `unreviewed`: a failed
# fetch (every ticket, exit 1), a Done when stated outside its section, a line found not met that the Done when does not have.
# Only commits in the ticket's own repo (the clone) are looked at, so a ticket whose body names another repo (`owner/repo#N` or a
# github.com URL) is `unreviewed`; one that names it any other way (a bare repo name) is not recognised.
#
# Exit codes: 0 ok, 1 failure (write: a review that does not parse, or a ticket without a Done when; check: origin or a ticket's
# comments could not be read, the lines say so, the others hold), 2 bad arguments.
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

# stdin: an issue body; prints its Done-when lines, one per line: bullets and checkboxes stripped, a wrapped line joined. A
# section is a `##` heading, up to the next heading of its level or higher, or a bold `**Done when**` line (text on it counts), up
# to the next heading or a bold label of a known section; there may be several. Nothing in one is dropped: an unusual line comes
# out as a line, so the worst case is one more line to check. The one exception (optivem/claude-skills#951): after bullets, a
# separate paragraph that only names related tickets (an optional "Related:", "See also:" or "Povezano:" and refs). Exit 3: a line outside every section also starts with "Done when" or
# "Acceptance criteria", so criteria may be missing here.
done_when() {
  tr -d '\r' | awk '
    function put(t) { gsub(/[ \t]+/, " ", t); sub(/^ /, "", t); sub(/ $/, "", t); if (t != "") { print t; had = 1 } }
    function only_related(t) {
      gsub(/[*_]/, "", t); sub(/^[ \t]+/, "", t)
      sub(/^((R|r)elated( (tickets|issues))?|(S|s)ee also|(P|p)ovezano|(П|п)овезано)[ \t]*:[ \t]*/, "", t)
      if (!gsub(/(https:\/\/github\.com\/[A-Za-z0-9_.\/-]+\/(issues|pull)\/|([A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+)?#)[0-9]+/, " ", t)) return 0
      gsub(/[ \t,;.]+/, " ", t); gsub(/ (and|i|и) /, " ", t)
      return t ~ /^ *$/
    }
    function flush() { if (!(para && only_related(cur))) put(cur); cur = ""; para = 0 }
    function sub_end() { flush(); if (pend != "" && !had) put(pend); pend = "" }
    # what stands behind "done when" on its own line; a bare colon or a (note) is no criterion
    function rest_of(t) { sub(/^[ \t]*:?[ \t]*/, "", t); return t ~ /^(\([^)]*\))?[ \t]*:?[ \t]*$/ ? "" : t }
    { s = $0; sub(/^ ? ? ?/, "", s); l = tolower(s) }
    /^[ \t]*```/ { fence = !fence; if (on) cur = cur " " $0; next }
    fence && on { cur = cur " " $0; next }
    !fence && l ~ /^##+[ \t]*done when/ {
      sub_end(); match(s, /^#+/); lvl = RLENGTH; on = 1; bold = 0; bullets = blank = 0
      put(rest_of(substr(s, index(l, "done when") + 9))); next
    }
    !fence && l ~ /^\*\*[ \t]*done when[^*]*\*\*/ {
      sub_end(); on = 1; bold = 1; bullets = blank = 0; e = index(substr(s, 3), "**") + 2
      put(rest_of(substr(s, index(l, "done when") + 9, e - index(l, "done when") - 9)))
      cur = rest_of(substr(s, e + 2)); next
    }
    on && s ~ /^#+[ \t]/ {
      sub_end(); match(s, /^#+/)
      if (bold || RLENGTH <= lvl) on = 0; else { pend = s; sub(/^#+[ \t]+/, "", pend); had = 0; next }
    }
    on && bold && l ~ /^\*\*(why|what happens|steps|open questions|decisions|touches|design|diagnosis|source|related)[ \t]*:?[ \t]*\*\*/ { sub_end(); on = 0 }
    !on {
      sub(/^[ \t>*_#-]*([0-9]+[.)][ \t]*)?(\[[ x]\])?[ \t*_]*/, "", l)
      if (l ~ /^(done[ -]when|acceptance criteria)/) doubt = 1
      next
    }
    s ~ /^[ \t]*$/ { flush(); blank = 1; next }
    {
      t = $0
      if (t ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/) { flush(); bullets = 1; sub(/^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/, "", t); sub(/^\[[ xX]\][ \t]*/, "", t) }
      else {
        if (t ~ /^[ \t]*\*\*/) flush()
        if (blank && bullets && cur == "") para = 1
      }
      blank = 0
      cur = cur " " t
    }
    END { sub_end(); if (doubt) exit 3 }'
}

# compare <body lines file> <record or review file>: `met <line> | evidence: <e>` or `open <line> | <why>` per body line, and
# `stray <verdict>: <line>` per line the review found not met (or could not tell) that is none of them. A line with two verdicts
# keeps the worse one.
compare() {
  tr -d '\r' <"$2" | awk -v linesf="$1" '
    function norm(s) { gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    match($0, /^[ \t]*- (met|not met|can.t tell): /) {
      v = $0; sub(/^[ \t]*- /, "", v); sub(/: .*/, "", v)
      t = substr($0, RLENGTH + 1); e = ""; p = 0
      while ((i = index(substr(t, p + 1), " | evidence:")) > 0) p += i
      if (p) { e = norm(substr(t, p + 12)); t = substr(t, 1, p - 1) }
      t = norm(t); sub(/^\[[ xX]\] /, "", t)
      if ((t in verdict) && verdict[t] != "met") next
      verdict[t] = v; ev[t] = e
    }
    END {
      while ((getline l < linesf) > 0) {
        body[l] = 1
        if (!(l in verdict)) print "open " l " | not in the review"
        else if (verdict[l] != "met") print "open " l " | the review says " verdict[l] (ev[l] == "" ? "" : ": " ev[l])
        else if (ev[l] == "" || tolower(ev[l]) ~ /^(none|-|n\/a)$/) print "open " l " | the review gives no evidence"
        else print "met " l " | evidence: " ev[l]
      }
      for (t in verdict) if (verdict[t] != "met" && !(t in body)) print "stray " verdict[t] ": " t
    }'
}

if [ "$cmd" = write ]; then
  [ -n "$ref" ] && [ -n "$review" ] && [ -n "$commits" ] && [ -n "$out" ] && [ -z "$list$only" ] || usage
  [[ "$ref" =~ ^[^/[:space:]]+/[^#[:space:]]+#[0-9]+$ ]] || { echo "optivem: '$ref' is not an issue ref (owner/repo#N)" >&2; exit 2; }
  [ -r "$review" ] || die "cannot read the review $review"
  # Every line of the review must parse: one that does not could be an unmet line or an important finding (never recorded as none).
  tr -d '\r' <"$review" >"$tmp/review"
  ask="ask the reviewer for the format of agents/reviewer.md (Return)"
  [ "$(grep -c '^Done when:[[:space:]]*$' "$tmp/review")" -eq 1 ] && [ "$(grep -c '^Findings:' "$tmp/review")" -eq 1 ] \
    || die "$review needs one 'Done when:' line and one 'Findings:' line behind it: $ask"
  sed -n '/^Done when:/,/^Findings:/p' "$tmp/review" | sed '1d;$d' | grep '[^[:space:]]' >"$tmp/verdicts" || true
  sed -n '/^Findings:/,$p' "$tmp/review" | sed '1s/^Findings://' | grep '[^[:space:]]' >"$tmp/text" || true
  [ -s "$tmp/verdicts" ] || die "$review has no Done-when lines between 'Done when:' and 'Findings:': $ask"
  bad="$(grep -vE "^[[:space:]]*- (met|not met|can.t tell): " "$tmp/verdicts" | head -n1)"
  [ -z "$bad" ] || die "$review has a Done-when line that is not '- met|not met|can't tell: <line> | evidence: <evidence>': $bad; $ask"
  : >"$tmp/findings"
  if ! { [ "$(wc -l <"$tmp/text")" -eq 1 ] && grep -qiE '^[[:space:]]*none[.]?[[:space:]]*$' "$tmp/text"; }; then
    [ -s "$tmp/text" ] || die "$review has an empty Findings: write 'none' or the findings; $ask"
    # indented, bulleted, bold or capitalised: still a finding
    awk '{ sub(/^[ \t]*([-*+][ \t]+)?/, ""); w = $1; gsub(/[*_:]/, "", w); w = tolower(w)
      if (w == "important" || w == "minor") { sub(/^[^ \t]+[ \t]*/, ""); $0 = w " " $0 } print }' "$tmp/text" >"$tmp/findings"
    bad="$({ grep -vE '^(important|minor) [^[:space:]]' "$tmp/findings"; grep -iE '[;|,][[:space:]]*[*_]*(important|minor)[*_:]* [^[:space:]]+:[0-9]' "$tmp/findings"; } | head -n1)"
    [ -z "$bad" ] || die "$review has a finding that is not 'important|minor <file>:<line> <what> - <why>', one per line: $bad; $ask"
  fi
  imp="$(grep -c '^important ' "$tmp/findings")"; min="$(grep -c '^minor ' "$tmp/findings")"
  said="$(sed -nE 's/^.* review: ([0-9]+) important.*$/\1/p' "$tmp/review" | head -n1)"
  [ -z "$said" ] || [ "$said" -eq "$imp" ] || die "$review counts $said important findings in its first line but lists $imp: correct the one that is wrong"
  ids="" shorts=""
  for c in ${commits//,/ }; do
    sha="$(git -C "$dir" rev-parse -q --verify "$c^{commit}" | tr -d '\r')" || die "no commit $c in $dir"
    pid="$(patch_of "$sha")" || die "could not read the change of $c"
    [ -n "$pid" ] || die "$c has no change of its own (a merge or an empty commit): name the ticket's own commits"
    ids+="${ids:+,}$sha:$pid" shorts+="${shorts:+, }${sha:0:7}"
  done
  body="$(ghs api "repos/${ref%%#*}/issues/${ref##*#}" --jq '.body // ""')" || die "could not read $ref"
  done_when <<<"$body" >"$tmp/lines"; drc=$?
  [ "$drc" -eq 0 ] || [ "$drc" -eq 3 ] || die "could not read the Done when of $ref"
  [ -s "$tmp/lines" ] || die "$ref has no Done when section, so there is nothing to record: post the plain review summary instead (implement/review.md)"
  compare "$tmp/lines" "$tmp/verdicts" >"$tmp/cmp" || die "could not compare the review with the Done when"
  {
    echo "<!-- optivem-review ref=$ref important=$imp commits=$ids -->"
    echo "Review: $imp important, $min minor. Reviewed: $shorts"
    grep '^important ' "$tmp/findings" || true
    echo; echo "Done when:"
    sed 's/^[[:space:]]*//' "$tmp/verdicts"
  } >"$out" || die "could not write $out"
  echo "recorded $ref: $(grep -c '^met ' "$tmp/cmp") of $(wc -l <"$tmp/lines" | tr -d ' ') Done-when lines met"
  grep '^open ' "$tmp/cmp" || true
  sed -n 's/^stray //p' "$tmp/cmp" | sed 's/^/open the whole ticket | the review has a line that is not in the Done when: /'
  [ "$drc" -eq 0 ] || echo "open the whole ticket | it states a Done when outside its Done when section"
  exit 0
fi

[ -n "$list" ] && [ -z "$ref$review$commits$out" ] || usage
[ -r "$list" ] || die "cannot read the issue list $list"
repo="$(repo_of "$dir")" || die "could not resolve the repo of $dir from its origin remote"
bash "$here/commit-map.sh" -C "$dir" --repo "$repo" | tr -d '\r' >"$tmp/map" || die "commit-map.sh failed"
# A failed fetch: a later commit may exist unseen, so no record proves anything, whatever the map says.
current=true; ! head -n1 "$tmp/map" | grep -q 'behind=unknown' || current=false
jq -r 'select((.outside // false) | not) | [.number, (.comments // 0), ((.body // "") | @base64)] | @tsv' "$list" 2>"$tmp/err" | tr -d '\r' >"$tmp/issues" \
  || die "cannot read the issue list $list: $(head -n1 "$tmp/err")"
rc=0
while IFS=$'\t' read -r n ncom body64; do
  [ -z "$only" ] || [[ "$only" == *" $n "* ]] || continue
  $current || { echo "unreviewed #$n origin could not be fetched, so a later commit may be missing"; rc=1; continue; }
  # The commits naming it: "<sha> <subject>[; <sha> <subject>]" (a word after "; " in a subject is only a sha if git knows it).
  shas=()
  row="$(awk -F'\t' -v k="#$n" '$1 == k { print $2 }' "$tmp/map")"
  [ -n "$row" ] || continue
  while read -r w _; do
    [[ "$w" =~ ^[0-9a-f]{7,40}$ ]] && s="$(git -C "$dir" rev-parse -q --verify "$w^{commit}" 2>/dev/null | tr -d '\r')" && [ -n "$s" ] && shas+=("$s")
  done <<<"${row//; /$'\n'}"
  [ ${#shas[@]} -gt 0 ] || die "could not read the commits of #$n from commit-map.sh"
  base64 -d <<<"$body64" >"$tmp/body" || die "could not read the body of #$n"
  # Its work may be (partly) in another repo, whose commits are not looked at: the same names as prework.sh's other_repos.
  other="$(tr -d '\r' <"$tmp/body" | grep -oE '([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+|github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)' \
    | sed -E 's/^github\.com\///; s/#.*$//; s/\.git$//' | awk -v own="$repo" 'tolower($0) != tolower(own) { print; exit }')"
  [ -z "$other" ] || { echo "unreviewed #$n it names another repo ($other), whose commits are not checked"; continue; }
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
  done_when <"$tmp/body" >"$tmp/lines"; drc=$?
  case "$drc" in 0) ;; 3) echo "unreviewed #$n it states a Done when outside its Done when section"; continue ;; *) die "could not read the Done when of #$n" ;; esac
  [ -s "$tmp/lines" ] || { echo "unreviewed #$n it has no Done when"; continue; }
  compare "$tmp/lines" "$tmp/record" >"$tmp/cmp" || die "could not compare the record of #$n with its Done when"
  stray="$(sed -n 's/^stray //p' "$tmp/cmp" | head -n1)"
  [ -z "$stray" ] || { echo "unreviewed #$n its review has a line that is not in the Done when: $stray"; continue; }
  echo "reviewed #$n $shorts $(grep -c '^met ' "$tmp/cmp")/$(wc -l <"$tmp/lines" | tr -d ' ')"
  sed -E "s/^(met|open) /\1 #$n /" "$tmp/cmp"
done <"$tmp/issues"
exit "$rc"
