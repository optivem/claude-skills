#!/usr/bin/env bash
# Which issues does a triage pass re-read? The anchor is the later of this repo's last triage pass and the last
# `Implement run` tracking issue; a full pass is due when the last full pass is over `triage.fullPassDays` (default 7) days old (optivem/claude-skills#420, #548).
# Usage: triage-set.sh anchor -C <dir> [--tracking <owner/repo>] [--now <iso>]   print the mode and anchor
#        triage-set.sh record -C <dir> --full|--pass [--now <iso>]               record that a pass ran
#        triage-set.sh fresh -C <dir> --list <file> [--ref <ref>] [--only "<N>..."]  tickets nothing changed since filing
#        triage-set.sh cost -C <dir> --in-review <file> --checked <file> [--only "<N>..."]  what many In review tickets will cost
# The last pass is the repo variable OPTIVEM_LAST_TRIAGE (`<last pass>,<last full pass>`, ISO UTC), so every
# computer sees it. `--tracking`: the repo holding the `Implement run` issues (default: the clone's repo; `none`: no
# such issues). `anchor` prints `mode=full|incremental`, `anchor=<what>`, `since=<iso>` (incremental only) and
# `note=<why>`; an unreadable variable is a full pass, said in `note`, never an error. REST only.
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
# Exit codes: 0 ok, 1 failure (the variable could not be written), 2 bad arguments, 5 repo not attached to this session.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

cmd="${1:-}"; [ -n "$cmd" ] || usage; shift
case "$cmd" in anchor|record|fresh|cost) ;; *) usage ;; esac
dir=.; tracking=""; now=""; kind=""; list=""; ref=""; only=""; inreview=""; checked=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --tracking) [ $# -ge 2 ] || usage; tracking="$2"; shift 2 ;;
    --now) [ $# -ge 2 ] || usage; now="$2"; shift 2 ;;
    --full|--pass) kind="${1#--}"; shift ;;
    --list) [ $# -ge 2 ] || usage; list="$2"; shift 2 ;;
    --in-review) [ $# -ge 2 ] || usage; inreview="$2"; shift 2 ;;
    --checked) [ $# -ge 2 ] || usage; checked="$2"; shift 2 ;;
    --ref) [ $# -ge 2 ] || usage; ref="$2"; shift 2 ;;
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
  jq -r 'select((.outside // false) | not) | [.number, .created_at, ((.body // "") | @base64)] | @tsv' "$list" | tr -d '\r' |
  while IFS=$'\t' read -r num created body64; do
    [ -z "$only" ] || [[ "$only" == *" $num "* ]] || continue
    body="$(printf '%s' "$body64" | base64 -d 2>/dev/null || true)"
    paths=()
    while IFS= read -r tok; do
      while [[ "$tok" == *. ]]; do tok="${tok%.}"; done
      [ -n "$tok" ] || continue
      re="$(sed -e 's/[.]/[.]/g' -e 's|[*]|[^/]*|g' <<<"$tok")"
      grep -qE "^$re(/|\$)" "$files" || continue
      paths+=(":(glob)$tok" ":(glob)$tok/**")
    done < <(sed -E 's#https?://[^[:space:])>]+##g' <<<"$body" | grep -oE '[A-Za-z0-9_.*-]+(/[A-Za-z0-9_.*-]+)+' | sort -u)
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
full_days="$(bash "$here/config.sh" --get triage.fullPassDays "$dir" | tr -d '\r')" || die "could not read the triage.fullPassDays setting (config.sh failed)"
[[ "$full_days" =~ ^[1-9][0-9]*$ ]] || die "the triage.fullPassDays setting '$full_days' is not a count of days (a whole number, 1 or more)"
[ -n "$tracking" ] || tracking="$repo"

var=""; varerr=0
read_var() {
  local out rc=0
  out="$(gh api "repos/$repo/actions/variables/OPTIVEM_LAST_TRIAGE" --jq .value 2>"$errf")" || rc=$?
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
  last_pass="$now"; last_full="${var#*,}"
  [ "$var" != "${var#*,}" ] || last_full=""
  [ "$kind" != full ] || last_full="$now"
  [ "$varerr" -eq 0 ] || echo "optivem: OPTIVEM_LAST_TRIAGE could not be read; recording this pass over it" >&2
  val="$last_pass,$last_full"
  if [ -n "$var" ]; then m=PATCH; p="repos/$repo/actions/variables/OPTIVEM_LAST_TRIAGE"; else m=POST; p="repos/$repo/actions/variables"; fi
  if [ "$m" = PATCH ]; then gh api -X PATCH "$p" -f name=OPTIVEM_LAST_TRIAGE -f value="$val" >/dev/null 2>"$errf" || { cat "$errf" >&2; die "could not write OPTIVEM_LAST_TRIAGE on $repo (needs repo admin)"; }
  else gh api -X POST "$p" -f name=OPTIVEM_LAST_TRIAGE -f value="$val" >/dev/null 2>"$errf" || { cat "$errf" >&2; die "could not write OPTIVEM_LAST_TRIAGE on $repo (needs repo admin)"; }
  fi
  echo "recorded=$val"
  ;;
anchor)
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
  impl=""
  if [ "$tracking" != none ]; then
    impl="$(gh api -X GET search/issues -f q="repo:$tracking is:issue in:title \"Implement run\"" -f sort=created -f order=desc -f per_page=1 --jq '.items[0].created_at // empty' 2>/dev/null | tr -d '\r')" || impl=""
  fi
  since="$last_pass"; what="last triage pass"
  if [ -n "$impl" ] && [ "$(epoch "$impl")" -gt "$(epoch "$since")" ]; then since="$impl"; what="last implement run"; fi
  echo "mode=incremental"; echo "anchor=$what"; echo "since=$since"
  echo "note=re-reads issues updated after the $what ($since)"
  ;;
esac
