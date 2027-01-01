#!/usr/bin/env bash
# Which issues does a triage pass re-read? The anchor is this repo's last triage pass, whatever ran since: an
# implement run never moves it (optivem/claude-skills#950). A full pass is due when the last full pass is over `triage.fullPassDays` (default 7) days old (optivem/claude-skills#420, #548).
# Usage: triage-set.sh anchor -C <dir> [--now <iso>]                             print the listing time, mode and anchor
#        triage-set.sh set -C <dir> --scratch <dir> [--tracking <o/r|none>] [--now <iso>]  the triage set, each ticket marked
#        triage-set.sh record -C <dir> --full|--pass --listed <iso>              record that a pass ran
#        triage-set.sh missed -C <dir> [--repo <o/r>...] [--now <iso>] | --record <month>  monthly missed checks
#        triage-set.sh fresh -C <dir> --list <file> [--ref <ref>] [--only "<N>..."]  tickets nothing changed since filing
#        triage-set.sh cost -C <dir> --in-review <file> --checked <file> [--only "<N>..."]  what many In review tickets will cost
# The last pass is the repo variable OPTIVEM_LAST_TRIAGE (`<last pass>,<last full pass>`, ISO UTC), so every
# computer sees it. `anchor` prints `listed=<iso>` (now: run it before listing the issues), `mode=full|incremental`, `anchor=<what>`,
# `since=<iso>` (incremental only) and `note=<why>`; an unreadable variable is a full pass, said in `note`, never an error. REST only.
# `record --listed` takes that `listed=` time, not the time the pass ends, so a ticket changed while the pass ran is in the
# next triage set (optivem/claude-skills#967).
#
# `set` (optivem/claude-skills#1042): the whole triage-set step of one repo, from `anchor`, `priority.sh open-list --body`,
# `commit-map.sh` (the two side by side), then `fingerprints.sh unchanged`, `fresh` and `in-progress.sh` (side by side).
# The set: every open issue on a full pass; else those updated after `since` less the ones whose fingerprint is
# unchanged, plus those a commit since `since` names. Writes `<owner>-<repo>.list.jsonl` and `.map.txt` to --scratch.
# Prints the anchor lines, the commit map's `ref=` line, `list=`, `map=`, one `ticket #<N> <mark>` per ticket of the set
# (`outside`: an outside account's; `in-flight`: a running run holds it; `fresh`: nothing changed since filing and no
# commit names it; `read`: needs a code read), `set=<n> read=<r> fresh=<f> outside=<o> in-flight=<i> unchanged=<u>
# labels-only=<b>`, `numbers=` (the set), `classify=` (the set less outside and in-flight), then in-progress.sh's lines
# (not run for an empty set). The helper limits count `read=` only. Behind `behind=unknown` no ticket is `fresh`.
# A read that fails stops with that script's exit code, never an empty set.
#
# `fresh` (optivem/claude-skills#848, local git only, no gh call; run after commit-map.sh fetched): for each issue of
# the `priority.sh open-list` file (outside accounts skipped; `--only`: just those numbers), prints `fresh #<N> <why>`
# when no commit on <ref> (default origin's HEAD branch) since its created_at touches the files its body names (paths
# that exist on <ref>, globs allowed), or, when it names none, when <ref> has no commit at all since its filing. Such a
# ticket is still-valid without a code read: nothing has changed under it since it was written.
#
# `cost` (optivem/claude-skills#946, local only): --in-review is the output of `gh-optivem.sh tickets list inReview --json`,
# --checked that of `review-record.sh check`. With 10 or more In review tickets (of --only) it prints
# `cost: <M> In review tickets: <K> close from their recorded review, <J> need a code read, about <T>k tokens` (11k a
# ticket, measured on 78 tickets on 2026-12-22), and `close-step: <files>` when a workflow or shell script of the repo itself
# moves or closes tickets (at most 5): running that step may close them without a triage. Fewer: no output.
#
# `missed` (optivem/claude-skills#1111): counts the `Missed check:` line of the `## Diagnosis` section over the Bugs
# closed in the previous calendar month (UTC), one list call per `--repo` (default: <dir>'s repo). Prints `done=<month>`
# and lists nothing when the repo variable OPTIVEM_MISSED_CHECKS of <dir> already holds that month; else `month=`,
# `bugs=`, `unknown=` (no line, or a name not on the list), `none=`, `not_planned=` (not counted in bugs), a
# `missed <count> <check>: <refs>` line per check, most first, and `weakest=<check>[, <check>]`. Only names on the list
# are ever printed, never other body text. `--record <month>` writes the variable.
#
# Exit codes: 0 ok, 1 failure (the variable could not be written), 2 bad arguments, 5 repo not attached to this session.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '4,9p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

cmd="${1:-}"; [ -n "$cmd" ] || usage; shift
case "$cmd" in anchor|set|record|fresh|cost|missed) ;; *) usage ;; esac
dir=.; now=""; kind=""; listed=""; list=""; ref=""; only=""; inreview=""; checked=""; repos=(); month=""; scratch=""; tracking=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --scratch) [ "$cmd" = set ] && [ $# -ge 2 ] || usage; scratch="$2"; shift 2 ;;
    --tracking) [ "$cmd" = set ] && [ $# -ge 2 ] || usage; tracking="$2"; shift 2 ;;
    --listed) [ $# -ge 2 ] || usage; listed="$2"; shift 2 ;;
    --now) [ $# -ge 2 ] || usage; now="$2"; shift 2 ;;
    --full|--pass) kind="${1#--}"; shift ;;
    --list) [ $# -ge 2 ] || usage; list="$2"; shift 2 ;;
    --in-review) [ $# -ge 2 ] || usage; inreview="$2"; shift 2 ;;
    --checked) [ $# -ge 2 ] || usage; checked="$2"; shift 2 ;;
    --ref) [ $# -ge 2 ] || usage; ref="$2"; shift 2 ;;
    --repo) [ $# -ge 2 ] || usage; repos+=("$2"); shift 2 ;;
    --record) [ $# -ge 2 ] || usage; month="$2"; shift 2 ;;
    --only) [ $# -ge 2 ] || usage; only=" $(tr ',#' '  ' <<<"$2") "; shift 2 ;;
    *) usage ;;
  esac
done
cmd_set() {
  local head since repo list map rows cands behind ref p1 p2 p3 rc1 rc2 rc3
  local priority="${OPTIVEM_PRIORITY_SH:-$here/priority.sh}" cmap="${OPTIVEM_COMMIT_MAP_SH:-$here/commit-map.sh}"
  local prints="${OPTIVEM_FINGERPRINTS_SH:-$here/fingerprints.sh}" inprog="${OPTIVEM_IN_PROGRESS_SH:-$here/in-progress.sh}"
  [ -n "$scratch" ] || usage
  mkdir -p "$scratch" || die "could not make $scratch"
  repo="$(repo_of "$dir")" || exit $?
  list="$scratch/${repo//\//-}.list.jsonl"; map="$scratch/${repo//\//-}.map.txt"
  # The anchor comes first: its listed= time must be before the list (optivem/claude-skills#967).
  head="$(bash "$here/triage-set.sh" anchor -C "$dir" ${now:+--now "$now"} | tr -d '\r')" || exit $?
  since="$(sed -n 's/^since=//p' <<<"$head")"
  t="$(mktemp -d)"; trap 'rm -rf "$t" "$errf"' EXIT
  bash "$priority" -C "$dir" open-list --body --out "$list" >/dev/null & p1=$!
  bash "$cmap" -C "$dir" ${since:+--since "$since"} >"$map" & p2=$!
  rc1=0; wait "$p1" || rc1=$?
  rc2=0; wait "$p2" || rc2=$?
  [ "$rc1" -eq 0 ] || { echo "optivem: could not list the open issues of $repo" >&2; exit "$rc1"; }
  [ "$rc2" -eq 0 ] || { echo "optivem: commit-map.sh failed for $repo" >&2; exit "$rc2"; }
  tr -d '\r' <"$map" >"$t/map"; cp "$t/map" "$map"
  ref="$(sed -n '1s/^ref=\([^ ]*\) .*/\1/p' "$map")"; behind="$(sed -n '1s/.* behind=//p' "$map")"
  [ -n "$ref" ] && [ -n "$behind" ] || die "commit-map.sh printed no ref= line for $repo"
  jq -r --arg since "$since" '[.number, (if $since == "" or .updated_at > $since then 1 else 0 end), (if .outside then 1 else 0 end)] | @tsv' "$list" |
    tr -d '\r' >"$t/rows" || die "could not read the issue list $list"
  cands="$(awk -F'\t' 'FILENAME == ARGV[1] { if ($0 ~ /^#[0-9]+\t/) named[substr($1, 2)] = 1; next }
    $2 == 1 || ($1 in named) { printf "%s ", $1 }' "$t/map" "$t/rows")"
  : >"$t/same"; : >"$t/fresh"; : >"$t/prog"
  if [ -n "$cands" ]; then
    p1=""; p2=""; rc1=0; rc2=0; rc3=0
    if [ -n "$since" ]; then bash "$prints" unchanged --skill triage -C "$dir" --list "$list" >"$t/same" & p1=$!; fi
    if [ "$behind" != unknown ]; then bash "$here/triage-set.sh" fresh -C "$dir" --list "$list" --ref "$ref" --only "$cands" >"$t/fresh" & p2=$!; fi
    bash "$inprog" -C "$dir" ${tracking:+--tracking "$tracking"} >"$t/prog" & p3=$!
    [ -z "$p1" ] || wait "$p1" || rc1=$?
    [ -z "$p2" ] || wait "$p2" || rc2=$?
    wait "$p3" || rc3=$?
    [ "$rc1" -eq 0 ] || { echo "optivem: fingerprints.sh unchanged failed for $repo" >&2; exit "$rc1"; }
    [ "$rc2" -eq 0 ] || { echo "optivem: the fresh check failed for $repo" >&2; exit "$rc2"; }
    # exit 5 (repo not attached): the skill skips the in-progress list and says so
    [ "$rc3" -eq 0 ] || [ "$rc3" -eq 5 ] || { echo "optivem: in-progress.sh failed for $repo" >&2; exit "$rc3"; }
    [ "$rc3" -ne 5 ] || echo "note=in-progress list skipped (repo not attached): no ticket is marked in-flight" >>"$t/prog"
  fi
  echo "$head"
  head -n1 "$map"
  [ "$behind" != unknown ] || echo "note=behind=unknown: no ticket is marked fresh"
  echo "list=$list"; echo "map=$map"
  awk -F'\t' -v full="$([ -n "$since" ] || echo 1)" '
    { sub(/\r$/, "") }
    FILENAME == ARGV[1] { if ($0 ~ /^#[0-9]+\t/) named[substr($1, 2)] = 1; next }
    FILENAME == ARGV[2] { if (match($0, /"number":[0-9]+/)) same[substr($0, RSTART + 9, RLENGTH - 9)] = 1; next }
    FILENAME == ARGV[3] { if (split($0, w, " ") > 1 && w[1] == "fresh") fresh[substr(w[2], 2)] = 1; next }
    FILENAME == ARGV[4] { if (split($0, w, " ") > 1 && w[1] == "live") { n = w[2]; sub(/^.*#/, "", n); live[n] = 1 } next }
    { if ($2 != 1 && !($1 in named)) { unchanged++; next }
      if (full != 1 && ($1 in same) && !($1 in named)) { labels++; next }
      if ($3 == 1) m = "outside"; else if ($1 in live) m = "in-flight"
      else if (($1 in fresh) && !($1 in named)) m = "fresh"; else m = "read"
      print "ticket #" $1 " " m; c[m]++; total++; nums = nums (nums == "" ? "" : " ") $1
      if (m == "read" || m == "fresh") cls = cls (cls == "" ? "" : " ") $1 }
    END { printf "set=%d read=%d fresh=%d outside=%d in-flight=%d unchanged=%d labels-only=%d\n", total, c["read"], c["fresh"], c["outside"], c["in-flight"], unchanged, labels
      print "numbers=" nums; print "classify=" cls }' "$t/map" "$t/same" "$t/fresh" "$t/prog" "$t/rows"
  tr -d '\r' <"$t/prog"
}
if [ "$cmd" = set ]; then cmd_set; exit 0; fi
if [ "$cmd" = cost ]; then
  [ -n "$inreview" ] && [ -n "$checked" ] || usage
  [ -r "$inreview" ] && [ -r "$checked" ] || die "cannot read $inreview or $checked"
  nums="$(jq -r .number "$inreview" | tr -d '\r')" || die "$inreview is not the output of gh-optivem.sh tickets list inReview --json"
  m=0 k=0
  for n in $nums; do
    [ -z "$only" ] || [[ "$only" == *" $n "* ]] || continue
    m=$((m + 1))
    # every line met: `reviewed #N <shas> <T>/<T>`
    ! tr -d '\r' <"$checked" | awk -v r="#$n" '$1 == "reviewed" && $2 == r { split($4, a, "/"); f = (a[1] > 0 && a[1] == a[2]) } END { exit !f }' || k=$((k + 1))
  done
  [ "$m" -ge 10 ] || exit 0
  echo "cost: $m In review tickets: $k close from their recorded review, $((m - k)) need a code read, about $(((m - k) * 11))k tokens"
  rc=0
  steps="$(git -C "$dir" grep -lE 'gh issue close|state=closed|tickets acceptance|tickets move .*(done|inAcceptance)' HEAD -- '.github/workflows' '*.sh' ':!*test*')" || rc=$?
  [ "$rc" -le 1 ] || die "could not search $dir for a step that closes tickets (git grep exit $rc)"
  [ -z "$steps" ] || echo "close-step: $(tr -d '\r' <<<"$steps" | sed 's/^HEAD://' | awk 'NR <= 5 { printf "%s%s", (NR > 1 ? ", " : ""), $0 }')"
  exit 0
fi
if [ "$cmd" = fresh ]; then
  [ -n "$list" ] || usage
  [ -r "$list" ] || die "cannot read the issue list $list"
  if [ -z "$ref" ]; then
    ref="$(git -C "$dir" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | tr -d '\r' || true)"
    [ -n "$ref" ] || ref=origin/main
  fi
  git -C "$dir" rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1 || die "no ref $ref in $dir (run commit-map.sh first, it fetches)"
  files="$(mktemp)"; trap 'rm -f "$files"' EXIT
  git -C "$dir" ls-tree -r --name-only "$ref" | tr -d '\r' > "$files"
  # One jq pass for the path-like words of every body and one awk pass to keep those that name a file or folder of
  # <ref> (optivem/claude-skills#1136): no program start per ticket or word, only the git log below.
  jq -r 'select((.outside // false) | not) | "T\t\(.number)\t\(.created_at)",
      ((.body // "") | gsub("https?://[^[:space:])>]+"; "") | [scan("[A-Za-z0-9_.*-]+(?:/[A-Za-z0-9_.*-]+)+")] | unique[] | "P\t\(.)")' "$list" |
  tr -d '\r' | awk -F'\t' '
    FNR == NR { p = $0; while (p != "") { have[p] = 1; if (!sub(/\/[^\/]*$/, "", p)) break } next }
    $1 == "T" { if (row != "") print row; row = $2 "\t" $3; next }
    { tok = $2; sub(/[.]+$/, "", tok); if (tok == "") next
      hit = (tok in have)
      if (!hit && index(tok, "*")) {
        re = tok; gsub(/[.]/, "[.]", re); gsub(/[*]/, "[^/]*", re); re = "^" re "$"
        for (p in have) if (p ~ re) { hit = 1; break }
      }
      if (hit) row = row "\t" tok }
    END { if (row != "") print row }' "$files" - |
  while IFS=$'\t' read -r -a f; do
    num="${f[0]}" created="${f[1]}"
    [ -z "$only" ] || [[ "$only" == *" $num "* ]] || continue
    paths=()
    for tok in "${f[@]:2}"; do paths+=(":(glob)$tok" ":(glob)$tok/**"); done
    if [ "${#paths[@]}" -gt 0 ]; then
      hit="$(git -C "$dir" log -1 --format=%h --since="$created" "$ref" -- "${paths[@]}" 2>/dev/null | tr -d '\r')"
      [ -n "$hit" ] || echo "fresh #$num no commit on $ref since its filing ($created) touches the files it names"
    else
      hit="$(git -C "$dir" log -1 --format=%h --since="$created" "$ref" 2>/dev/null | tr -d '\r')"
      [ -n "$hit" ] || echo "fresh #$num no commit on $ref since its filing ($created)"
    fi
  done
  exit 0
fi
[ -n "$now" ] || now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
epoch() { date -u -d "$1" +%s 2>/dev/null; }
repo="$(repo_of "$dir")"
if [ "$cmd" = missed ]; then
  mark=""; rc=0
  mark="$(gh_t api "repos/$repo/actions/variables/OPTIVEM_MISSED_CHECKS" --jq .value 2>"$errf")" || rc=$?
  mark="${mark%$'\r'}"; had=1
  if [ "$rc" -ne 0 ]; then
    ! grep -q "$unattached" "$errf" || { echo "optivem: $repo isn't attached to this session; attach it and retry" >&2; exit 5; }
    grep -q 'HTTP 404' "$errf" && had=0 || echo "note=OPTIVEM_MISSED_CHECKS on $repo unreadable: counted again"
    mark=""
  fi
  if [ -n "$month" ]; then
    [[ "$month" =~ ^[0-9]{4}-(0[1-9]|1[0-2])$ ]] || { echo "optivem: --record needs a month, YYYY-MM" >&2; exit 2; }
    if [ "$had" -eq 1 ]; then a=(-X PATCH "repos/$repo/actions/variables/OPTIVEM_MISSED_CHECKS"); else a=(-X POST "repos/$repo/actions/variables"); fi
    gh_t api "${a[@]}" -f name=OPTIVEM_MISSED_CHECKS -f value="$month" >/dev/null 2>"$errf" || { cat "$errf" >&2; die "could not write OPTIVEM_MISSED_CHECKS on $repo (needs repo admin)"; }
    echo "recorded=$month"; exit 0
  fi
  today="$(date -u -d "$now" +%Y-%m-%d 2>/dev/null)" || die "--now '$now' is not a date"
  prev="$(date -u -d "${today%-*}-01 -1 day" +%Y-%m)"
  if [[ "$mark" =~ ^[0-9]{4}-[0-9]{2}$ ]] && ! [[ "$mark" < "$prev" ]]; then echo "done=$mark"; exit 0; fi
  [ "${#repos[@]}" -gt 0 ] || repos=("$repo")
  rows="$(mktemp)"; trap 'rm -f "$errf" "$rows"' EXIT
  # One row per closed Bug of the month: <ref> TAB <check | none | unknown | not_planned>
  prog='.[] | select(.pull_request == null and ((.closed_at // "") | startswith($month)))
    | select((.type.name // "") as $t | if $t != "" then $t == "Bug" else any(.labels[]?.name; ascii_downcase == "bug") end)
    | (reduce ((.body // "") | gsub("\r"; "") | split("\n")[]) as $l ({in: false, v: null};
        if ($l | test("^##[ \t]+Diagnosis"; "i")) then .in = true
        elif ($l | test("^##?[ \t]")) then .in = false
        elif .in and ($l | test("^[ \t]*(- )?[*]*Missed check[*]*:"; "i"))
        then .v = ($l | sub("^[^:]*:[*` \t]*"; "") | ascii_downcase) else . end) | .v // "") as $v
    | ($v | [capture("^(?<c>unit test|integration test|contract test|acceptance test|e2e test|lint|build|pipeline|code review|refine|monitoring|none)($|[^a-z0-9])").c] | .[0] // "unknown") as $c
    | [$repo + "#" + (.number | tostring), if .state_reason == "not_planned" then "not_planned" else $c end] | @tsv'
  [ ${#repos[@]} -le 1 ] || gh_pace
  pages="$(mktemp -d)"; trap 'rm -rf "$errf" "$rows" "$pages"' EXIT
  # One page of the closed issues of $r. The pages are read 12 at a time until one is empty (optivem/claude-skills#1136):
  # one after another, as --paginate does, took about 2 s a page. They stay files, which jq reads; none passes the shell.
  # gh keeps only the fields prog reads, about a third of the answer.
  page() { ghs api "repos/$r/issues?state=closed&since=$prev-01T00:00:00Z&per_page=100&page=$1" \
    --jq '[.[] | {number, pull_request, closed_at, type, labels, state_reason, body}]'; }
  # Sets files, the pages of $r in order.
  closed_issues() {
    local from=1 k f end pids rc w
    files=()
    while :; do
      pids=()
      for ((k = 0; k < 12; k++)); do
        ( errf="$pages/$k.gh"; page $((from + k)) ) >"$pages/$i.$((from + k))" 2>"$pages/$k.err" & pids[k]=$!
      done
      rc=0
      for ((k = 0; k < 12; k++)); do
        w=0; wait "${pids[k]}" || w=$?
        if [ "$w" -ne 0 ] && [ "$rc" -eq 0 ]; then rc="$w"; cat "$pages/$k.err" >&2; fi
      done
      [ "$rc" -eq 0 ] || return "$rc"
      for ((k = 0; k < 12; k++)); do
        f="$pages/$i.$((from + k))"
        [ -s "$f" ] || return 1   # a page with no answer at all is a failed read, never the end
        files+=("$f")
      done
      # The pages follow each other, so the list has ended when the last one is empty.
      end="$(jq length "$f" | tr -d '\r')" || return 1
      [ "$end" != 0 ] || return 0
      from=$((from + 12))
    done
  }
  i=0
  for r in "${repos[@]}"; do
    closed_issues || die "could not list the closed issues of $r"
    jq -r --arg month "$prev" --arg repo "$r" "$prog" "${files[@]}" | tr -d '\r' >>"$rows" || die "could not read the issue list of $r"
    i=$((i + 1))
  done
  n() { awk -F'\t' -v c="$1" '$2 == c' "$rows" | wc -l | tr -d ' '; }
  echo "month=$prev"
  echo "bugs=$(awk -F'\t' '$2 != "not_planned"' "$rows" | wc -l | tr -d ' ')"
  echo "unknown=$(n unknown)"; echo "none=$(n none)"; echo "not_planned=$(n not_planned)"
  missed="$(awk -F'\t' '$2 != "unknown" && $2 != "none" && $2 != "not_planned" { k[$2]++; r[$2] = r[$2] " " $1 } END { for (c in k) printf "missed %d %s:%s\n", k[c], c, r[c] }' "$rows" | LC_ALL=C sort -k2,2nr -k3)"
  if [ -n "$missed" ]; then
    echo "$missed"
    awk 'NR == 1 { top = $2 } $2 == top { s = $0; sub(/^missed [0-9]+ /, "", s); sub(/:.*/, "", s); w = w (w == "" ? "" : ", ") s } END { print "weakest=" w }' <<<"$missed"
  fi
  exit 0
fi
full_days="$(bash "$here/config.sh" --get triage.fullPassDays "$dir" | tr -d '\r')" || die "could not read the triage.fullPassDays setting (config.sh failed)"
[[ "$full_days" =~ ^[1-9][0-9]*$ ]] || die "the triage.fullPassDays setting '$full_days' is not a count of days (a whole number, 1 or more)"

var=""; varerr=0
read_var() {
  local out rc=0
  out="$(gh_t api "repos/$repo/actions/variables/OPTIVEM_LAST_TRIAGE" --jq .value 2>"$errf")" || rc=$?
  if [ "$rc" -ne 0 ]; then
    if grep -q "$unattached" "$errf"; then echo "optivem: $repo isn't attached to this session; attach it and retry" >&2; exit 5; fi
    grep -q 'HTTP 404' "$errf" || varerr=1   # 404: never recorded; anything else: unreadable
    return 0
  fi
  var="$(tr -d '\r' <<<"$out")"
}
read_var

case "$cmd" in
record)
  [ -n "$kind" ] || usage
  [ -n "$listed" ] && epoch "$listed" >/dev/null || { echo "optivem: triage-set.sh record needs --listed <iso>, the listed= time anchor printed before the pass listed the issues" >&2; exit 2; }
  last_pass="$listed"; last_full="${var#*,}"
  [ "$var" != "${var#*,}" ] || last_full=""
  [ "$kind" != full ] || last_full="$listed"
  [ "$varerr" -eq 0 ] || echo "optivem: OPTIVEM_LAST_TRIAGE could not be read; recording this pass over it" >&2
  val="$last_pass,$last_full"
  if [ -n "$var" ]; then m=PATCH; p="repos/$repo/actions/variables/OPTIVEM_LAST_TRIAGE"; else m=POST; p="repos/$repo/actions/variables"; fi
  if [ "$m" = PATCH ]; then gh_t api -X PATCH "$p" -f name=OPTIVEM_LAST_TRIAGE -f value="$val" >/dev/null 2>"$errf" || { cat "$errf" >&2; die "could not write OPTIVEM_LAST_TRIAGE on $repo (needs repo admin)"; }
  else gh_t api -X POST "$p" -f name=OPTIVEM_LAST_TRIAGE -f value="$val" >/dev/null 2>"$errf" || { cat "$errf" >&2; die "could not write OPTIVEM_LAST_TRIAGE on $repo (needs repo admin)"; }
  fi
  echo "recorded=$val"
  ;;
anchor)
  echo "listed=$now"
  last_pass=""; last_full=""
  if [ -n "$var" ]; then last_pass="${var%%,*}"; last_full="${var#*,}"; [ "$var" != "$last_full" ] || last_full=""; fi
  for v in "$last_pass" "$last_full"; do
    [ -z "$v" ] || epoch "$v" >/dev/null || { varerr=1; last_pass=""; last_full=""; break; }
  done
  if [ "$varerr" -eq 1 ]; then
    echo "mode=full"; echo "note=OPTIVEM_LAST_TRIAGE unreadable or malformed: full pass"; exit 0
  fi
  if [ -z "$last_full" ]; then
    echo "mode=full"; echo "note=no full pass recorded yet: full pass"; exit 0
  fi
  if [ $(( $(epoch "$now") - $(epoch "$last_full") )) -gt $((full_days * 86400)) ]; then
    echo "mode=full"; echo "note=last full pass $last_full is over $full_days days old: full pass due"; exit 0
  fi
  since="$last_pass"; what="last triage pass"
  echo "mode=incremental"; echo "anchor=$what"; echo "since=$since"
  echo "note=re-reads issues updated after the $what ($since)"
  ;;
esac
