#!/usr/bin/env bash
# The run ticket of a skill run (optivem/claude-skills#593, #597): one issue, labelled `run`, in the run-record repo,
# listing the run's tickets as a checklist. implement, refine and unblock share it.
# Usage: run-ticket.sh [-C <dir>] open <kind> [--repo <owner/repo>] [--session <id>] [--computer <name>]
#                      [--item "<owner/repo#N> <title>"]...
#        run-ticket.sh [-C <dir>] add <run> "<owner/repo#N> <title>"
#        run-ticket.sh [-C <dir>] comment <run> <ticket>        post `In run <run>` on the ticket
#        run-ticket.sh [-C <dir>] tick <run> <ticket> <outcome> tick the ticket's item, ending it with ` - <outcome>`
#        run-ticket.sh [-C <dir>] close <run> --summary <text>  comment the summary, then close the run ticket
#        run-ticket.sh [-C <dir>] close <run> --failed <what>   comment what failed or cut the run off, leave it open
#        run-ticket.sh [-C <dir>] runs [--json] [--repo <owner/repo>] [--stale-hours <N>]
#                                                               the open run tickets with their tickets (one query)
# <kind> is implement, refine or unblock; the title is `<Kind> run <date>` and the body lists the run kind, session,
# computer, start time and the checklist of tickets (`- [ ] <owner/repo#N> <title>`). <run> and <ticket> are owner/repo#N.
# open prints the run's ref (<owner/repo>#N). The repo is --repo, else the homeRepo setting when it exists, else
# strategyRepo, else the clone's own repo; strategyRepo `none` means no run tickets (exit 3). The `run` label is
# created in that repo when missing. The session defaults to $CLAUDE_SESSION_ID (the body says `not known` without
# one), the computer to the host name. A run that fails or is cut off is never closed as if finished: close --failed.
# runs lists the open `run` tickets of the run-record repo in one REST query, each with its checklist and a stale flag:
# no update for more than --stale-hours (default: the runStaleHours setting, 6): a run that died without closing.
# --json: one object per run {ref, title, kind, session, computer, started, updated_at, age_hours, stale, ticked,
# total, items: [{ref, title, done, outcome}]}; the text form (the board's "In a run" section, optivem/claude-skills#600):
#   run<TAB><run ref><TAB><ticked>/<total><TAB>stale|ok<TAB><kind><TAB><age>h<TAB><title>
#   item<TAB><run ref><TAB>done|open<TAB><ticket ref><TAB><title and outcome>
# (tests set RUN_TICKET_NOW to an epoch second to fix the clock). REST only (gh api). The links are a checklist and comments, not sub-issues.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 run tickets are off (strategyRepo: none), 5 as lib.sh (session block).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

dir=.
if [ "${1:-}" = -C ]; then [ $# -ge 2 ] || usage; dir="$2"; shift 2; fi
[ $# -ge 1 ] || usage
cmd="$1"; shift
case "$cmd" in -h|--help) usage ;; esac

ref_re='^[^/#[:space:]]+/[^/#[:space:]]+#[0-9]+$'
check_ref() { [[ "$1" =~ $ref_re ]] || { echo "optivem: '$1' is not an issue ref (owner/repo#N)" >&2; exit 2; }; }

# The repo that holds run tickets: homeRepo (once that setting exists), else strategyRepo, else the clone's repo.
run_repo() {
  local key v=""
  for key in homeRepo strategyRepo; do
    # homeRepo is not a setting yet (optivem/claude-skills#434): read it only when the schema has it.
    if [ "$key" = homeRepo ] && ! grep -q '"homeRepo"' "$here/../config/schema.json"; then continue; fi
    v="$(bash "$here/config.sh" --get "$key" "$dir" | tr -d '\r')" || die "could not read the $key setting (config.sh failed)"
    [ "$v" != null ] || v=""
    [ -z "$v" ] || break
  done
  if [ "$v" = none ]; then echo "optivem: run tickets are off (the strategyRepo setting is \"none\")" >&2; exit 3; fi
  if [ -n "$v" ]; then echo "$v"; else repo_of "$dir" || die "could not resolve the repo of '$dir' from its origin remote"; fi
}

ensure_label() {
  local have
  have="$(ghs api --paginate "repos/$1/labels?per_page=100" --jq '.[].name')" || die "could not list the labels of $1"
  grep -qixF run <<<"$have" && return 0
  ghs api -X POST "repos/$1/labels" -f name=run -f color=bfd4f2 \
    -f description="A skill run's ticket: lists the tickets it works; left out of triage, refine and the counts" \
    >/dev/null || die "could not create the run label in $1 (no write access?)"
}

case "$cmd" in
  open)
    [ $# -ge 1 ] || usage
    kind="$1"; shift
    case "$kind" in implement|refine|unblock) ;; *) echo "optivem: '$kind' is not a run kind (implement, refine or unblock)" >&2; exit 2 ;; esac
    repo="" session="${CLAUDE_SESSION_ID:-}" computer="" items=()
    while [ $# -gt 0 ]; do
      case "$1" in
        --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
        --session) [ $# -ge 2 ] || usage; session="$2"; shift 2 ;;
        --computer) [ $# -ge 2 ] || usage; computer="$2"; shift 2 ;;
        --item) [ $# -ge 2 ] || usage; check_ref "${2%% *}"; items+=("$2"); shift 2 ;;
        *) usage ;;
      esac
    done
    [ -n "$repo" ] || repo="$(run_repo)"
    [ -n "$computer" ] || computer="${COMPUTERNAME:-$(hostname)}"
    [ -n "$session" ] || session="not known"
    ensure_label "$repo"
    body="Run kind: $kind"$'\n'"Session: $session"$'\n'"Computer: $computer"$'\n'"Started: $(date -u +%Y-%m-%dT%H:%M:%SZ)"$'\n'$'\n'"## Tickets"$'\n'
    for i in ${items[@]+"${items[@]}"}; do body+="- [ ] $i"$'\n'; done
    title="$(tr '[:lower:]' '[:upper:]' <<<"${kind:0:1}")${kind:1} run $(date -u +%Y-%m-%d)"
    n="$(ghs api "repos/$repo/issues" -f "title=$title" -f "labels[]=run" -f "body=$body" --jq .number)" \
      || die "could not open the run ticket in $repo"
    echo "$repo#$n"
    ;;
  add)
    [ $# -eq 2 ] || usage
    check_ref "$1"; check_ref "${2%% *}"
    repo="${1%%#*}" num="${1#*#}"
    body="$(ghs api "repos/$repo/issues/$num" --jq '.body // ""')" || die "could not read the run ticket $1"
    [ -z "$body" ] || body+=$'\n'
    body+="- [ ] $2"
    ghs api -X PATCH "repos/$repo/issues/$num" -f "body=$body" >/dev/null || die "could not update the run ticket $1"
    echo "added ${2%% *} to $1"
    ;;
  comment)
    [ $# -eq 2 ] || usage
    check_ref "$1"; check_ref "$2"
    ghs api "repos/${2%%#*}/issues/${2#*#}/comments" -f "body=In run $1" >/dev/null || die "could not comment on $2"
    echo "commented on $2"
    ;;
  tick)
    [ $# -eq 3 ] || usage
    check_ref "$1"; check_ref "$2"
    [ -n "$3" ] || usage
    repo="${1%%#*}" num="${1#*#}"
    body="$(ghs api "repos/$repo/issues/$num" --jq '.body // ""')" || die "could not read the run ticket $1"
    new="$(TICK_OUTCOME="$3" TICK_REF="$2" awk '
      BEGIN { ref = ENVIRON["TICK_REF"]; out = ENVIRON["TICK_OUTCOME"]; state = "none" }
      {
        line = $0
        if (state == "none" && line ~ /^[[:space:]]*- \[ \] /) {
          rest = line; sub(/^[[:space:]]*- \[ \] /, "", rest)
          if (substr(rest, 1, length(ref)) == ref && (length(rest) == length(ref) || substr(rest, length(ref) + 1, 1) == " ")) {
            sub(/- \[ \] /, "- [x] ", line); line = line " - " out; state = "ticked"
          }
        } else if (state == "none" && line ~ /^[[:space:]]*- \[[xX]\] /) {
          rest = line; sub(/^[[:space:]]*- \[[xX]\] /, "", rest)
          if (substr(rest, 1, length(ref)) == ref && (length(rest) == length(ref) || substr(rest, length(ref) + 1, 1) == " ")) state = "done"
        }
        print line
      }
      END { if (state != "ticked") print "optivem-state:" state > "/dev/stderr" }' <<<"$(tr -d '\r' <<<"$body")" 2>"$errf")" || die "could not edit the run ticket body"
    case "$(cat "$errf")" in
      *optivem-state:done*) die "$2 is already ticked in $1" ;;
      *optivem-state:none*) die "$2 is not on the checklist of $1 (run-ticket.sh add first)" ;;
    esac
    ghs api -X PATCH "repos/$repo/issues/$num" -f "body=$new" >/dev/null || die "could not update the run ticket $1"
    echo "ticked $2 in $1"
    ;;
  close)
    [ $# -eq 3 ] || usage
    check_ref "$1"
    [ -n "$3" ] || usage
    repo="${1%%#*}" num="${1#*#}"
    case "$2" in
      --summary)
        ghs api "repos/$repo/issues/$num/comments" -f "body=Run finished: $3" >/dev/null || die "could not comment on the run ticket $1"
        ghs api -X PATCH "repos/$repo/issues/$num" -f state=closed -f state_reason=completed >/dev/null \
          || die "could not close the run ticket $1"
        echo "closed $1"
        ;;
      --failed)
        ghs api "repos/$repo/issues/$num/comments" -f "body=Run failed or cut off, left open: $3" >/dev/null \
          || die "could not comment on the run ticket $1"
        echo "left $1 open"
        ;;
      *) usage ;;
    esac
    ;;
  runs)
    json=0 repo="" hours=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --json) json=1; shift ;;
        --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
        --stale-hours) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; hours="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [ -n "$repo" ] || repo="$(run_repo)"
    if [ -z "$hours" ]; then
      hours="$(bash "$here/config.sh" --get runStaleHours "$dir" | tr -d '\r')" || die "could not read the runStaleHours setting (config.sh failed)"
      [[ "$hours" =~ ^[0-9]+$ ]] || die "the runStaleHours setting '$hours' is not a whole number of hours"
    fi
    raw="$(ghs api --paginate "repos/$repo/issues?state=open&labels=run&per_page=100" \
      --jq '.[] | select(.pull_request | not) | {number, title, updated_at, body: (.body // "")}')" \
      || die "could not list the open run tickets of $repo"
    [ -n "$raw" ] || exit 0
    out="$(jq -c -s --arg r "$repo" --argjson h "$hours" --argjson now "${RUN_TICKET_NOW:-0}" '
      def epoch: capture("^(?<y>[0-9]+)-(?<m>[0-9]+)-(?<d>[0-9]+)T(?<H>[0-9]+):(?<M>[0-9]+):(?<S>[0-9]+)") | map_values(tonumber)
        | (if .m <= 2 then .y - 1 else .y end) as $y | (if .m <= 2 then .m + 9 else .m - 3 end) as $mp
        | (($y / 400) | floor) as $era | ($y - $era * 400) as $yoe
        | ((((153 * $mp + 2) / 5) | floor) + .d - 1) as $doy
        | ($yoe * 365 + (($yoe / 4) | floor) - (($yoe / 100) | floor) + $doy) as $doe
        | ($era * 146097 + $doe - 719468) * 86400 + .H * 3600 + .M * 60 + .S;  # no strptime on every jq (Windows)
      def field($b; $k): ([$b | split("\n")[] | capture("^" + $k + ": (?<v>.*)$") | .v] | .[0]);
      ($now | if . == 0 then (now | floor) else . end) as $t
      | .[] | (.body | gsub("\r"; "")) as $b
      | [$b | split("\n")[] | capture("^[[:space:]]*- \\[(?<m>[ xX])\\] (?<ref>[^/[:space:]]+/[^#[:space:]]+#[0-9]+)(?: (?<rest>.*))?$")
          | {ref, done: (.m != " "), rest: (.rest // "")}] as $i
      | (($t - (.updated_at | epoch)) / 3600 | floor) as $age
      | {ref: "\($r)#\(.number)", title, kind: field($b; "Run kind"), session: field($b; "Session"), computer: field($b; "Computer"),
         started: field($b; "Started"), updated_at, age_hours: $age, stale: ($age > $h),
         ticked: ($i | map(select(.done)) | length), total: ($i | length),
         items: ($i | map({ref, done, title: (.rest | sub(" - [^-]*$"; "")),
                           outcome: (if .done and (.rest | test(" - ")) then (.rest | sub("^.* - "; "")) else null end)}))}' <<<"$raw" | tr -d '\r')" \
      || die "could not read the run tickets of $repo (jq failed)"
    if [ "$json" -eq 1 ]; then printf '%s\n' "$out"; else
      jq -r '"run\t\(.ref)\t\(.ticked)/\(.total)\t\(if .stale then "stale" else "ok" end)\t\(.kind // "?")\t\(.age_hours)h\t\(.title)",
        (.ref as $r | .items[] | "item\t\($r)\t\(if .done then "done" else "open" end)\t\(.ref)\t\(.title)\(if .outcome then " - " + .outcome else "" end)")' <<<"$out" | tr -d '\r'
    fi
    ;;
  *) usage ;;
esac
