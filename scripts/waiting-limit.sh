#!/usr/bin/env bash
# May /optivem:implement start a new ticket of this repo, given what already waits for the user (optivem/claude-skills#1112)?
# Counts the open tickets In review plus those with an unanswered question under `## Open questions` (lib.sh's
# `unanswered`, the rule next-refine.sh uses), each ticket once; `deferred` and `parked` questions don't wait, and the
# body of an outside account's ticket is not read. One list call. Apart from status.sh, whose full report takes minutes.
# Usage: waiting-limit.sh [-C <clone>] [--wait <seconds>]
#   --wait  while over the limit, count again every 300s for at most <seconds>; prints the last answer only
# Output, one line, tab-separated: ok|over|unread <text>. No `implement.waitingLimit` set: no output and no GitHub call.
# Exit codes: 0 start it (no number, or at most that many wait), 1 more than the number wait, 2 bad arguments or setting,
# 3 the count can't be read (said, never zero; the run goes on).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '6,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

dir=. wait_s=0
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --wait) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; wait_s="$2"; shift 2 ;;
    *) usage ;;
  esac
done
limit="$(bash "$here/config.sh" --get implement.waitingLimit "$dir")" \
  || { echo "optivem: could not read implement.waitingLimit of $dir (config.sh failed)" >&2; exit 2; }
[ -n "$limit" ] || exit 0
[[ "$limit" =~ ^[0-9]+$ ]] || { echo "optivem: implement.waitingLimit of $dir is not a whole number or null: $limit" >&2; exit 2; }

err="$(mktemp)" || { echo "optivem: could not create a temporary file" >&2; exit 3; }
trap 'rm -f "$err" "$errf"' EXIT
unread() { printf 'unread\t%s: what waits for the user could not be counted: %s. The run goes on.\n' "${repo:-$dir}" "$1"; return 3; }
last_err() { local w; w="$(tr -d '\r' <"$err" | grep -m1 .)"; printf '%s' "${w:-$1}"; }

count() {
  local il th issues line
  repo="$(repo_of "$dir" 2>"$err")" || { unread "$(last_err "no GitHub origin remote")"; return; }
  il="$(ignore_labels "$dir" 2>"$err")" || { unread "$(last_err "the ignoreLabels setting could not be read")"; return; }
  th="$(ticket_headings "$dir" 2>"$err")" || { unread "$(last_err "the headings setting could not be read")"; return; }
  issues="$(ghs api --paginate "repos/$repo/issues?state=open&per_page=100" \
    --jq "$outside_jq"'.[] | select(.pull_request | not) | '"$(ignore_select "$il")"' | select([.labels[].name | ascii_downcase] | index(["run"]) | not)
      | {number, body: (if (.author_association | outside) then "" else (.body // "") end), labels: [.labels[].name | ascii_downcase], status: (.status.name // "")}' 2>"$err")" \
    || { unread "$(last_err "could not list the open issues")"; return; }
  line="$(jq -r -s --argjson th "$th" --argjson limit "$limit" --arg r "$repo" --arg review "$(native_status inReview)" "$body_defs"'
    def refs: map("#\(.number)") | join(", ");
    (map(select((.status | ascii_downcase) == ($review | ascii_downcase)))) as $rv
    | (map(select((.status | ascii_downcase) != ($review | ascii_downcase) and (any(.labels[]; IN("deferred", "parked")) | not)
          and (lines as $l | unanswered($l) | length > 0)))) as $q
    | (($rv | length) + ($q | length)) as $n
    | if $n <= $limit then "ok\t\($r): \($n) waiting for you, at most implement.waitingLimit \($limit)"
      else "over\t\($r): no new ticket, \($n) tickets wait for you, more than implement.waitingLimit \($limit): "
        + ([if $rv == [] then empty else "in review \($rv | length) (\($rv | refs))" end,
            if $q == [] then empty else "unanswered questions \($q | length) (\($q | refs))" end] | join(", "))
        + ". To free it: deploy or test the In review ones and close them, answer the questions (/optivem:refine), or raise the limit"
      end' <<<"$issues" 2>"$err")" || { unread "$(last_err "jq failed on the issue list")"; return; }
  line="${line%$'\r'}"
  printf '%s\n' "$line"
  [[ "$line" == ok* ]]
}

poll=300 waited=0
while true; do
  rc=0; out="$(count)" || rc=$?
  [ "$rc" -eq 1 ] && [ "$waited" -lt "$wait_s" ] || break
  "${OPTIVEM_WAITING_SLEEP:-sleep}" "$poll"; waited=$((waited + poll))
done
printf '%s\n' "$out"
exit "$rc"
