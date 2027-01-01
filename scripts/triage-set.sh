#!/usr/bin/env bash
# Which issues does a triage pass re-read? The anchor is this repo's last triage pass, whatever ran since: an
# implement run never moves it (optivem/claude-skills#950). A full pass is due when the last full pass is over `triage.fullPassDays` (default 7) days old (optivem/claude-skills#420, #548).
# Usage: triage-set.sh anchor -C <dir> [--now <iso>]                             print the listing time, mode and anchor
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
usage() { sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

cmd="${1:-}"; [ -n "$cmd" ] || usage; shift
case "$cmd" in anchor|record|fresh|cost|missed) ;; *) usage ;; esac
dir=.; now=""; kind=""; listed=""; list=""; ref=""; only=""; inreview=""; checked=""; repos=(); month=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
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
  for r in "${repos[@]}"; do
    json="$(ghs api --paginate "repos/$r/issues?state=closed&since=$prev-01T00:00:00Z&per_page=100")" || die "could not list the closed issues of $r"
    jq -r --arg month "$prev" --arg repo "$r" "$prog" <<<"$json" | tr -d '\r' >>"$rows" || die "could not read the issue list of $r"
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
