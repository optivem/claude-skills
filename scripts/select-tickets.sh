#!/usr/bin/env bash
# The one ticket selector of the skills that take issue refs (optivem/claude-skills#888): dates and number ranges to the
# refs of the open issues they mean, so no session improvises its own `gh` search. Read-only, REST only.
# Usage: select-tickets.sh [-C <dir>] [--workspace] [--scope] [--repo <x>]... [--label <label>]... [--top <N>] <token>...
#   <token>: a selector
#     today | yesterday              created on that day
#     2026-12-21                     created on that date
#     2026-12-18..2026-12-21         created from the first date to the last, both included
#     week | fortnight | month       created from 7 days, 14 days or a month ago to today, both included
#     last week|fortnight|month      the same (optivem/claude-skills#965)
#     last <N> days|weeks|months     the same, N of them back from today (N: 1 to 9999; singular too)
#                                    A month back to a day that month lacks means its last day. The words are separate
#                                    arguments or one quoted one; the dates used are printed on stderr.
#     #514..#528 | 514-528           numbered from the first to the last, both included
#   or a plain ref: #12, <repo>#12, <owner>/<repo>#12, an issue URL (printed as <owner>/<repo>#12; no filter applies).
#   Days are the machine's local days (TZ is honoured), a 23 or 25 hour day of a daylight-saving change included.
#   Selectors match the open issues (no pull requests, no `run` or `pending-verification` tickets, no ignoreLabels ones) of the repos in scope:
#   the flags as scope.sh reads them; none: the current repo, or the repos of its own scope.json.
#   --label  keep the matches carrying the label (repeatable: all of them)
#   --top    at most N matches, by priority label (P0 first, none = P2), then oldest
# Output: one <owner>/<repo>#<N> per line: the plain refs as given, then the matches in that order, each ref once.
# Exit codes: 0 ok, 1 error (a failed gh call is an error, never an empty match), 2 bad arguments or an unknown form,
# 4 nothing matched (one line on stderr), 5 not reachable from this session.
# Needs GNU date (Git Bash, Linux; macOS: `brew install coreutils`, used as gdate).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"
gh_time_limit

forms='today, yesterday, a date (2026-12-21), a date range (2026-12-18..2026-12-21), a period ending today (week, fortnight, month, last week|fortnight|month, last <N> days|weeks|months), a number range (#514..#528 or 514-528), or a ref (#12, <repo>#12, <owner>/<repo>#12, an issue URL)'
usage() { sed -n '4p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
bad() { echo "optivem: $1; accepted forms: $forms" >&2; exit 2; }

DATE=date; command -v gdate >/dev/null 2>&1 && DATE=gdate
"$DATE" -u -d '2000-01-01 +1 day' +%F >/dev/null 2>&1 || die "this needs GNU date (macOS: brew install coreutils)"

dir=. top="" scope_args=() labels=() tokens=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --workspace|--scope) scope_args+=("$1"); shift ;;
    --repo) [ -n "${2:-}" ] || usage; scope_args+=(--repo "$2"); shift 2 ;;
    --label) [ -n "${2:-}" ] || usage; labels+=("$2"); shift 2 ;;
    --top) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || { echo "optivem: --top needs a whole number, 1 or more" >&2; exit 2; }; top="$2"; shift 2 ;;
    -*) usage ;;
    *) tokens+=("$1"); shift ;;
  esac
done
[ ${#tokens[@]} -gt 0 ] || usage

# A calendar date, checked (2026-02-30 is not one). -u: pure calendar arithmetic, no daylight-saving gaps.
real_date() { [ "$("$DATE" -u -d "$1" +%F 2>/dev/null)" = "$1" ]; }
today=""
# OPTIVEM_NOW (epoch seconds) replaces the clock in the tests.
local_today() { [ -n "$today" ] || today="$("$DATE" ${OPTIVEM_NOW:+-d "@$OPTIVEM_NOW"} +%F)" || die "could not read the clock"; }

# <N> months before today, on the same day of the month or, where that month lacks it, its last day.
months_ago() {
  local y m d total last
  IFS=- read -r y m d <<<"$today"
  total=$((10#$y * 12 + 10#$m - 1 - $1)); y=$((total / 12)); m=$((total % 12 + 1))
  last="$("$DATE" -u -d "$(printf '%04d-%02d-01' "$y" "$m") +1 month -1 day" +%d)" || return 1
  [ $((10#$d)) -le $((10#$last)) ] || d="$last"
  printf '%04d-%02d-%02d\n' "$y" "$m" $((10#$d))
}
# period <words as typed> <N> <day|week|month>: the dates from N units ago to today.
period() {
  local from n="$2" unit="$3"
  local_today
  [ "$unit" != week ] || { n=$((n * 7)); unit=day; }
  if [ "$unit" = month ]; then from="$(months_ago "$n")" || die "could not compute '$1'"
  else from="$("$DATE" -u -d "$today -$n day" +%F)" || die "could not compute '$1'"
  fi
  dates+=("$from $today"); selectors+=("$1"); resolved+=("$1: $from..$today")
}

# A period typed as one quoted argument is the same words as typed apart; no ref or selector has a space.
words=()
set -f
for t in "${tokens[@]}"; do
  if [[ "$t" =~ [^[:space:]] ]]; then words+=($t); else words+=("$t"); fi
done
set +f

# Every token is read before any call, so a typo fails fast. dates: "<from> <to>"; nums: "<from> <to>".
dates=() nums=() refs=() selectors=() resolved=()
d='[0-9]{4}-[0-9]{2}-[0-9]{2}'
i=0
while [ "$i" -lt ${#words[@]} ]; do
  t="${words[i]}"; i=$((i + 1))
  case "$t" in
    week) period week 1 week; continue ;;
    fortnight) period fortnight 2 week; continue ;;
    month) period month 1 month; continue ;;
    last)
      a="${words[i]:-}" b="${words[i + 1]:-}"
      case "$a" in
        week) period "last week" 1 week; i=$((i + 1)) ;;
        fortnight) period "last fortnight" 2 week; i=$((i + 1)) ;;
        month) period "last month" 1 month; i=$((i + 1)) ;;
        *)
          [[ "$a" =~ ^[1-9][0-9]{0,3}$ && "$b" =~ ^(day|week|month)s?$ ]] || bad "'last${a:+ $a}${b:+ $b}' is not a period"
          period "last $a $b" "$a" "${b%s}"; i=$((i + 2)) ;;
      esac
      continue ;;
  esac
  if [ "$t" = today ]; then local_today; dates+=("$today $today")
  elif [ "$t" = yesterday ]; then local_today
    y="$("$DATE" -u -d "$today -1 day" +%F)" || die "could not compute yesterday"; dates+=("$y $y")
  elif [[ "$t" =~ ^($d)(\.\.($d))?$ ]]; then
    a="${BASH_REMATCH[1]}" b="${BASH_REMATCH[3]:-${BASH_REMATCH[1]}}"
    real_date "$a" && real_date "$b" || bad "'$t' is not a calendar date"
    [[ ! "$a" > "$b" ]] || bad "'$t' ends before it starts"
    dates+=("$a $b")
  elif [[ "$t" =~ ^\#([0-9]+)\.\.\#([0-9]+)$ || "$t" =~ ^([0-9]+)-([0-9]+)$ ]]; then
    a=$((10#${BASH_REMATCH[1]})) b=$((10#${BASH_REMATCH[2]}))
    [ "$a" -le "$b" ] || bad "'$t' ends before it starts"
    nums+=("$a $b")
  elif [[ "$t" =~ ^(([A-Za-z0-9_.-]+/)?[A-Za-z0-9_.-]+)?\#[0-9]+$ ]] \
    || [[ "$t" =~ ^https://github\.com/[^/]+/[^/]+/issues/[0-9]+/?$ ]]; then
    refs+=("$t"); continue
  else bad "'$t' is not a ticket selector or ref"
  fi
  selectors+=("$t")
done
[ ${#resolved[@]} -eq 0 ] || printf '%s\n' "${resolved[@]}" >&2

current=""
current_repo() { [ -n "$current" ] || current="$(repo_of "$dir")" || die "could not resolve the repo of '$dir' from its origin remote"; }

# The repos in scope, a listed repo without a clone included: its issues are read over REST.
repos=()
if [ ${#selectors[@]} -gt 0 ]; then
  out="$(bash "$here/scope.sh" -C "$dir" ${scope_args[@]+"${scope_args[@]}"} --missing | tr -d '\r')" || die "could not resolve the scope"
  while read -r a b c; do
    case "$a" in scope|'') ;; missing) repos+=("$b") ;; *) repos+=("$a") ;; esac
  done <<<"$out"
  [ ${#repos[@]} -gt 0 ] || die "the scope has no repos"
fi

# The plain refs, as <owner>/<repo>#<N>.
plain=""
for t in ${refs[@]+"${refs[@]}"}; do
  if [[ "$t" =~ ^https://github\.com/([^/]+/[^/]+)/issues/([0-9]+) ]]; then r="${BASH_REMATCH[1]}#${BASH_REMATCH[2]}"
  elif [[ "$t" == */*\#* ]]; then r="$t"
  elif [[ "$t" == \#* ]]; then current_repo; r="$current$t"
  else
    r=""
    for x in ${repos[@]+"${repos[@]}"}; do [ "${x##*/}" != "${t%#*}" ] || { r="$x#${t##*#}"; break; }; done
    [ -n "$r" ] || { current_repo; r="${current%/*}/$t"; }
  fi
  plain+="$r"$'\n'
done

matches=""
if [ ${#selectors[@]} -gt 0 ]; then
  il="$(ignore_labels "$dir")" || exit 1
  want="$(printf '%s\n' ${labels[@]+"${labels[@]}"} | jq -Rsc 'split("\n") | map(select(. != "") | gsub("\r"; "") | ascii_downcase)' | tr -d '\r')"
  [ ${#repos[@]} -le 1 ] || gh_pace
  i=0
  for r in "${repos[@]}"; do
    i=$((i + 1))
    issues="$(ghs api --paginate "repos/$r/issues?state=open&per_page=100" \
      --jq '.[] | select(.pull_request | not) | '"$(ignore_select "$il")"' | {number, title, labels: [.labels[].name | ascii_downcase], created_at}')" \
      || die "could not list the open issues of $r (gh api failed)"
    [ -n "$issues" ] || continue
    rows="$(jq -r --argjson want "$want" '
      select((.labels | any(IN("run", "pending-verification")) | not)
        and ((.title // "") | test("^(implement|refine|unblock) run [0-9]{4}-[0-9]{2}-[0-9]{2}"; "i") | not)
        and (($want - .labels) | length) == 0)
      | [.number, .created_at, ((.labels | map(select(test("^p[0-3]$"))) | sort | first // "p2") | ltrimstr("p"))] | @tsv' <<<"$issues" | tr -d '\r')" \
      || die "could not read the issues of $r (jq failed)"
    [ -n "$rows" ] || continue
    # Each creation time as a local date, one `date` for the whole list: daylight saving is date's own business.
    days="$(cut -f2 <<<"$rows" | "$DATE" -f - +%F | tr -d '\r')" || die "could not convert the creation dates of $r"
    while IFS=$'\t' read -r n created pri day; do
      hit=false
      for s in ${dates[@]+"${dates[@]}"}; do [[ "$day" < "${s% *}" || "$day" > "${s#* }" ]] || hit=true; done
      for s in ${nums[@]+"${nums[@]}"}; do [ "$n" -lt "${s% *}" ] || [ "$n" -gt "${s#* }" ] || hit=true; done
      $hit && matches+="$pri"$'\t'"$created"$'\t'"$i"$'\t'"$r#$n"$'\n'
    done < <(paste <(printf '%s\n' "$rows") <(printf '%s\n' "$days"))
  done
  if [ -n "$matches" ]; then
    matches="$(printf '%s' "$matches" | sort -t$'\t' -k1,1n -k2,2 -k3,3n | cut -f4)"
    [ -z "$top" ] || matches="$(head -n "$top" <<<"$matches")"
  else
    echo "optivem: no open ticket matches ${selectors[*]}${labels[*]:+ with label ${labels[*]}} in ${repos[*]}" >&2
  fi
fi

result="$(printf '%s%s\n' "$plain" "$matches" | awk 'NF && !seen[$0]++')"
[ -n "$result" ] || exit 4
printf '%s\n' "$result"
