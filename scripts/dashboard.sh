#!/usr/bin/env bash
# The Optivem Flow page (optivem/claude-skills#676, mockup v8 approved on #670): one static HTML page of what needs doing
# across the repos in scope, as one table of checks with the one command that fixes each, then the ticket counts.
# No Claude session, no tokens, no JavaScript, no external requests; current state only, no history.
# Usage: dashboard.sh [-C <dir>] [--workspace] [--repo <x>]... [-o <file>] [--json] [--generated <text>] [--now <iso>]
#        dashboard.sh --from <data.json> [-o <file>]   re-render a page from saved data: no GitHub call, no clone
#   scope        --repo (repeatable, as workspace.sh --repo), --workspace, else (--scope, the default here: the page is multi-repo) the scope.json repos, else the current repo
#   -o <file>    the page (default: dashboard.html); calls.log is written next to it: one line per GitHub call
#   --json       also write the collected data next to the page (<file>.json), the renderer's input: --from's input
#   --from <f>   (optivem/claude-skills#732) render from a --json data file instead of collecting: no scope, no GitHub call,
#                no clone (calls.log is written empty), no notification; the same page as the build that saved it but
#                for the footer, which keeps the saved built-at time and adds "re-rendered from saved data"; ages are
#                counted from the saved data's time (--now overrides it)
#   --generated  the built-at text (default: now); --now <iso>: the time ages are counted from (tests)
#   --previous <file|url>  the previous build's checks.json (default: <dashboard.siteUrl>/checks.json)
# Notifications (optivem/claude-skills#679): the build writes checks.json next to the page (each check's color and status
#   line, the only state kept). With OPTIVEM_NTFY_URL set (an ntfy.sh topic URL, a secret: never on a command line) and the
#   previous states read, each check that is red now and was not red in the previous build sends one notification (title:
#   the check, body: its status line); a row that stays red or turns yellow sends nothing. No previous build (first build,
#   a 404) or an unreadable one: nothing is sent. A notification that fails to send makes the build exit 3, so the
#   hosted host keeps the last good page and the previous states, and the next build tries again.
# Settings, read from -C's clone (the tracking repo's settings on the hosted build):
#   (dashboard.readList is retired, optivem/claude-skills#791: every active pipeline is read, see pipeline-runs.sh)
#   dashboard.readyLow  To refine turns yellow below this many Ready tickets (default 10)
#   dashboard.staleHours  the page shows an outdated warning when its build is older than this in the viewer's clock (default 2)
#   runStaleHours, triage.staleInProgressHours, parkedLabel, sonar.enabled (per repo), homeRepo (the run tickets)
#   stuckFlagHours      a stuck ticket stuck longer than this turns the Blocked row yellow (default 4)
# The calls, about 80 for 7 repos plus one per active pipeline (plus one batched GraphQL blocker query per repo with a blocked ticket, optivem/claude-skills#743, and one comments read per stuck ticket, optivem/claude-skills#717), and they don't grow with the ticket count the way the old page's did
# (optivem/claude-skills#670 measured 1,323): per repo the open issues (1 per 100), the workflow list (1), the last
# completed run of each active pipeline and of each watcher (1 each, pipeline-runs.sh: on the default branch, a tag-push
# workflow and a watcher on any ref), the labels (1), the closed tickets still labelled stuck (1); the open
# run tickets (1). The watcher trigger list is read from the local clone (pipeline-bug-workflow.sh --check, no call). It
# never reads older runs, logs or issue events. The rate limit is read before and after (free) and shown in the footer.
# Exit codes: 0 the page was written with every read whole, 1 the page could not be written or the scope not resolved,
#   2 bad arguments, 3 the page was written but some reads failed (on the page and one line each on stderr): a build
#   that publishes the page fails on 3.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '5,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

dir=. out=dashboard.html ws=false json=false repos=() generated="" now="" previous="" from=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    -o) [ -n "${2:-}" ] || usage; out="$2"; shift 2 ;;
    --workspace) ws=true; shift ;;
    --scope) shift ;;
    --repo) [ -n "${2:-}" ] || usage; repos+=(--repo "$2"); shift 2 ;;
    --json) json=true; shift ;;
    --generated) [ -n "${2:-}" ] || usage; generated="$2"; shift 2 ;;
    --now) [ -n "${2:-}" ] || usage; now="$2"; shift 2 ;;
    --previous) [ -n "${2:-}" ] || usage; previous="$2"; shift 2 ;;
    --from) [ -n "${2:-}" ] || usage; from="$2"; shift 2 ;;
    *) usage ;;
  esac
done
now_given="$now"
[ -n "$now" ] || now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cfg() { bash "$here/config.sh" --get "$1" "${2:-$dir}" 2>/dev/null | tr -d '\r'; }
if [ -z "$generated" ]; then  # the built-at time, in dashboard.timezone (an IANA name such as Europe/Berlin; default UTC)
  tz="$(cfg dashboard.timezone)"; tz="${tz:-UTC}"
  if [ -d /usr/share/zoneinfo ] && [ ! -f "/usr/share/zoneinfo/$tz" ]; then
    echo "optivem: dashboard: dashboard.timezone \"$tz\" is not a known time zone: use an IANA name such as Europe/Berlin or UTC" >&2; exit 1
  fi
  generated="$(TZ="$tz" date '+%Y-%m-%d %H:%M %Z')"
fi
num() { if [[ "$1" =~ ^[0-9]+$ ]]; then echo "$1"; else echo "$2"; fi; }

work="$(mktemp -d)"; if command -v cygpath >/dev/null 2>&1; then work="$(cygpath -m "$work")"; fi  # Git Bash: a C:/ path the native jq can open
trap 'rm -rf "$work"' EXIT
calls="$work/calls.log"; : >"$calls"
hdr=(-H "X-GitHub-Api-Version: 2026-03-10")
# One GitHub call, logged to calls.log (time, ok|fail, path); the body on stdout. Never --paginate: pages are counted.
api() {
  local body rc=0 ef; ef="$(mktemp "$work/err.XXXXXX")"
  body="$(gh api "${hdr[@]}" "$1" 2>"$ef")" || rc=$?
  printf '%s\t%s\t%s\n' "$(date -u +%H:%M:%S)" "$([ "$rc" -eq 0 ] && echo ok || echo fail)" "$1" >>"$calls"
  [ "$rc" -eq 0 ] || { tr -d '\r' <"$ef" | head -n1 >&2; return 1; }
  printf '%s' "$body"
}
# One GraphQL query, logged like api() (path `graphql <what>`).
gql() {
  local body rc=0 ef; ef="$(mktemp "$work/err.XXXXXX")"
  body="$(gh api graphql -f query="$2" 2>"$ef")" || rc=$?
  printf '%s\t%s\t%s\n' "$(date -u +%H:%M:%S)" "$([ "$rc" -eq 0 ] && echo ok || echo fail)" "graphql $1" >>"$calls"
  [ "$rc" -eq 0 ] || { tr -d '\r' <"$ef" | head -n1 >&2; return 1; }
  printf '%s' "$body"
}
rate() { gh api rate_limit --jq '.resources.core | "\(.remaining) \(.limit) \(.reset)"' 2>/dev/null | tr -d '\r'; }

# --from (optivem/claude-skills#732): the saved data is the renderer's input; scope resolution and collection are skipped.
if [ -n "$from" ]; then
  data="$(jq -c '. + {rerendered: true}' "$from" 2>/dev/null | tr -d '\r')" && [ -n "$data" ] \
    && jq -e '(.repos | type) == "array"' >/dev/null 2>&1 <<<"$data" \
    || { echo "optivem: dashboard: $from is not a saved dashboard data file (dashboard.sh --json writes one)" >&2; exit 1; }
  [ -n "$now_given" ] || now="$(jq -r '.now // empty' <<<"$data" | tr -d '\r')"
  [ -n "$now" ] || now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
fi
if [ -z "$from" ]; then  # collection: up to the assembled data
# The repos: "<owner/repo> <path>" per line, as status.sh reads them; scope.json repos with no clone are errors.
sc="$(bash "$here/scope.sh" -C "$dir" $($ws && echo --workspace || { [ ${#repos[@]} -gt 0 ] || echo --scope; }) "${repos[@]}" 2>"$work/scope.err")" \
  || { echo "optivem: dashboard: could not resolve the scope: $(tr -d '\r' <"$work/scope.err")" >&2; exit 1; }
sc="$(tr -d '\r' <<<"$sc")"
read -r _ kind count _ <<<"$(head -n1 <<<"$sc")"
missing=""
case "$kind" in
  scope.json) list="$(bash "$here/workspace.sh" --scope "$dir" 2>/dev/null)"; scope_text="$count repos from scope.json"
    missing="$(bash "$here/workspace.sh" --scope --missing "$dir" 2>/dev/null | tr -d '\r')" ;;
  workspace) list="$(bash "$here/workspace.sh" --code-workspace "$dir" 2>/dev/null)"; scope_text="$count repos of the workspace" ;;
  repo) list="$(tail -n +2 <<<"$sc")"; scope_text="$count repos by --repo" ;;
  *) list="$(tail -n +2 <<<"$sc")"; scope_text="the current repo" ;;
esac
list="$(tr -d '\r' <<<"$list" | awk 'NF >= 2')"
[ -n "$list" ] || [ -n "$missing" ] || { echo "optivem: dashboard: no repo in scope" >&2; exit 1; }

ready_low="$(num "$(cfg dashboard.readyLow)" 10)"
stale_hours="$(num "$(cfg dashboard.staleHours)" 2)"
rounds_days="$(num "$(cfg dashboard.roundsDays)" 7)"
rounds_max=25   # most closed tickets per repo whose events and comments are read (2 calls each)
since="$(jq -rn --arg n "$now" --argjson d "$rounds_days" '(($n | fromdateiso8601) - $d * 86400) | todate')"
run_stale="$(num "$(cfg runStaleHours)" 2)"
ip_stale="$(num "$(cfg triage.staleInProgressHours)" 12)"
stuck_hours="$(num "$(cfg stuckFlagHours)" 4)"
parked="$(cfg parkedLabel)"; [ -n "$parked" ] || parked=deferred
track="$(cfg homeRepo)"

# One repo -> one JSON object on stdout; a failed read is an `errors` entry, never a silently smaller page.
one() {
  local repo="$1" path="$2" name="${1#*/}" errs=() page=1 body runs='[]' p
  local tag="$work/${repo//\//_}"
  : >"$tag.pages"
  while :; do
    body="$(api "repos/$repo/issues?state=open&per_page=100&page=$page")" || { errs+=("could not list the open issues"); break; }
    printf '%s\n' "$body" >>"$tag.pages"
    [ "$(jq length <<<"$body")" -ge 100 ] || break
    page=$((page + 1))
  done
  il="$(bash "$here/config.sh" --get ignoreLabels "$path" | tr -d '\r')" || { errs+=("could not read the ignoreLabels setting"); il=""; }
  [ -n "$il" ] || il='[]'
  jq -c -s --arg parked "$parked" --argjson il "$il" 'add // [] | [.[] | select(.pull_request | not)
    | select(([.labels[].name | ascii_downcase] | any(IN($il[] | ascii_downcase))) | not)
    | ([.labels[].name | ascii_downcase]) as $l
    | { n: .number, title, status: (.status.name // null), updated: .updated_at, labels: $l,
        run: ($l | index("run") != null),
        deferred: any($l[]; . == ($parked | ascii_downcase) or . == "deferred" or . == "parked"),
        decision: ((.title | test("^Decide:"; "i")) or any($l[]; IN("decision", "discussion"))),
        human: ($l | index("human") != null), stuck: ($l | index("stuck") != null),
        blocked: ((.issue_dependencies_summary.blocked_by // 0) > 0),
        notBefore: ((.body // "") | [match("(?m)^Not before:[ \t]*(?:[^ \t/]+/[^ \t]+[ \t]+)?v?([^ \t\r\n]+)"; "g").captures[0].string] | first // null),
        pipelineRed: (.title | startswith("Pipeline red: ")) }]' "$tag.pages" >"$tag.issues" || errs+=("could not parse the open issues")

  # The open blockers of each blocked ticket (optivem/claude-skills#743), derived on every build, never stored: one batched
  # GraphQL query per repo (an alias per ticket); GraphQL refused: one REST call per blocked ticket. The renderer applies the
  # chain rule (optivem/claude-skills#733) with the blockers' statuses from the tickets read.
  local bq gq bl='{}' bn
  bq="$(jq -r '[.[] | select(.blocked) | "i\(.n): issue(number: \(.n)) { blockedBy(first: 50) { nodes { number state repository { nameWithOwner } labels(first: 30) { nodes { name } } } } }"] | join(" ")' "$tag.issues" 2>/dev/null)"
  if [ -n "$bq" ]; then
    if gq="$(gql "$repo blockers" "query { repository(owner: \"${repo%%/*}\", name: \"${repo#*/}\") { $bq } }" 2>/dev/null)"; then
      bl="$(jq -c '.data.repository | with_entries(.key |= ltrimstr("i") | .value |= [.blockedBy.nodes[]? | select(.state == "OPEN")
        | {ref: "\(.repository.nameWithOwner)#\(.number)", labels: [.labels.nodes[]?.name | ascii_downcase]}])' <<<"$gq")" \
        || { bl='{}'; errs+=("could not parse the blockers"); }
    else
      for bn in $(jq -r '.[] | select(.blocked) | .n' "$tag.issues" | tr -d '\r'); do
        if body="$(api "repos/$repo/issues/$bn/dependencies/blocked_by?per_page=100")"; then
          printf '%s' "$body" >"$tag.bb"  # a page of blockers as a file, never an argument (optivem/claude-skills#830)
          bl="$(jq -c --arg n "$bn" --slurpfile b "$tag.bb" '. + {($n): [$b[0][] | select(.state == "open")
            | {ref: "\(.repository_url | sub(".*/repos/"; ""))#\(.number)", labels: [.labels[]?.name | ascii_downcase]}]}' <<<"$bl")"
        else errs+=("could not read the blockers of #$bn"); fi
      done
    fi
    jq -c --argjson bl "$bl" 'map(if .blocked then . + {blockers: ($bl[(.n | tostring)] // null)} else . end)' "$tag.issues" >"$tag.issues.b" \
      && mv "$tag.issues.b" "$tag.issues" || errs+=("could not join the blockers")
  fi

  # Stuck since (optivem/claude-skills#717): per stuck ticket the time of its last `Stuck:` or `Not refined:` comment, one
  # call each; none found: null (the renderer counts from its last update).
  local sk sj='{}'
  for sk in $(jq -r '.[] | select(.stuck and (.run | not)) | .n' "$tag.issues" 2>/dev/null | tr -d '\r'); do
    if body="$(api "repos/$repo/issues/$sk/comments?per_page=100")"; then
      printf '%s' "$body" >"$tag.sc"  # a page of comments as a file, never an argument (optivem/claude-skills#830)
      sj="$(jq -c --arg n "$sk" --slurpfile c "$tag.sc" '. + {($n): ([$c[0][] | select((.body // "") | test("^\\s*(Stuck|Not refined):")) | .created_at] | last)}' <<<"$sj")" \
        || errs+=("could not parse the comments of #$sk")
    else errs+=("could not read the comments of #$sk"); fi
  done
  if [ "$sj" != '{}' ]; then
    jq -c --argjson s "$sj" 'map(if .stuck then . + {stuckSince: ($s[(.n | tostring)] // null)} else . end)' "$tag.issues" >"$tag.issues.s" \
      && mv "$tag.issues.s" "$tag.issues" || errs+=("could not join the stuck times")
  fi

  # A closed ticket still labelled stuck (optivem/claude-skills#904): closed past close.sh, in nobody's queue. All time.
  local cs='[]'
  if body="$(api "repos/$repo/issues?state=closed&labels=stuck&per_page=100")"; then
    cs="$(jq -c --argjson il "$il" '[.[] | select(.pull_request | not)
      | select(([.labels[].name | ascii_downcase] | any(IN($il[] | ascii_downcase))) | not)
      | {n: .number, title, closed: .closed_at}]' <<<"$body")" || { cs='[]'; errs+=("could not parse the closed stuck tickets"); }
  else errs+=("could not list the closed stuck tickets"); fi

  # Rounds per ticket (optivem/claude-skills#742): the tickets closed in the window, newest first, at most $rounds_max; per ticket
  # its events (the moves back to Backlog, the `stuck` label) and its comments (the `In run <ref>` ones, joined to the run tickets).
  local closed='[]' rounds='[]' cn ct cc ev cm
  if body="$(api "repos/$repo/issues?state=closed&since=$since&per_page=100")"; then
    closed="$(jq -c --arg since "$since" --argjson max "$rounds_max" '[.[] | select(.pull_request | not)
      | select(.closed_at != null and .closed_at >= $since) | select([.labels[].name | ascii_downcase] | index("run") | not)
      | {n: .number, title, closed: .closed_at}] | sort_by(.closed) | reverse | .[:$max]' <<<"$body")" || { closed='[]'; errs+=("could not parse the closed tickets"); }
  else errs+=("could not list the closed tickets"); fi
  while IFS=$'\t' read -r cn cc ct; do
    [ -n "$cn" ] || continue
    # The events and comments go to jq as files: a ticket with long comments is over the OS limit for one argument
    # ("Argument list too long"), which emptied the rounds and failed the whole repo read (optivem/home#139).
    if ! api "repos/$repo/issues/$cn/events?per_page=100" >"$tag.ev"; then errs+=("could not read the events of #$cn"); continue; fi
    if ! api "repos/$repo/issues/$cn/comments?per_page=100" >"$tag.cm"; then errs+=("could not read the comments of #$cn"); continue; fi
    local nr
    if nr="$(jq -c --arg ref "${name}#$cn" --arg url "https://github.com/$repo/issues/$cn" --arg title "$ct" --arg closed "$cc" --slurpfile evs "$tag.ev" --slurpfile cms "$tag.cm" '
      def nm: (if type == "object" then (.name // "") else (. // "") end) | ascii_downcase;
      ($evs[0]) as $ev | ($cms[0]) as $cm
      | . + [{ref: $ref, url: $url, title: $title, closed: $closed,
        returns: ([$ev[] | select((.event // "") | test("status")) | select(((.to // .to_status // .status) | nm) == "backlog"
                  and (((.from // .from_status // .previous_status) | nm) | IN("todo", "ready", "in progress")))] | length),
        stuck: ([$ev[] | select(.event == "labeled" and ((.label.name // "") | ascii_downcase) == "stuck")] | length),
        runs: ([$cm[] | (.body // "") | capture("^\\s*In run (?<r>[^\\s/#]+/[^\\s/#]+#[0-9]+)")? | .r] | unique)}]' <<<"$rounds")" && [ -n "$nr" ]; then
      rounds="$nr"
    else errs+=("could not count the rounds of #$cn"); fi  # the rounds so far are kept, never emptied
  done < <(jq -r '.[] | [.n, .closed, .title] | @tsv' <<<"$closed" | tr -d '\r')

  # The pipelines' and watchers' last runs: the one shared reader (pipeline-runs.sh, optivem/claude-skills#791), also behind
  # the red trunk gate (pipeline-bugs.sh --red), so the page and a skill's status never disagree.
  local pr facts
  pr="$(bash "$here/pipeline-runs.sh" "$repo" "$path" --calls "$calls" 2>/dev/null)"
  if runs="$(jq -c '.runs' <<<"$pr" 2>/dev/null)" && [ -n "$runs" ] && [ "$runs" != null ]; then
    while IFS= read -r e; do [ -n "$e" ] && errs+=("$e"); done < <(jq -r '.errors[]' <<<"$pr" | tr -d '\r')
  else runs='[]' pr='{"runs":[],"errors":[]}'; errs+=("could not read the pipeline runs"); fi

  # What needs setup (watchers, Sonar caller, labels): the one shared check (setup-gate.sh, optivem/claude-skills#881), also
  # behind implement's setup gate. The run errors listed above are not repeated.
  printf '%s' "$pr" >"$tag.pr"
  facts="$(bash "$here/setup-gate.sh" --collect "$repo" "$path" --runs "$tag.pr" --calls "$calls" 2>/dev/null)"
  if jq -e '.setup | type == "object"' >/dev/null 2>&1 <<<"$facts"; then
    while IFS= read -r e; do [ -n "$e" ] && errs+=("$e"); done < <(jq -r --slurpfile p "$tag.pr" '(.errors - ($p[0].errors // []))[]' <<<"$facts" | tr -d '\r')
  else facts='{"setup":{"watcher":"na","unwatched":[],"sonar":"na","missingLabels":null}}'; errs+=("could not check its setup"); fi
  # The runs and rounds grow with the repo: files, never arguments (Windows' ~32k command-line limit, optivem/claude-skills#830).
  printf '%s' "$runs" >"$tag.runs"; printf '%s' "$rounds" >"$tag.rounds"; printf '%s' "$cs" >"$tag.cs"
  jq -n -c --arg repo "$repo" --slurpfile issues "$tag.issues" --slurpfile runsf "$tag.runs" --argjson facts "$(jq -c .setup <<<"$facts")" \
    --slurpfile roundsf "$tag.rounds" --slurpfile csf "$tag.cs" --argjson errs "$(printf '%s\n' "${errs[@]+"${errs[@]}"}" | jq -R -s 'split("\n") | map(select(length > 0))')" '
    ($runsf[0]) as $runs | ($roundsf[0]) as $rounds
    | ($runs | map(select(.role == "pipeline"))) as $pl
    | { repo: $repo, errors: $errs, issues: ($issues[0] // []), rounds: $rounds, closedStuck: $csf[0], pipelines: $pl, watchers: ($runs | map(select(.role == "watcher"))), setup: $facts }'
}

r0="$(rate)"; t0="$(date +%s)"
n=0
while read -r repo path; do
  [ -n "${repo:-}" ] || continue
  one "$repo" "$path" >"$work/repo.$n" 2>"$work/repo.$n.err" </dev/null &
  n=$((n + 1))
done <<<"$list"
runs_json='[]' runs_err="" runs_closed='[]'
if [ -n "$track" ] && [ "$track" != none ]; then
  if body="$(api "repos/$track/issues?state=open&labels=run&per_page=100")"; then
    runs_json="$(jq -c '[.[] | {ref: "\(.repository_url | sub(".*/repos/"; ""))#\(.number)", title, updated: .updated_at,
      total: ((.body // "") | [scan("(?m)^\\s*- \\[[ xX]\\]")] | length), done: ((.body // "") | [scan("(?m)^\\s*- \\[[xX]\\]")] | length)}]' <<<"$body")"
  else runs_err="could not list the open run tickets of $track"; fi
  # The closed run tickets of the window: the titles tell which `In run` comments were refine passes.
  if body="$(api "repos/$track/issues?state=closed&labels=run&since=$since&per_page=100")"; then
    runs_closed="$(jq -c '[.[] | {ref: "\(.repository_url | sub(".*/repos/"; ""))#\(.number)", title}]' <<<"$body")"
  else [ -n "$runs_err" ] || runs_err="could not list the closed run tickets of $track"; fi
fi
# The refresh estimate: the median duration (GitHub build plus the Cloudflare upload step) of the last 10 successful
# runs of the tracking repo's dashboard workflow, 1 call. Fewer than 3 runs or a failed read: no estimate, and the page
# says why next to an indeterminate bar.
refresh_secs=null refresh_err=""
if [ -n "$track" ] && [ "$track" != none ]; then
  if body="$(api "repos/$track/actions/workflows/dashboard.yml/runs?status=success&per_page=10")"; then
    refresh_secs="$(jq '[.workflow_runs[] | select(.run_started_at and .updated_at)
      | ((.updated_at | fromdateiso8601) - (.run_started_at | fromdateiso8601))] | sort
      | if length < 3 then null else .[length / 2 | floor] end' <<<"$body")" || refresh_secs=null
    [ "$refresh_secs" != null ] || refresh_err="fewer than 3 past dashboard runs"
  else refresh_err="could not read the past dashboard runs of $track"; fi
fi
wait
r1="$(rate)"; t1="$(date +%s)"
echo "rate limit before: ${r0:-unknown}; after: ${r1:-unknown}" >>"$calls.note"

all='[]'
for ((i = 0; i < n; i++)); do
  if jq -e . "$work/repo.$i" >/dev/null 2>&1; then all="$(jq -c --slurpfile r "$work/repo.$i" '. + $r' <<<"$all")"
  else all="$(jq -c --arg e "the repo read failed: $(tail -n1 "$work/repo.$i.err" | tr -d '\r')" --arg r "$(sed -n "$((i + 1))p" <<<"$list" | cut -d' ' -f1)" \
         '. + [{repo: $r, errors: [$e], issues: [], pipelines: [], watchers: [], setup: {watcher: "na", unwatched: [], sonar: "na", missingLabels: []}}]' <<<"$all")"; fi
done
while IFS= read -r m; do
  [ -n "$m" ] || continue
  all="$(jq -c --arg r "$m" '. + [{repo: $r, errors: ["listed in scope.json but not cloned in the workspace"], issues: [], pipelines: [], watchers: [], setup: {watcher: "na", unwatched: [], sonar: "na", missingLabels: []}}]' <<<"$all")"
done <<<"$missing"
[ -z "$missing" ] || scope_text="$((count + $(grep -c . <<<"$missing"))) repos from scope.json"

printf '%s' "$all" >"$work/all.json"
printf '%s' "$runs_json" >"$work/runs.json"; printf '%s' "$runs_closed" >"$work/runs-closed.json"  # files, never arguments (#830)
data="$(jq -n -c --slurpfile repos "$work/all.json" --slurpfile runsf "$work/runs.json" --slurpfile runsClosedf "$work/runs-closed.json" --argjson roundsDays "$rounds_days" --arg runsErr "$runs_err" --arg scope "$scope_text" \
  --arg gen "$generated" --arg now "$now" --arg track "$track" --argjson readyLow "$ready_low" --argjson staleHours "$stale_hours" --argjson refreshSecs "$refresh_secs" --arg refreshErr "$refresh_err" --argjson runStale "$run_stale" \
  --argjson ipStale "$ip_stale" --argjson stuckHours "$stuck_hours" --arg r1 "$r1" --argjson secs "$((t1 - t0))" --argjson calls "$(grep -c . "$calls")" \
  --rawfile callList "$calls" '
  ($runsf[0]) as $runs | ($runsClosedf[0]) as $runsClosed
  | {scope: $scope, generated: $gen, now: $now, track: $track, readyLow: $readyLow, staleHours: $staleHours, refreshSecs: $refreshSecs, refreshError: $refreshErr, runStaleHours: $runStale, ipStaleHours: $ipStale, stuckHours: $stuckHours,
   repos: $repos[0], runs: $runs, runsClosed: $runsClosed, roundsDays: $roundsDays, runsError: $runsErr, calls: $calls, seconds: $secs,
   callList: ($callList | split("\n") | map(select(length > 0) | split("\t") | {at: .[0], ok: (.[1] == "ok"), path: .[2]})),
   rate: ($r1 | split(" ") | if length == 3 then {left: (.[0] | tonumber), limit: (.[1] | tonumber), reset: (.[2] | tonumber)} else null end)}')" \
  || { echo "optivem: dashboard: could not assemble the data" >&2; exit 1; }
fi  # end of collection (skipped with --from)

# Renderer: the data -> one self-contained page. Status lines are counts only; tickets are named in the details.
# The verdict on a repo's setup and watchers comes with the shared check, so saved data (--from) is judged the same way.
setup_rules="$(bash "$here/setup-gate.sh" --jq)" && [ -n "$setup_rules" ] || { echo "optivem: dashboard: could not read the setup rules (setup-gate.sh --jq)" >&2; exit 1; }
render="$setup_rules"'
def e: tostring | @html;
def hours($t): (($now | fromdateiso8601) - ($t | fromdateiso8601)) / 3600;
def ago($t): hours($t) as $h | if $h < 1 then "\($h * 60 | floor) min" elif $h < 48 then "\($h | floor) h" else "\($h / 24 | floor) d" end;
def iss($r; $n): "https://github.com/\($r)/issues/\($n)";
def short: sub("^[^/]+/"; "");
def plural($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
def cmd($c): "<code>\($c | e)</code>";
def st: (.status // "") | ascii_downcase;
def tick: {ref: "\(.repo | short)#\(.n)", url: iss(.repo; .n), title, note: ago(.updated)};
def tlist($rows): "<ul class=\"t\">" + ([$rows[] | "<li><a href=\"\(.url | e)\">\(.ref | e)</a> \(.title | e)<span class=\"age\(if .over then " over" else "" end)\">\(.note // "" | e)</span></li>"] | join("")) + "</ul>";
. as $d
| [$d.repos[] | . as $r | .issues[] | select(.run | not) | . + {repo: $r.repo}] as $tk
# The derived `blocked` sub-status: the shared blocker-kind rule (scripts/blocker-kind.sh, optivem/claude-skills#811)
# over the open blockers, with their statuses from the tickets read. A blocker that is itself blocked passes on its own
# kind down the chain (inherited, cycle-safe), and one in a repo the build did not read is unread: unknown
# (optivem/claude-skills#885). blockKind: needs-you, needs-refining (also a blocked ticket whose blockers could not be
# read), unknown, parked (behind deferred work), queue-wait (every blocker Ready or In progress: not blocked) or
# live-check (only live checks: never blocks). chainBlocked: the ticket is held and counts as Blocked (needs-you,
# needs-refining or unknown); a parked ticket is held too but waits on a deferral by the user: its own grey line.
| ($tk | map({key: "\(.repo)#\(.n)", value: .}) | from_entries) as $byRef
| ([$d.repos[].repo]) as $read
| def bkind($seen):
    if .blocked | not then null
    elif (.blockers // []) | length == 0 then "needs-refining"
    else [.blockers[] | . as $b | $byRef[$b.ref] as $x
        | {status: (if $x then $x.status else null end), labels: (($b.labels // []) + (if $x then $x.labels // [] else [] end)),
           stuck: (if $x then $x.stuck // false else false end),
           unread: (($b.ref | sub("#[0-9]+$"; "")) as $r | any($read[]; . == $r) | not),
           inherited: (if $x and $x.blocked and (any($seen[]; . == $b.ref) | not) then ($x | bkind($seen + [$b.ref])) else null end)}]
      | ticket_block_kind end;
  ($tk | map(. + {blockKind: bkind(["\(.repo)#\(.n)"])})
  | map(. + {held: ((.blockKind // "none") | blocks_kind), chainBlocked: ((.blockKind // "none") | blocks_kind and . != "parked"), liveCheck: ((.labels // []) | index("live-check") != null)})) as $tk
# How long a stuck ticket has been stuck (optivem/claude-skills#717): since its last Stuck: / Not refined: comment, else its
# last update; `over` past the stuckFlagHours setting.
| ($d.stuckHours // 4) as $sh
| ($tk | map(if .stuck then (.stuckSince // .updated) as $s | . + {since: $s, over: (hours($s) > $sh)} else . end)) as $tk
| ($tk | map(select(.status == null))) as $intake
| ($tk | map(select(st == "backlog"))) as $backlog
| ($tk | map(select(st == "todo"))) as $ready
| ($tk | map(select(st == "in progress"))) as $prog
| ($tk | map(select(st == "in review"))) as $review
| ([$d.repos[] | select(setup_problems($now) | length > 0)]) as $setupBad
| ($d.repos | map(select((.errors | length) > 0))) as $readBad
# A watcher is broken (disabled, last run failed) or stale (its last completed run is older than 7 days, with the default of pipeline-watch.sh
# max age): the repo is then not watched, and a dead watcher looks like "all green" (optivem/claude-skills#696).
| ([$d.repos[] | . as $r | .watchers[] | watcher_problem($now) as $p | select($p != null)
    | . + {repo: $r.repo, problem: $p, stale: ($p == "silent")}]) as $wBad
| ([$d.repos[] | .watchers | length] | add // 0) as $wAll
| ([$d.repos[] | . as $r | .pipelines[] | select(.state == "fail") | . as $p
    | . + {repo: $r.repo, ticket: ([$r.issues[] | select(.pipelineRed) | select((.title | ascii_downcase) as $t
        | ($t | contains($p.file | ascii_downcase)) or ($t | contains($p.name | ascii_downcase)))] | first)}]) as $red
| ($red | map(select(.ticket == null))) as $untracked
| ($d.runs | map(select(hours(.updated) > $d.runStaleHours))) as $staleRuns
| ($prog | map(select(hours(.updated) > $d.ipStaleHours))) as $staleIp
| ([$d.repos[] | .repo as $r | (.closedStuck // [])[] | . + {repo: $r}]) as $closedStuck
# A live-check ticket (optivem/claude-skills#811) is never on you nor blocked: it has its own grey line.
| ($tk | map(select((.deferred | not) and (.liveCheck | not) and (.decision or .human or (st == "in review") or .stuck)))) as $onYou
| ($onYou | map(select(.stuck))) as $wStuck
| ($wStuck | map(select(.over))) as $wOver
| ($onYou | map(select(.decision or .human or (st == "in review")))) as $wAsk
# Blocked lists each ticket once (optivem/claude-skills#799): on you, or on another ticket that needs you or refining
# (optivem/claude-skills#811); a queue wait (blocker Ready or In progress) and the live checks are grey lines, not Blocked.
| ($tk | map(select(.blocked and (.liveCheck | not) and (. as $x | $onYou | any(.repo == $x.repo and .n == $x.n) | not)))) as $behind
| ($behind | map(select(.chainBlocked))) as $onOther
| ($behind | map(select(.blockKind == "queue-wait"))) as $queue
| ($behind | map(select(.blockKind == "parked" and (.deferred | not)))) as $parkedBehind
| ($tk | map(select(.liveCheck and (.deferred | not)))) as $live
# A P0 ticket that waits on the user (optivem/claude-skills#766): human, stuck or decision, or a Pipeline red: Bug blocked by a human ticket.
| ($tk | map(select((.deferred | not) and (.labels | index("p0") != null)
    and (.liveCheck | not) and (.decision or .human or .stuck or (.pipelineRed and .blockKind == "needs-you"))))) as $wP0
| ($tk | map(select(.deferred and (.notBefore == null or ((.notBefore | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")) and .notBefore <= ($now[:10])))))) as $due
| [
  {nm: "Setup", s: (if ($setupBad | length) + ($readBad | length) > 0 then "red" else "green" end),
   one: ((if ($setupBad | length) > 0 then "\($setupBad | length) of \($d.repos | length) repos need setup" else "All \($d.repos | length) repos set up" end)
        + (if ($readBad | length) > 0 then "; \($readBad | length) could not be fully read" else "" end)),
   fix: (if ($setupBad | length) == 1 then cmd("/optivem:setup --repo \($setupBad[0].repo | short)") elif ($setupBad | length) > 1 then cmd("/optivem:setup") else null end),
   body: (if ($setupBad | length) + ($readBad | length) == 0 then null else
     (if ($setupBad | length) == 0 then "" else
       "<table class=\"g\"><tr><th>Repo</th><th>Pipeline watcher</th><th>Sonar watcher</th><th>Labels</th><th>Fix</th></tr>"
       + ([$setupBad[] | . as $r | def broken($f): [$wBad[] | select(.repo == $r.repo and .file == $f) | {disabled: "is disabled", failed: "failed its last run", silent: "completed no run for 7 days"}[.problem]] | first;
          "<tr><td>\(.repo | e)</td><td>"
          + (if .setup.watcher == "bad" then "<b class=\"bad\">missing</b>" elif .setup.watcher == "unreadable" then "<b class=\"bad\">can not be read</b>" elif (.setup.unwatched | length) > 0 then "<b class=\"bad\">does not watch \(.setup.unwatched | join(", ") | e)</b>" elif broken("pipeline-bug") then "<b class=\"bad\">\(broken("pipeline-bug"))</b>" elif .setup.watcher == "na" then "–" else "ok" end)
          + "</td><td>\(if .setup.sonar == "bad" then "<b class=\"bad\">missing</b>" elif broken("sonar-findings") then "<b class=\"bad\">\(broken("sonar-findings"))</b>" elif .setup.sonar == "na" then "–" else "ok" end)</td><td>"
          + (if ((.setup.missingLabels // []) | length) > 0 then "<b class=\"bad\">missing \(.setup.missingLabels | join(", ") | e)</b>" else "ok" end)
          + "</td><td>\(cmd("/optivem:setup --repo \(.repo | short)"))</td></tr>"] | join("")) + "</table>" end)
     + ([$readBad[] | "<p class=\"bad\">\(.repo | e): \(.errors | join("; ") | e)</p>"] | join("")) end)},
  {nm: "Watchers", s: (if ($wBad | length) + ($untracked | length) > 0 then "red" else "green" end),
   one: ((if ($wBad | length) > 0 then "\($wBad | length) of \($wAll) watchers failing" else "All \($wAll) watchers passing" end)
        + (if ($untracked | length) > 0 then "; \(plural($untracked | length; "red pipeline")) with no ticket" else "" end)
        + (if ($wBad | length) > 0 then "; \(plural($wBad | map(.repo) | unique | length; "repo")) not watched" else "" end)),
   fix: ([(if ($wBad | length) > 0 then "<a href=\"\($wBad[0].url // "https://github.com/\($wBad[0].repo)/actions" | e)\">Open its last run</a>" else empty end),
          ($untracked[] | cmd("/optivem:create --priority P0 \(.url)"))] | if length == 0 then null else join(" · ") end),
   body: (if ($wBad | length) + ($untracked | length) == 0 then null else
     "<ul class=\"t\">" + ([$wBad[] | "<li>\(.repo | e): <a href=\"\(.url // "https://github.com/\(.repo)/actions" | e)\">\(.file | e).yml</a> "
         + (if .stale then "last ran \(ago(.at)) ago: not watched" elif .enabled then "failed its last run: not watched" else "is disabled, not watched: <code>gh workflow enable \(.file | e).yml -R \(.repo | e)</code>" end) + "</li>"] | join(""))
     + ([$untracked[] | "<li>\(.repo | e): <a href=\"\(.url | e)\">\(.name | e)</a> is red and no open Pipeline red ticket names it: its watcher missed it</li>"] | join("")) + "</ul>" end)},
  {nm: "Trunk", s: (if ($red | length) > 0 then "red" else "green" end),
   one: (if ($red | length) == 0 then "Every pipeline read is green"
         else "\(plural([$red[].repo] | unique | length; "repo")) red, \($red | map(select(.ticket != null)) | length) of \($red | length) red pipelines with a fix ticket" end),
   fix: (if ($red | length) > 0 then cmd("/optivem:fix-pipelines") else null end),
   body: (if ($red | length) == 0 then null else
     "<ul class=\"t\">" + ([$red[] | "<li>\(.repo | e): <a href=\"\(.url | e)\">\(.name | e)</a> red for \(ago(.at))"
       + (if .ticket then " · <a href=\"\(iss(.repo; .ticket.n) | e)\">\(.repo | short | e)#\(.ticket.n)</a>" else " · no ticket" end) + "</li>"] | join("")) + "</ul>" end)},
  {nm: "Blocked", s: (if ($wP0 | length) > 0 then "red" elif ($onYou | length) + ($onOther | length) > 0 then "yellow" else "green" end),
   one: ((if ($wP0 | length) > 0 then "P0 waits on you: \($wP0 | map("\(.repo | short)#\(.n)") | join(", ")), run /optivem:fix-pipelines; " else "" end)
        + if ($onYou | length) + ($onOther | length) == 0 then "Nothing blocked"
         else "\(plural($onYou | length + ($onOther | length); "ticket")): on you \($onYou | length) (\($onYou | map(select(.decision)) | length) decision, \($onYou | map(select(.human and (.decision | not))) | length) human, \($onYou | map(select((st == "in review") and (.decision | not) and (.human | not))) | length) review, \($onYou | map(select(.stuck and (.decision | not) and (.human | not) and (st != "in review"))) | length) stuck"
           + (if ($wOver | length) > 0 then ", \($wOver | length) over \($sh) h" else "" end)
           + "); on another ticket \($onOther | length) (\($onOther | map(select(.blockKind == "needs-you")) | length) waiting on a ticket that needs you, \($onOther | map(select(.blockKind == "needs-refining")) | length) waiting on an unrefined ticket\($onOther | map(select(.blockKind == "unknown")) | length | if . > 0 then ", \(.) waiting on a ticket in a repo not read" else "" end))" end),
   fix: (if ($wP0 | length) > 0 then cmd("/optivem:fix-pipelines")
         else ([if ($onYou | length) > 0 or ($onOther | any(.blockKind == "needs-you")) then cmd("/optivem:unblock") else empty end,
                if ($onOther | any(.blockKind == "needs-refining")) then cmd("/optivem:refine") else empty end] | if length == 0 then null else join(" · ") end) end),
   info: [(if ($queue | length) > 0 then {one: "\(plural($queue | length; "ticket")) waiting on the queue (a Ready or In progress ticket): nothing to do", fix: cmd("/optivem:implement"),
             body: tlist([$queue | sort_by(.updated)[] | ((.blockers // []) | map(.ref | short) | join(", ")) as $by | tick | .note = "waiting on a Ready ticket\(if $by != "" then " (\($by))" else "" end) · \(.note)"])} else empty end),
          (if ($parkedBehind | length) > 0 then {one: "\(plural($parkedBehind | length; "ticket")) parked behind deferred work: nothing to do until you un-defer it", fix: null,
             body: tlist([$parkedBehind | sort_by(.updated)[] | ((.blockers // []) | map(.ref | short) | join(", ")) as $by | tick | .note = "behind deferred work\(if $by != "" then " (\($by))" else "" end) · \(.note)"])} else empty end),
          (if ($live | length) > 0 then {one: "\(plural($live | length; "live check")) to verify", fix: cmd("/optivem:unblock"),
             body: tlist([$live | sort_by(.updated)[] | tick])} else empty end)],
   body: (if ($onYou | length) + ($onOther | length) == 0 then null else
     (if ($onYou | length) > 0 then "<p><b>On you</b></p>" + tlist(
       [$wOver | sort_by(.since)[], ($wStuck | map(select(.over | not)) | sort_by(.since)[]) | . as $x | tick
         | .note = "stuck \(ago($x.since)) · /optivem:refine \($x.repo)#\($x.n)" | .over = $x.over]
       + [$onYou | map(select((.stuck | not) and ((.human and (.decision | not)) | not))) | sort_by(.updated)[] | tick]) else "" end)
     + (([$onYou[] | select((.stuck | not) and .human and (.decision | not) and (.held | not))] | length) > 0 as $any
       | if $any then "<p><b>You can do now</b></p>" + tlist([$onYou | map(select((.stuck | not) and .human and (.decision | not) and (.held | not))) | sort_by(.updated)[] | tick]) else "" end)
     + (([$onYou[] | select((.stuck | not) and .human and (.decision | not) and .held)] | length) > 0 as $any
       | if $any then "<p><b>Waiting on a blocker</b></p>" + tlist([$onYou | map(select((.stuck | not) and .human and (.decision | not) and .held)) | sort_by(.updated)[] | ((.blockers // []) | map(.ref | short) | join(", ")) as $by | tick | .note = "waiting on \($by) · \(.note)"]) else "" end)
     + (if ($onOther | length) > 0 then "<p><b>On another ticket</b></p>" + tlist([$onOther | sort_by(.updated)[] | ({"needs-you": "waiting on a ticket that needs you", "unknown": "waiting on a ticket in a repo not read (status unknown)"}[.blockKind] // "waiting on an unrefined ticket") as $k
       | ((.blockers // []) | map(.ref | short) | join(", ")) as $by | tick | .note = "\($k)\(if $by != "" then " (\($by))" else "" end) · \(.note)"]) else "" end) end)},
  {nm: "Stale", s: (if ($staleRuns | length) + ($staleIp | length) + ($closedStuck | length) > 0 then "yellow" else "green" end),
   one: ((if ($staleRuns | length) + ($staleIp | length) + ($closedStuck | length) == 0 then "No run or ticket idle"
         else ([if ($staleRuns | length) > 0 then "\(plural($staleRuns | length; "run")) idle" else empty end,
                if ($staleIp | length) > 0 then "\(plural($staleIp | length; "ticket")) In progress idle" else empty end,
                if ($closedStuck | length) > 0 then "\(plural($closedStuck | length; "closed ticket")) still labelled stuck" else empty end] | join(", ")) end)
        + (if $d.runsError != "" then "; runs not read" else "" end)),
   fix: (if ($staleRuns | length) + ($staleIp | length) > 0 then cmd("/optivem:triage") + " (the next " + cmd("/optivem:implement") + " clears them too)" else null end),
   body: (if ($staleRuns | length) + ($staleIp | length) + ($closedStuck | length) == 0 then null else
     tlist([$staleRuns[] | {ref: (.ref | short), url: iss(.ref | sub("#.*"; ""); .ref | sub(".*#"; "")), title: "\(.title) (\(.done)/\(.total))", note: "idle \(ago(.updated))"}]
           + [$staleIp[] | tick | .note = "idle \(.note)"]
           + [$closedStuck[] | {ref: "\(.repo | short)#\(.n)", url: iss(.repo; .n), title,
               note: "closed \(ago(.closed)) ago: reopen it (gh issue reopen \(.n) -R \(.repo)) or drop the label (gh issue edit \(.n) -R \(.repo) --remove-label stuck)"}]) end)},
  {nm: "Not triaged", s: (if ($intake | length) > 0 then "yellow" else "green" end),
   one: (if ($intake | length) > 0 then "\(plural($intake | length; "ticket")) with no status" else "Every ticket has a status" end),
   fix: (if ($intake | length) > 0 then cmd("/optivem:triage") else null end), body: null},
  {nm: "Deferred", s: (if ($due | length) > 0 then "yellow" else "green" end),
   one: (if ($due | length) > 0 then "\(plural($due | length; "deferred ticket")) due or with no Not before line" else "None due" end),
   fix: (if ($due | length) > 0 then cmd("/optivem:triage") else null end),
   body: (if ($due | length) == 0 then null else tlist([$due[] | (if .notBefore then "due \(.notBefore)" else "no Not before" end) as $k | tick | .note = $k]) end)},
  {nm: "To refine", s: (if ($ready | length) < $d.readyLow then "yellow" else "green" end),
   one: (if ($ready | length) < $d.readyLow then "\($ready | length) Ready, below \($d.readyLow)" else "\($ready | length) Ready is enough for now" end),
   fix: (if ($ready | length) < $d.readyLow then cmd("/optivem:refine") else null end), body: null},
  {nm: "Ready to build", s: (if ($ready | length) > 0 and ($prog | length) == 0 then "yellow" else "green" end),
   one: (if ($prog | length) > 0 then "\($prog | length) In progress, \($ready | length) Ready"
         elif ($ready | length) > 0 then "\(plural($ready | length; "ticket")) Ready, nobody working on one" else "Nothing Ready" end),
   fix: (if ($ready | length) > 0 and ($prog | length) == 0 then cmd("/optivem:implement") else null end),
   body: (if ($ready | length) + ($prog | length) == 0 then null else
     "<table class=\"g\"><tr><th>Repo</th><th>Ready</th><th>In progress</th></tr>" + ([$d.repos[] | .repo as $r
       | [$ready[] | select(.repo == $r)] as $a | [$prog[] | select(.repo == $r)] as $b | select(($a | length) + ($b | length) > 0)
       | "<tr><td>\($r | e)</td><td>\($a | length)</td><td>\($b | length)</td></tr>"] | join("")) + "</table>" end)}
  ] as $checks
| ($checks | map(select(.s == "red")) | length) as $nr | ($checks | map(select(.s == "yellow")) | length) as $ny
| (if $nr > 0 then "\(plural($nr; "check")) red" elif $ny > 0 then "\(plural($ny; "check")) waiting on you" else "All clear" end) as $headline
| def bar($xs): {n: ($xs | length), plain: ($xs | map(select((.deferred or .blockKind == "parked" or .decision or .human or .stuck or .chainBlocked) | not)) | length),
    deferred: ($xs | map(select(.deferred or ((.decision or .human or .stuck) | not) and .blockKind == "parked")) | length), dh: ($xs | map(select((.deferred | not) and (.decision or .human))) | length),
    stuck: ($xs | map(select((.deferred | not) and ((.decision or .human) | not) and .stuck)) | length),
    blocked: ($xs | map(select((.deferred | not) and ((.decision or .human or .stuck) | not) and .chainBlocked)) | length)};
  def seg($b): [["plain", $b.plain], ["deferred", $b.deferred], ["dh", $b.dh], ["blocked", $b.blocked], ["stuck", $b.stuck]] | map(select(.[1] > 0));
  def segname: {plain: "plain", deferred: "deferred", dh: "decision / human", blocked: "blocked", stuck: "stuck"}[.];
([[$d.runs[], $d.runsClosed[]][] | {(.ref): .title}] | add // {}) as $rt
| ([$d.repos[] | . as $r | (.rounds // [])[] | . as $t
    | ([$t.runs[] | select(($rt[.] // "") | startswith("Refine run"))] | length) as $pa
    | $t + {repo: $r.repo, passes: $pa, total: ($t.returns + $t.stuck + $pa)}]) as $rounds
| def avg($k): if ($rounds | length) == 0 then 0 else ($rounds | map(.[$k]) | add) / ($rounds | length) * 10 | round / 10 end;
[["No status", $intake, "not triaged"], ["Backlog", $backlog, ""], ["Ready", $ready, ""], ["In progress", $prog, "nothing pulling"], ["In review", $review, ""]] as $cols
| "<!doctype html>
<html lang=\"en\"><head><meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<meta name=\"color-scheme\" content=\"light dark\">
<base target=\"_blank\">
<title>Optivem Flow · \($headline | e)</title>
<style>
:root{color-scheme:light dark;--bg:#fff;--fg:#14171f;--mut:#667085;--line:#e4e7ec;--card:#f8f9fb;--bad:#d92d20;--warn:#f79009;--ok:#12b76a}
@media(prefers-color-scheme:dark){:root{--bg:#0f1218;--fg:#e8eaf0;--mut:#98a2b3;--line:#262b36;--card:#171b24}}
body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.45 system-ui,-apple-system,\"Segoe UI\",Roboto,sans-serif}
main{max-width:1000px;margin:0 auto;padding:28px 20px 48px}a{color:inherit;text-decoration-color:var(--mut)}
header{display:flex;justify-content:space-between;align-items:baseline;gap:12px;flex-wrap:wrap}
h1{font-size:28px;margin:0}h2{font-size:15px;margin:30px 0 8px;color:var(--mut);text-transform:uppercase;letter-spacing:.06em}
.stale{margin:12px 0 0;padding:10px 14px;border:1px solid var(--warn);border-radius:8px;background:color-mix(in srgb,var(--warn) 14%,transparent);font-weight:600}.stale a{margin-left:8px}.rstrip{position:sticky;top:0;z-index:5;display:flex;align-items:center;gap:12px;flex-wrap:wrap;margin:12px 0 0;padding:8px 14px;border:1px solid var(--line);border-radius:8px;background:var(--card);font-variant-numeric:tabular-nums}.rstrip[hidden]{display:none}#prog{flex:0 0 160px;width:160px;height:8px;accent-color:var(--warn)}
.sub,.age,footer{color:var(--mut)}.sub{margin:4px 0 0}.age{margin-left:8px;font-size:13px}.age.over{color:var(--warn);font-weight:600}
.tally{display:flex;gap:14px;margin:14px 0 0;font-weight:600}
.dot{display:inline-block;width:12px;height:12px;border-radius:50%;margin-right:6px;vertical-align:-1px}
.red{background:var(--bad)}.yellow{background:var(--warn)}.green{background:var(--ok)}.bad{color:var(--bad)}
.chk{border-top:1px solid var(--line)}.chk>summary,.chk>div:not(.det){display:grid;grid-template-columns:28px 160px minmax(0,1fr) fit-content(45%);gap:10px;align-items:center;padding:10px 0;list-style:none}
.chk>summary{cursor:pointer}.chk>summary::-webkit-details-marker{display:none}.num{color:var(--mut)}.nm{font-weight:600}
.more{color:var(--mut);font-size:13px}code{font:13px ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--card);border:1px solid var(--line);border-radius:5px;padding:2px 6px}
.det{display:block;padding:0 0 12px 38px;overflow-wrap:anywhere}.chk code{overflow-wrap:anywhere}ul.t{margin:0;padding-left:18px}ul.t li{margin:2px 0}
table{border-collapse:collapse;width:100%}th,td{padding:6px 8px;border-top:1px solid var(--line);text-align:right;font-variant-numeric:tabular-nums}
th:first-child,td:first-child{text-align:left}th{color:var(--mut);font-weight:600;font-size:13px}table.g th,table.g td{text-align:left}
.flow{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:10px}.col{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:12px}
.col .v{font-size:26px;font-weight:700}.col .l{font-weight:600}.col .s{color:var(--mut);font-size:12px;margin-top:4px}
.sb{display:flex;height:8px;border-radius:4px;overflow:hidden;background:var(--line);margin-top:8px}
.gdot{display:inline-block;width:12px;height:12px;border-radius:50%;margin-right:6px;vertical-align:-1px;background:var(--mut)}.one.info{color:var(--mut)}
.plain{background:#5fd39a}.deferred{background:#8fa0bf}.dh{background:#ffc04d}.stuck{background:#ff5c95}.blocked{background:#b18cf2}
.key{display:flex;flex-wrap:wrap;gap:14px;color:var(--mut);font-size:13px;margin:8px 0}.key i{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:5px}
footer{margin-top:32px;font-size:13px}.calls{margin-top:10px}.calls summary{cursor:pointer}.calls pre{font:12px ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre-wrap;word-break:break-all;background:var(--card);border:1px solid var(--line);border-radius:8px;padding:10px;max-height:420px;overflow:auto}
@media(max-width:640px){main{padding:20px 14px 40px}h1{font-size:24px}.tally{flex-wrap:wrap}.chk>summary,.chk>div:not(.det){grid-template-columns:minmax(0,1fr);gap:4px}.num{display:none}.det{padding-left:0}table{display:block;overflow-x:auto}.flow{grid-template-columns:repeat(auto-fit,minmax(120px,1fr))}.rstrip #prog{flex-basis:100%;width:100%}}
</style></head><body><main>
<header><h1>Optivem Flow</h1></header>
<p class=\"sub\">\($headline | e) · \($d.scope | e) · <span id=\"built\" data-gen=\"\($d.generated | e)\">built \($d.generated | e)</span>" + (if $d.track != "" and $d.track != "none" then " · <a id=\"refresh\" href=\"https://github.com/\($d.track | e)/actions/workflows/dashboard.yml\" target=\"_blank\" rel=\"noopener\">Refresh now</a>" else "" end) + "</p>
<div id=\"rstrip\" class=\"rstrip\" hidden><b id=\"wait\"></b><progress id=\"prog\" hidden data-secs=\"\($d.refreshSecs // "")\" data-why=\"\($d.refreshError // "" | e)\" data-track=\"\(if $d.track != "" and $d.track != "none" then $d.track else "" end | e)\"></progress></div>
<div id=\"stale\" class=\"stale\" hidden data-now=\"\($d.now | e)\" data-hours=\"\($d.staleHours // 2)\">This dashboard is outdated: built <span id=\"staleAge\"></span> ago, more than \($d.staleHours // 2) h." + (if $d.track != "" and $d.track != "none" then " <a id=\"staleRefresh\" href=\"https://github.com/\($d.track | e)/actions/workflows/dashboard.yml\" target=\"_blank\" rel=\"noopener\">Refresh now</a>" else "" end) + "</div>
<script>(function(){var k=\"optivem-refresh\",w=document.getElementById(\"wait\"),g=document.getElementById(\"built\").dataset.gen,a=document.getElementById(\"refresh\"),s=document.getElementById(\"stale\");
if(s){var b=Date.parse(s.dataset.now),h=+s.dataset.hours,m=(Date.now()-b)/60000;if(b&&h>0&&m>h*60){document.getElementById(\"staleAge\").textContent=m<2880?Math.floor(m/60)+\" h\":Math.floor(m/1440)+\" d\";s.hidden=false}}
var r=document.getElementById(\"rstrip\"),p=document.getElementById(\"prog\"),est=p.dataset.secs?(+p.dataset.secs+30)*1000:0,iv=0,tr=p.dataset.track,st=null;
function check(){var t=+localStorage.getItem(k);if(!t)return;if(!tr){st=\"err\";bar();return}fetch(\"https://api.github.com/repos/\"+tr+\"/actions/workflows/dashboard.yml/runs?per_page=5\",{cache:\"no-store\"}).then(function(r){if(!r.ok)throw r.status;return r.json()}).then(function(j){var x=(j.workflow_runs||[]).filter(function(u){return Date.parse(u.created_at)>=t-60000})[0];st=!x?\"none\":x.status===\"completed\"?{done:x.conclusion||\"completed\",url:x.html_url}:x.status===\"in_progress\"?{t0:Date.parse(x.run_started_at||x.created_at),url:x.html_url}:{queued:1,url:x.html_url};bar()},function(){st=\"err\";bar()})}
function say(x,u){w.textContent=x;if(u){var l=document.createElement(\"a\");l.href=u;l.textContent=\" · view the run\";w.appendChild(l)}r.hidden=!x}
function left(ms){var x=Math.ceil(ms/1000);return x<90?\"about \"+x+\" s left\":\"about \"+Math.ceil(x/60)+\" min left\"}
function bar(){var t=+localStorage.getItem(k);if(!t){p.hidden=true;clearInterval(iv);iv=0;return}
if(st===\"err\"){p.hidden=true;say(\"Cannot see the build status on GitHub\");return}
if(!st){p.hidden=true;say(\"Checking GitHub for the build…\");return}
if(st===\"none\"){p.hidden=true;say(\"Waiting for the run to show up on GitHub (click Run workflow if you haven\\u0027t)\");return}
if(st.done){p.hidden=true;say(\"The build finished (\"+st.done+\"): waiting for the new page\",st.url);return}
if(st.queued){p.hidden=true;say(\"Queued on GitHub\",st.url);return}
var el=Date.now()-st.t0;p.hidden=false;
if(est&&el<est){p.max=est;p.value=el;say(\"Running on GitHub · \"+left(est-el),st.url)}else{p.removeAttribute(\"value\");say(\"Running on GitHub\"+(est?\" · taking longer than usual\":p.dataset.why?\" (no time estimate: \"+p.dataset.why+\")\":\"\"),st.url)}}
function nap(){return typeof st===\"object\"&&st?20000:5000}
function poll(){var t=+localStorage.getItem(k);if(!t)return;if(Date.now()-t>600000){var n=st===\"none\";localStorage.removeItem(k);st=null;bar();say(n?\"No build started on GitHub: click Refresh now, then Run workflow\":\"No new page after 10 min: open the dashboard workflow runs on GitHub\");return}
check();bar();if(!iv)iv=setInterval(bar,1000);fetch(\"data.json\",{cache:\"no-store\"}).then(function(r){return r.ok?r.json():null}).then(function(j){if(j&&j.generated&&j.generated!==g){localStorage.removeItem(k);location.reload()}else setTimeout(poll,nap())},function(){setTimeout(poll,nap())})}
function go(){localStorage.setItem(k,Date.now());st=null;check();bar();if(!iv)iv=setInterval(bar,1000);setTimeout(poll,5000)}
[a,document.getElementById(\"staleRefresh\")].forEach(function(x){if(x)x.addEventListener(\"click\",go)});poll()})();</script>
<div class=\"tally\">" + ([["red", $nr], ["yellow", $ny], ["green", ($checks | map(select(.s == "green")) | length)]] | map(select(.[1] > 0) | "<span><i class=\"dot \(.[0])\"></i>\(.[1]) \(.[0])</span>") | join("")) + "</div>
<h2>Checks</h2>"
+ ([$checks | to_entries[] | .key as $i | .value as $c
   | "<span class=\"num\">\($i + 1)</span><span class=\"nm\"><i class=\"dot \($c.s)\"></i>\($c.nm | e)</span><span class=\"one\">\($c.one | e)\(if $c.body then " <span class=\"more\">· details ▸</span>" else "" end)</span><span>\($c.fix // "")</span>" as $row
   | if $c.body then "<details class=\"chk\"><summary>\($row)</summary><div class=\"det\">\($c.body)</div></details>"
     else "<div class=\"chk\"><div>\($row)</div></div>" end
   | . + ([($c.info // [])[] | "<span class=\"num\"></span><span class=\"nm\"></span><span class=\"one info\"><i class=\"gdot\"></i>\(.one | e) <span class=\"more\">· details ▸</span></span><span>\(.fix // "")</span>" as $ir
       | "<details class=\"chk\"><summary>\($ir)</summary><div class=\"det\">\(.body)</div></details>"] | join(""))] | join(""))
+ "<h2>Ticket counts</h2><div class=\"flow\">"
+ ([$cols[] | .[0] as $nm | bar(.[1]) as $b | .[2] as $why
   | "<div class=\"col\"><div class=\"v\">\($b.n)</div><div class=\"l\">\($nm | e)</div><div class=\"sb\">"
     + ([seg($b)[] | "<i class=\"\(.[0])\" style=\"flex:\(.[1])\"></i>"] | join("")) + "</div><div class=\"s\">"
     + (if (seg($b) | length) > 1 then ([seg($b)[] | "\(.[1]) \(.[0] | segname)"] | join(" · ")) elif $b.n == 0 then ($why | e) else "" end)
     + (if $nm == "Ready" and ($red | length) > 0 then "<br><b class=\"bad\">expedite: \(plural($red | length; "red pipeline"))</b>" else "" end)
     + "</div></div>"] | join(""))
+ "</div><div class=\"key\">" + (["plain", "deferred", "dh", "blocked", "stuck"] | map("<span><i class=\"\(.)\"></i>\(segname)</span>") | join("")) + "</div>"
+ "<h2>Rounds per ticket</h2><p class=\"sub\">"
+ (if ($rounds | length) == 0 then "No ticket closed in the last \($d.roundsDays) days"
   else "\(plural($rounds | length; "ticket")) closed in the last \($d.roundsDays) days · average \(avg("total")) rounds (\(avg("returns")) back to Backlog, \(avg("stuck")) stuck, \(avg("passes")) refine passes)" end)
+ "</p>"
+ (if ($rounds | map(select(.total > 0)) | length) == 0 then "" else
   "<table class=\"g\"><tr><th>Worst tickets</th><th>Back to Backlog</th><th>Stuck</th><th>Refine passes</th><th>Rounds</th></tr>"
   + ([$rounds | map(select(.total > 0)) | sort_by(-.total, .closed)[:5][] | "<tr><td><a href=\"\(.url | e)\">\(.ref | e)</a> \(.title | e)</td><td>\(.returns)</td><td>\(.stuck)</td><td>\(.passes)</td><td>\(.total)</td></tr>"] | join("")) + "</table>" end)
+ "<h2>Per repo</h2><table><tr><th>Repo</th><th>Pipelines</th><th>No status</th><th>Backlog</th><th>Ready</th><th>In progress</th><th>In review</th></tr>"
+ ([$d.repos[] | .repo as $r | .pipelines as $p
   | "<tr><td><a href=\"https://github.com/\($r | e)/issues\">\($r | e)</a></td><td>"
     + (if (.errors | length) > 0 then "<b class=\"bad\">read error</b>" elif ($p | length) == 0 then "no pipelines"
        elif any($p[]; .state == "fail") then "<b class=\"bad\">\($p | map(select(.state == "fail")) | length) red</b> of \($p | length)" else "green (\($p | length))" end) + "</td>"
     + ([$cols[] | .[1] | map(select(.repo == $r)) | length | "<td>\(.)</td>"] | join("")) + "</tr>"] | join(""))
+ "</table>
<footer>This build: \($d.calls) GitHub calls in \($d.seconds) s"
+ (if $d.rate then " · \($d.rate.left) of \($d.rate.limit) left, resets \($d.rate.reset | strftime("%H:%M")) UTC" else "" end)
+ (if $d.rerendered then " · re-rendered from saved data" else "" end)
+ " · <a href=\"calls.log\">calls.log</a>. Made by <code>scripts/dashboard.sh</code> of the optivem plugin: one static page, current state only, no history, no Claude session."
+ "<details class=\"calls\"><summary>The \($d.calls) GitHub calls of this build, by kind ▸</summary><table class=\"g\"><tr><th>Kind</th><th>Calls</th></tr>"
+ ([$d.callList[] | .path | if test("/actions/workflows/[0-9]+/runs") then "last run of a workflow" elif test("/actions/workflows") then "workflow list"
      elif test("state=closed&labels=run") then "closed run tickets" elif test("labels=run") then "run tickets"
      elif test("^graphql .* blockers$") then "blockers (one query per repo)" elif test("/dependencies/blocked_by") then "blockers of a ticket"
      elif test("/issues/[0-9]+/events") then "ticket events" elif test("/issues/[0-9]+/comments") then "ticket comments"
      elif test("state=closed&labels=stuck") then "closed stuck tickets" elif test("state=closed") then "closed tickets" elif test("/issues") then "open issues (per 100)" elif test("/labels") then "labels" else "other" end]
   | group_by(.) | map("<tr><td>\(.[0] | e)</td><td>\(length)</td></tr>") | join(""))
+ "</table><pre>" + ([$d.callList[] | "\(.at)  \(if .ok then "ok  " else "FAIL" end)  \(.path)"] | join("\n") | e) + "</pre></details></footer>
</main></body></html>"'
render="$(bash "$here/blocker-kind.sh" jq)$render"  # the shared blocker-kind rule (optivem/claude-skills#811)
render_checks="${render%%] as \$checks*}] as \$checks | (\$checks | map({(.nm): {s: .s, one: .one}}) | add)"
# The filters go to jq as files: as arguments they pass the Windows command-line limit (about 32 KB).
printf '%s' "$render" >"$work/render.jq" && printf '%s' "$render_checks" >"$work/render-checks.jq" \
  || { echo "optivem: dashboard: could not write the renderer" >&2; exit 1; }
mkdir -p "$(dirname "$out")" 2>/dev/null
# The previous build's states are read before checks.json is overwritten (--previous may name that very file).
prev="" prev_note="" src="$previous"
if [ -z "$src" ]; then site="$(cfg dashboard.siteUrl)"; [ -z "$site" ] || src="${site%/}/checks.json"; fi
if [ -n "$src" ] && [ -z "$from" ]; then  # a re-render sends no notification, so it reads no previous states
  if [[ "$src" =~ ^https?:// ]]; then
    code="$(curl -sS --max-time 20 -o "$work/prev.json" -w '%{http_code}' "$src" 2>/dev/null)" || code=000
    case "$code" in 200) prev="$(cat "$work/prev.json")" ;; 404) prev_note="no previous build to compare with ($src: 404)" ;;
      *) prev_note="could not read the previous states ($src: HTTP $code)" ;; esac
  elif [ -f "$src" ]; then prev="$(cat "$src")"
  else prev_note="no previous states at $src"; fi
  if [ -n "$prev" ] && ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$prev"; then prev=""; prev_note="the previous states are not a checks.json ($src)"; fi
fi
if ! jq -r --arg now "$now" -f "$work/render.jq" <<<"$data" | tr -d '\r' >"$out" || [ ! -s "$out" ]; then
  echo "optivem: dashboard: could not write $out" >&2; exit 1
fi
{ cat "$calls"; cat "$calls.note" 2>/dev/null || true; } >"$(dirname "$out")/calls.log" \
  || { echo "optivem: dashboard: could not write calls.log next to $out" >&2; exit 1; }
checks_now="$(jq -c --arg now "$now" -f "$work/render-checks.jq" <<<"$data" | tr -d '\r')" && [ -n "$checks_now" ] \
  && printf '%s\n' "$checks_now" >"$(dirname "$out")/checks.json" \
  || { echo "optivem: dashboard: could not write checks.json next to $out" >&2; exit 1; }
notify_bad=0
if [ -n "${OPTIVEM_NTFY_URL:-}" ] && [ -z "$from" ]; then
  if [ -z "$prev" ]; then echo "optivem: dashboard: no notification sent: ${prev_note:-no previous states (set dashboard.siteUrl or --previous)}" >&2
  else
    while IFS=$'\t' read -r nm one; do
      [ -n "$nm" ] || continue
      if curl -fsS --max-time 20 -H "Title: Optivem Flow: $nm is red" -H "Priority: high" -H "Tags: rotating_light" -d "$one" "$OPTIVEM_NTFY_URL" >/dev/null 2>"$work/ntfy.err"; then
        echo "notified: $nm is red"
      else notify_bad=$((notify_bad + 1)); echo "optivem: dashboard: could not send the notification for $nm: $(head -n1 "$work/ntfy.err" | tr -d '\r' | sed 's#https\?://[^ ]*#<url>#g')" >&2; fi
    done < <(jq -r --argjson p "$prev" 'to_entries[] | select(.value.s == "red" and (($p[.key].s // "") != "red")) | [.key, .value.one] | @tsv' <<<"$checks_now" | tr -d '\r')
  fi
fi
if $json; then printf '%s\n' "$data" >"$out.json" || { echo "optivem: dashboard: could not write $out.json" >&2; exit 1; }; fi
jq -r '(.repos[] | select(.errors | length > 0) | "optivem: dashboard: \(.repo): \(.errors | join("; "))"),
       (if .runsError != "" then "optivem: dashboard: runs: \(.runsError)" else empty end)' <<<"$data" >&2
if [ -n "$from" ]; then echo "wrote $out (re-rendered from $from, no GitHub call)"; else echo "wrote $out ($(jq -r .calls <<<"$data") GitHub calls)"; fi
bad="$(jq '([.repos[] | select(.errors | length > 0)] | length) + (if .runsError != "" then 1 else 0 end)' <<<"$data" | tr -d '\r')"
[ "$notify_bad" -eq 0 ] || { echo "optivem: dashboard: $notify_bad notifications not sent; the build fails so the next one tries again" >&2; exit 3; }
[ "${bad:-1}" -eq 0 ] || { echo "optivem: dashboard: $bad read errors (above); the page shows them" >&2; exit 3; }
exit 0
