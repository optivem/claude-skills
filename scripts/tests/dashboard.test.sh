#!/usr/bin/env bash
# Tests for scripts/dashboard.sh, the Optivem Flow page (optivem/claude-skills#676, #720, #721, #722): the ten checks and
# their fix commands, count-only status lines, ticket counts, the read list (globs, no entry: every active non-reusable
# workflow), the watcher trigger list from the local clone, calls.log and the footer, escaping, and read errors
# (exit 3, the page still written). `gh` is a stub on PATH that answers from fixture files. No network.
# Run: bash scripts/tests/dashboard.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; if command -v cygpath >/dev/null 2>&1; then tmp="$(cygpath -m "$tmp")"; fi  # Git Bash: one C:/ path for bash and the native jq alike
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$1" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $2"; fi; }
has() { grep -qF -- "$2" "$1"; ok $? "expected in $(basename "$1"): $2"; }
hasnt() { ! grep -qF -- "$2" "$1"; ok $? "unexpected in $(basename "$1"): $2"; }

export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export STUB="$tmp/stub"; mkdir -p "$STUB" "$tmp/bin"
export PATH="$(if command -v cygpath >/dev/null 2>&1; then cygpath -u "$tmp/bin"; else echo "$tmp/bin"; fi):$PATH"  # a C:/ entry would split at the colon

# gh stub: `gh api [-H x] <path> [--jq f]` -> the fixture for the path; o/old's issues fail like a missing repo.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
path="" filter=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; -H|-X|-f) shift 2 ;; api) shift ;; *) [ -n "$path" ] || path="$1"; shift ;; esac
done
echo "$*" >>"$STUB/gh.all"
[ "$path" != graphql ] || { echo "graphql" >>"$STUB/graphql.log"; [ -f "$STUB/graphql.json" ] || { echo "HTTP 403" >&2; exit 1; }; cat "$STUB/graphql.json"; exit 0; }
r="$(sed -nE 's#^repos/o/([^/]+)/.*#\1#p' <<<"$path")"
case "$path" in
  rate_limit) f="$STUB/rate.json" ;;
  repos/o/*/issues\?state=open\&labels=run*) f="$STUB/runs.json" ;;
  repos/o/old/issues*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  repos/o/*/issues\?state=closed\&labels=run*) f="$STUB/closed-runs.json" ;;
  repos/o/*/issues\?state=closed\&labels=stuck*) f="$STUB/$r.closed-stuck.json"; [ -f "$f" ] || { echo '[]'; exit 0; } ;;
  repos/o/*/issues\?state=closed*) f="$STUB/$r.closed.json"; [ -f "$f" ] || { echo '[]'; exit 0; } ;;
  repos/o/*/issues/*/dependencies/blocked_by*) f="$STUB/blocked_by.$(sed -nE 's#.*/issues/([0-9]+)/dependencies.*#\1#p' <<<"$path").json" ;;
  repos/o/*/issues/*/events*) f="$STUB/events.$(sed -nE 's#.*/issues/([0-9]+)/events.*#\1#p' <<<"$path").json"; [ -f "$f" ] || { echo '[]'; exit 0; } ;;
  repos/o/*/issues/*/comments*) f="$STUB/comments.$(sed -nE 's#.*/issues/([0-9]+)/comments.*#\1#p' <<<"$path").json"; [ -f "$f" ] || { echo '[]'; exit 0; } ;;
  repos/o/*/issues\?state=open\&per_page=100\&page=*) f="$STUB/$r.issues.${path##*page=}.json"; [ -f "$f" ] || { echo '[]'; exit 0; } ;;
  repos/o/*/actions/workflows\?*) f="$STUB/$r.workflows.json" ;;
  repos/o/*/actions/workflows/*/runs*) id="$(sed -nE 's#.*/workflows/([0-9]+)/runs.*#\1#p' <<<"$path")"; f="$STUB/run.$id.json"
    [ -f "$f" ] || { echo '{"workflow_runs":[]}'; exit 0; } ;;
  repos/o/*/labels*) f="$STUB/$r.labels.json" ;;
  *) echo "gh stub: unexpected path $path" >&2; exit 1 ;;
esac
[ -f "$f" ] || { echo "gh stub: no fixture $f" >&2; exit 1; }
if [ -n "$filter" ]; then jq -r "$filter" "$f"; else cat "$f"; fi
SH
chmod +x "$tmp/bin/gh"

# Clones: api (settings, tracking repo; a pipeline and no watcher), web (a watcher that misses Deploy), old (unreadable).
for r in api web old; do
  git init -q "$tmp/ws/$r"; git -C "$tmp/ws/$r" remote add origin "https://github.com/o/$r"; mkdir -p "$tmp/ws/$r/.github/workflows"
done
printf 'name: CI\non: push\n' > "$tmp/ws/api/.github/workflows/ci.yml"
printf 'name: Deploy\non: push\n' > "$tmp/ws/web/.github/workflows/deploy.yml"
printf 'name: Other\non: push\n' > "$tmp/ws/web/.github/workflows/other.yml"
printf 'name: Deploy tag\non:\n  push:\n    tags:\n      - "v*"  # a tag-triggered pipeline\n  workflow_dispatch:\n' > "$tmp/ws/web/.github/workflows/deploy-tag.yml"
printf 'name: pipeline-bug\non:\n  workflow_run:\n    workflows: ["Other"]\n    types: [completed]\n' > "$tmp/ws/web/.github/workflows/pipeline-bug.yml"
mkdir -p "$tmp/ws/api/.claude"
printf '{ "homeRepo": "o/api", "dashboard": { "readList": { "web": ["dep*"] }, "readyLow": 3 } }\n' > "$tmp/ws/api/.claude/optivem.json"

all_labels='[{"name":"P0"},{"name":"P1"},{"name":"P2"},{"name":"P3"},{"name":"decision"},{"name":"spike"},{"name":"human"},{"name":"deferred"},{"name":"live-check"},{"name":"setup"},{"name":"stuck"},{"name":"run"}]'
echo "$all_labels" > "$STUB/api.labels.json"
jq -c 'map(select(.name != "stuck"))' <<<"$all_labels" > "$STUB/web.labels.json"
echo '{"resources":{"core":{"remaining":4900,"limit":5000,"reset":1796940000}}}' > "$STUB/rate.json"
iss() { # number title status labels-csv updated [body] [blocked_by]
  jq -n -c --argjson n "$1" --arg t "$2" --arg s "$3" --arg l "$4" --arg u "$5" --arg b "${6:-}" --argjson bb "${7:-0}" \
    '{number: $n, title: $t, status: (if $s == "" then null else {name: $s} end), labels: ($l | split(",") | map(select(length > 0) | {name: .})),
      updated_at: $u, body: $b, issue_dependencies_summary: {blocked_by: $bb}}'
}
{ echo '['
  iss 1 'Fix login' Todo '' 2026-12-10T10:00:00Z; echo ,
  iss 2 'Decide: <b>storage</b> & "more"' Backlog decision 2026-12-09T10:00:00Z; echo ,
  iss 3 'Later' Backlog deferred 2026-12-01T10:00:00Z 'Not before: 2026-12-01'; echo ,
  iss 4 'Later too' Backlog deferred 2026-12-01T10:00:00Z 'Not before: 2027-01-01'; echo ,
  iss 5 'Wait for web' Backlog '' 2026-12-10T09:00:00Z '' 1; echo ,
  iss 6 'Pipeline red: CI' Todo P0 2026-12-10T11:00:00Z; echo ,
  iss 7 'Doing it' 'In progress' '' 2026-12-09T08:00:00Z; echo ,
  iss 8 'New idea' '' '' 2026-12-10T11:00:00Z; echo ,
  iss 10 'Implement run 2026-12-10' '' run 2026-12-10T06:00:00Z; echo ,
  echo '{"number": 9, "title": "A PR", "labels": [], "updated_at": "2026-12-10T10:00:00Z", "pull_request": {}}'
  echo ']'; } > "$STUB/api.issues.1.json"
{ echo '['; iss 1 'Rotate the key' Backlog human 2026-12-10T08:00:00Z; echo ,; iss 2 'Stuck one' Todo stuck 2026-12-10T07:00:00Z; echo ']'; } > "$STUB/web.issues.1.json"
echo '{"workflows":[{"id":11,"name":"CI","state":"active","path":".github/workflows/ci.yml"},
 {"id":12,"name":"pipeline-bug","state":"active","path":".github/workflows/pipeline-bug.yml"},
 {"id":13,"name":"Reusable","state":"active","path":".github/workflows/_reuse.yml"},
 {"id":14,"name":"Off","state":"disabled_manually","path":".github/workflows/off.yml"}]}' > "$STUB/api.workflows.json"
echo '{"workflows":[{"id":21,"name":"Deploy","state":"active","path":".github/workflows/deploy.yml"},
 {"id":23,"name":"Other","state":"active","path":".github/workflows/other.yml"},
 {"id":24,"name":"Deploy tag","state":"active","path":".github/workflows/deploy-tag.yml"},
 {"id":22,"name":"pipeline-bug","state":"disabled_manually","path":".github/workflows/pipeline-bug.yml"}]}' > "$STUB/web.workflows.json"
echo '{"workflow_runs":[{"conclusion":"failure","html_url":"https://github.com/o/api/actions/runs/111","updated_at":"2026-12-10T09:00:00Z"}]}' > "$STUB/run.11.json"
echo '{"workflow_runs":[{"conclusion":"success","html_url":"https://github.com/o/api/actions/runs/112","updated_at":"2026-12-10T09:00:00Z"}]}' > "$STUB/run.12.json"
echo '{"workflow_runs":[{"conclusion":"failure","html_url":"https://github.com/o/web/actions/runs/211","updated_at":"2026-12-08T12:00:00Z"}]}' > "$STUB/run.21.json"
# Deploy tag (optivem/claude-skills#767): runs on tag pushes; its latest default-branch run (a dispatch) would be red, its latest tag run is green.
echo '{"workflow_runs":[{"conclusion":"success","html_url":"https://github.com/o/web/actions/runs/241","updated_at":"2026-12-10T09:00:00Z"}]}' > "$STUB/run.24.json"
echo '{"workflow_runs":[{"conclusion":"success","html_url":"https://github.com/o/web/actions/runs/222","updated_at":"2026-12-10T09:00:00Z"}]}' > "$STUB/run.22.json"
echo '{"workflow_runs":[{"conclusion":"success","html_url":"https://github.com/o/web/actions/runs/231","updated_at":"2026-12-10T09:00:00Z"}]}' > "$STUB/run.23.json"
echo '[{"number":50,"title":"Implement run 2026-12-10","updated_at":"2026-12-10T06:00:00Z","repository_url":"https://api.github.com/repos/o/api","body":"- [x] o/api#1\n- [ ] o/api#7\n- [ ] o/web#2"}]' > "$STUB/runs.json"

# Rounds per ticket (optivem/claude-skills#742), window 7 days from 2026-12-10: api#20 went Todo -> Backlog twice, was labeled
# stuck once and had one refine pass (run 51) and one implement run (50); api#21 had no extra round; api#22 closed before the window.
echo '[{"number":30,"title":"Closed but stuck","closed_at":"2026-12-08T10:00:00Z","labels":[{"name":"stuck"}]}]' > "$STUB/web.closed-stuck.json"
echo '[{"number":20,"title":"Round <trip>","closed_at":"2026-12-09T10:00:00Z","labels":[]},
 {"number":21,"title":"Clean one","closed_at":"2026-12-05T10:00:00Z","labels":[]},
 {"number":22,"title":"Old one","closed_at":"2026-11-01T10:00:00Z","labels":[]},
 {"number":23,"title":"Implement run 2026-12-09","closed_at":"2026-12-09T11:00:00Z","labels":[{"name":"run"}]},
 {"number":24,"title":"A PR","closed_at":"2026-12-09T11:00:00Z","labels":[],"pull_request":{}}]' > "$STUB/api.closed.json"
echo '[{"event":"status_changed","from":"Todo","to":"Backlog"},{"event":"status_changed","from":{"name":"In progress"},"to":{"name":"Backlog"}},
 {"event":"status_changed","from":"Backlog","to":"Todo"},{"event":"labeled","label":{"name":"stuck"}},{"event":"labeled","label":{"name":"P1"}}]' > "$STUB/events.20.json"
echo '[{"event":"status_changed","from":"Backlog","to":"Todo"},{"event":"status_changed","from":"Todo","to":"In progress"}]' > "$STUB/events.21.json"
echo '[{"body":"In run o/api#51"},{"body":"In run o/api#50"},{"body":"In run o/api#51"},{"body":"just a comment"}]' > "$STUB/comments.20.json"
# A comment over the OS limit for one command-line argument (optivem/home#139): the rounds still count, the repo read never fails.
{ printf '[{"body":"In run o/api#51"},{"body":"In run o/api#50"},{"body":"In run o/api#51"},{"body":"just a comment"},{"body":"'
  head -c 300000 /dev/zero | tr '\0' x; printf '"}]\n'; } > "$STUB/comments.20.json"
[ "$(wc -c < "$STUB/comments.20.json")" -gt 300000 ]; ok $? "the long-comment fixture is over 300 KB"
echo '[{"body":"In run o/api#50"}]' > "$STUB/comments.21.json"
# Stuck since (optivem/claude-skills#717): web#2 was marked not refined at 06:00 (a later plain comment doesn't count): 6 h, over 4.
echo '[{"body":"Not refined: no Done when","created_at":"2026-12-10T06:00:00Z"},{"body":"ok","created_at":"2026-12-10T11:00:00Z"}]' > "$STUB/comments.2.json"
echo '[{"number":51,"title":"Refine run 2026-12-08","repository_url":"https://api.github.com/repos/o/api"},{"number":52,"title":"Implement run 2026-12-07","repository_url":"https://api.github.com/repos/o/api"}]' > "$STUB/closed-runs.json"

# Blockers (optivem/claude-skills#743, #811): api#5 waits on web#1 (Backlog, human): blocked, waiting on a ticket that needs you.
echo '{"data":{"repository":{"i5":{"blockedBy":{"nodes":[{"number":1,"state":"OPEN","repository":{"nameWithOwner":"o/web"},"labels":{"nodes":[{"name":"human"}]}},
  {"number":2,"state":"CLOSED","repository":{"nameWithOwner":"o/web"},"labels":{"nodes":[]}}]}}}}}' > "$STUB/graphql.json"
out="$tmp/site/index.html"
bash "$scripts/dashboard.sh" -C "$tmp/ws/api" --repo "$tmp/ws/api" --repo "$tmp/ws/web" -o "$out" --json \
  --generated "2026-12-10 12:00" --now 2026-12-10T12:00:00Z >"$tmp/stdout" 2>"$tmp/err"
ok $? "exit 0 when every read is whole"
p="$out"
has "$p" '<h1>Optivem Flow</h1>'
has "$p" '<title>Optivem Flow · 3 checks red</title>'
has "$p" '<div class="tally"><span><i class="dot red"></i>3 red</span>'
has "$p" '2 repos by --repo · <span id="built" data-gen="2026-12-10 12:00">built 2026-12-10 12:00</span>'
has "$p" 'href="https://github.com/o/api/actions/workflows/dashboard.yml" target="_blank" rel="noopener">Refresh now'
has "$p" 'Running on GitHub'
has "$p" 'Queued on GitHub'
has "$p" 'x.status==="in_progress"'
has "$p" 'url:x.html_url'
has "$p" 'function nap(){return typeof st==="object"&&st?20000:5000}'
# Refresh now sits in the sub line, after the built age, not in the header.
has "$p" '</span> · <a id="refresh"'
hasnt "$p" '<header><h1>Optivem Flow</h1><a'
has "$p" '<progress id="prog" hidden'
has "$p" 'fetch("data.json"'
# Narrow screens (optivem/claude-skills#782): each check row stacks in one column, details lose their indent, wide tables scroll inside.
has "$p" '@media(max-width:640px){'
has "$p" '.chk>summary,.chk>div:not(.det){grid-template-columns:minmax(0,1fr);gap:4px}.num{display:none}.det{padding-left:0}table{display:block;overflow-x:auto}'
# The waiting state follows a real GitHub run (optivem/claude-skills#797): the page asks the public Actions API for a
# run created after the click; no run, a finished run or an API error shows no bar.
has "$p" 'data-track="o/api"'
has "$p" '"https://api.github.com/repos/"+tr+"/actions/workflows/dashboard.yml/runs?per_page=5"'
has "$p" 'Waiting for the run to show up on GitHub (click Run workflow if you haven\u0027t)'
has "$p" 'Cannot see the build status on GitHub'
has "$p" 'Date.parse(x.run_started_at||x.created_at)'
# optivem/claude-skills#904: a ticket closed past close.sh is listed with what fixes it.
has "$p" '1 closed ticket still labelled stuck'
has "$p" 'Closed but stuck'; has "$p" 'gh issue reopen 30 -R o/web'; has "$p" '--remove-label stuck'
has "$tmp/site/calls.log" 'repos/o/web/issues?state=closed&labels=stuck&per_page=100'

# 1 Setup: api has no watcher, web's watcher misses Deploy and web lacks the stuck label.
has "$p" '2 of 2 repos need setup'
has "$p" '<code>/optivem:setup</code>'
has "$p" '<tr><td>o/api</td><td><b class="bad">missing</b>'
has "$p" 'does not watch Deploy'
has "$p" 'missing stuck'
# 2 Watchers: web's pipeline-bug is disabled; its Deploy is red with no Pipeline red ticket.
has "$p" '1 of 2 watchers failing; 1 red pipeline with no ticket'
has "$p" 'gh workflow enable pipeline-bug.yml -R o/web'
has "$p" 'Open its last run'
has "$p" '<code>/optivem:create --priority P0 https://github.com/o/web/actions/runs/211</code>'
# 3 Trunk: CI red with its ticket api#6, Deploy red with none; every active pipeline is read (the retired readList no longer
# narrows it, optivem/claude-skills#791: web's Other too), api skips _reuse and off.
has "$p" '2 repos red, 1 of 2 red pipelines with a fix ticket'
has "$p" '>CI</a> red for 3 h · <a href="https://github.com/o/api/issues/6">api#6</a>'
has "$p" '>Deploy</a> red for 2 d · no ticket'
has "$tmp/site/calls.log" 'workflows/23/runs'; hasnt "$tmp/site/calls.log" 'workflows/13/runs'; hasnt "$tmp/site/calls.log" 'workflows/14/runs'
has "$tmp/site/calls.log" $'workflows/22/runs?status=completed&per_page=1&exclude_pull_requests=true\n'   # a watcher: any branch
has "$tmp/site/calls.log" 'workflows/21/runs?status=completed&per_page=1&exclude_pull_requests=true&branch=main'
has "$tmp/site/calls.log" $'workflows/24/runs?status=completed&per_page=1&exclude_pull_requests=true\n'   # tag-triggered: any ref, not the default branch
hasnt "$tmp/site/calls.log" 'workflows/24/runs?status=completed&per_page=1&exclude_pull_requests=true&branch'
[ "$(jq -r '[.repos[].pipelines[] | select(.file == "deploy-tag")] | map(.state + " " + .url) | .[]' "$out.json" | tr -d '\r')" = "pass https://github.com/o/web/actions/runs/241" ]; ok $? "the tag-triggered pipeline is shown with its latest tag run, green"
# 4 Stale: the run idle 6 h, api#7 In progress idle since yesterday.
has "$p" '1 run idle, 1 ticket In progress idle'
has "$p" '<code>/optivem:triage</code>'; hasnt "$p" 'triage --stale'
has "$p" 'the next <code>/optivem:implement</code> clears them too'
has "$p" 'Implement run 2026-12-10 (1/3)'
# 5 Blocked (merged with the old Waiting on you, optivem/claude-skills#799): every ticket once, on you / on another ticket.
has "$p" 'on another ticket 1 (1 waiting on a ticket that needs you, 0 waiting on an unrefined ticket)'
has "$p" 'waiting on a ticket that needs you (web#1)'
has "$p" '<tr><td>blockers (one query per repo)</td><td>1</td></tr>'
[ "$(grep -c . "$STUB/graphql.log")" = 1 ]; ok $? "one batched blocker query for the repo with a blocked ticket, none for the other"
has "$p" 'on you 3 (1 decision, 1 human, 0 review, 1 stuck, 1 over 4 h)'
hasnt "$p" 'Waiting on you'
has "$p" '<span class="age over">stuck 6 h · /optivem:refine o/web#2</span>'
has "$tmp/site/calls.log" 'repos/o/web/issues/2/comments?per_page=100'
# 7 Ready to build (someone is In progress: green), 8 Not triaged, 9 To refine (3 Ready, low 3: green), 10 Deferred.
has "$p" '1 In progress, 3 Ready'
has "$p" '1 ticket with no status'
has "$p" '3 Ready is enough for now'
has "$p" '1 deferred ticket due or with no Not before line'
has "$p" 'due 2026-12-01'; hasnt "$p" 'Later too'
# Rounds per ticket: api#20 = 2 back to Backlog + 1 stuck + 1 refine pass (run 51, counted once; run 50 is an implement run) = 4; api#21 = 0.
has "$p" '2 tickets closed in the last 7 days · average 2 rounds (1 back to Backlog, 0.5 stuck, 0.5 refine passes)'
has "$p" '<td><a href="https://github.com/o/api/issues/20">api#20</a> Round &lt;trip&gt;</td><td>2</td><td>1</td><td>1</td><td>4</td>'
hasnt "$p" 'Clean one</td>'; hasnt "$p" 'Old one'; hasnt "$p" 'A PR</td>'
has "$p" '<tr><td>ticket events</td><td>2</td></tr>'
has "$p" '<tr><td>ticket comments</td><td>3</td></tr>'
has "$p" '<tr><td>closed tickets</td><td>2</td></tr>'
has "$p" '<tr><td>closed run tickets</td><td>1</td></tr>'
has "$tmp/site/calls.log" 'repos/o/api/issues?state=closed&since=2026-12-03T12:00:00Z&per_page=100'
# Status lines never name tickets.
[ "$(grep -oE '<span class="one">[^<]*' "$p" | grep -cE '#[0-9]')" = 0 ]; ok $? "status lines are counts only"
# Ticket counts: run tickets and PRs are not tickets; the expedite line under Ready.
has "$p" '<div class="v">1</div><div class="l">No status</div>'
has "$p" '<div class="v">5</div><div class="l">Backlog</div>'
has "$p" '<div class="v">3</div><div class="l">Ready</div>'
has "$p" 'expedite: 2 red pipelines'
has "$p" '2 deferred · 2 decision / human · 1 blocked'
has "$p" '<b class="bad">1 red</b> of 1'
# Escaping and self-containment.
has "$p" 'Decide: &lt;b&gt;storage&lt;/b&gt; &amp; &quot;more&quot;'; hasnt "$p" '<b>storage</b>'
hasnt "$p" '<script src'; hasnt "$p" '<script>alert'; hasnt "$p" 'http://'
# calls.log and the footer.
calls="$(grep -c $'\t' "$tmp/site/calls.log")"
has "$p" "This build: $calls GitHub calls in"
has "$p" '4900 of 5000 left, resets'
has "$tmp/site/calls.log" 'rate limit before: 4900 5000 1796940000; after: 4900 5000 1796940000'
has "$tmp/stdout" "($calls GitHub calls)"
has "$out.json" '"readyLow":3'
has "$out.json" '"staleHours":2'
has "$out" 'id="staleRefresh" href="https://github.com/o/api/actions/workflows/dashboard.yml"'
# The exact call list on the page: grouped by kind, then every call (path) in order.
has "$p" "The $calls GitHub calls of this build, by kind"
has "$p" '<tr><td>last run of a workflow</td><td>6</td></tr>'
has "$p" '<tr><td>open issues (per 100)</td><td>2</td></tr>'
has "$p" 'ok    repos/o/web/actions/workflows/21/runs?status=completed&amp;per_page=1&amp;exclude_pull_requests=true&amp;branch=main'

# A queue wait (optivem/claude-skills#743, #811): api#5 waits only on api#1 (Todo, no human/decision/stuck label): not
# blocked, a grey line waiting on the queue. GraphQL refused: one REST call per blocked ticket.
rm -f "$STUB/graphql.json"
echo '[{"number":1,"state":"open","repository_url":"https://api.github.com/repos/o/api","labels":[]}]' > "$STUB/blocked_by.5.json"
bash "$scripts/dashboard.sh" -C "$tmp/ws/api" --repo "$tmp/ws/api" --repo "$tmp/ws/web" -o "$tmp/c/index.html" --now 2026-12-10T12:00:00Z >/dev/null 2>"$tmp/c.err"
ok $? "a chain build exits 0 (REST blockers)"
has "$tmp/c/index.html" ' tickets: on you '
has "$tmp/c/index.html" 'on another ticket 0 (0 waiting on a ticket that needs you, 0 waiting on an unrefined ticket)'
has "$tmp/c/index.html" '<i class="gdot"></i>1 ticket waiting on the queue (a Ready or In progress ticket): nothing to do'
has "$tmp/c/index.html" 'waiting on a Ready ticket (api#1)'
has "$tmp/c/index.html" '2 deferred · 2 decision / human'; hasnt "$tmp/c/index.html" '1 blocked</div>'
has "$tmp/c/calls.log" 'repos/o/api/issues/5/dependencies/blocked_by?per_page=100'

# --from (optivem/claude-skills#732): the page from saved data, no gh call, calls.log empty; the build's own data gives the
# same page but the footer. A hand-written fixture first (no build needed), then the main build's data file.
cat > "$tmp/saved.json" <<'JSON'
{"scope":"1 repo by --repo","generated":"2026-12-09 08:00","now":"2026-12-09T08:00:00Z","track":"","readyLow":3,"runStaleHours":2,"ipStaleHours":12,
 "runs":[],"runsClosed":[],"roundsDays":7,"runsError":"","calls":7,"seconds":3,"callList":[{"at":"08:00:00","ok":true,"path":"repos/o/api/labels?per_page=100"}],"rate":null,
 "repos":[{"repo":"o/api","errors":[],"rounds":[],"pipelines":[],"watchers":[],"setup":{"watcher":"na","unwatched":[],"sonar":"na","missingLabels":[]},
  "issues":[{"n":3,"title":"Saved one","status":"Todo","updated":"2026-12-09T05:00:00Z","labels":[],"run":false,"deferred":false,"decision":false,"human":false,"stuck":false,"blocked":false,"notBefore":null,"pipelineRed":false},
   {"n":4,"title":"Fresh stuck","status":"Backlog","updated":"2026-12-09T06:00:00Z","labels":["stuck"],"run":false,"deferred":false,"decision":false,"human":false,"stuck":true,"stuckSince":"2026-12-09T06:30:00Z","blocked":false,"notBefore":null,"pipelineRed":false}]}]}
JSON
rm -f "$STUB/gh.all"
bash "$scripts/dashboard.sh" --from "$tmp/saved.json" -o "$tmp/f/index.html" >"$tmp/f.out" 2>"$tmp/f.err"
ok $? "--from: exit 0 ($(cat "$tmp/f.err"))"
[ ! -s "$STUB/gh.all" ]; ok $? "--from: no gh call"
[ ! -s "$tmp/f/calls.log" ]; ok $? "--from: calls.log written empty"
has "$tmp/f/index.html" 'built 2026-12-09 08:00'
# The outdated warning: hidden in the HTML, shown by the browser past staleHours; old data without the field gets the default 2.
has "$tmp/f/index.html" '<div id="stale" class="stale" hidden data-now="2026-12-09T08:00:00Z" data-hours="2">This dashboard is outdated'
hasnt "$tmp/f/index.html" 'id="staleRefresh"'
# Old saved data has no estimate: the bar carries none, so it stays indeterminate.
has "$tmp/f/index.html" '<progress id="prog" hidden data-secs="" data-why="" data-track=""></progress>'
has "$tmp/f/index.html" 'This build: 7 GitHub calls in 3 s · re-rendered from saved data'
has "$tmp/f/index.html" '1 ticket Ready, nobody working on one'
# A stuck ticket under the stuckFlagHours default (since its stuck comment, 1 h): listed, the row stays green (optivem/claude-skills#717).
has "$tmp/f/index.html" '<span class="age">stuck 1 h · /optivem:refine o/api#4</span>'
has "$tmp/f/index.html" '<i class="dot yellow"></i>Blocked'
# No check red: the tally leaves out the zero count, so no red dot on the page.
has "$tmp/f/index.html" '<div class="tally"><span><i class="dot yellow"></i>'
hasnt "$tmp/f/index.html" 'dot red'; hasnt "$tmp/f/index.html" '</i>0 red</span>'
has "$tmp/f/index.html" 'on you 1 (0 decision, 0 human, 0 review, 1 stuck)'
has "$tmp/f.out" 're-rendered from'
# A watcher whose last completed run is older than 7 days is stale: the repo reads "not watched" and the row is red (optivem/claude-skills#696).
jq '.repos[0].watchers = [{"role":"watcher","file":"pipeline-bug","name":"pipeline-bug","enabled":true,"state":"pass","url":"https://github.com/o/api/actions/runs/9","at":"2026-11-20T08:00:00Z"}]' "$tmp/saved.json" > "$tmp/saved.stale.json"
bash "$scripts/dashboard.sh" --from "$tmp/saved.stale.json" -o "$tmp/ws1/index.html" >/dev/null 2>&1; ok $? "--from: a stale watcher exits 0"
has "$tmp/ws1/index.html" '1 of 1 watchers failing; 1 repo not watched'
has "$tmp/ws1/index.html" 'last ran 19 d ago: not watched'
jq '.repos[0].watchers[0].at = "2026-12-08T08:00:00Z"' "$tmp/saved.stale.json" > "$tmp/saved.fresh.json"
bash "$scripts/dashboard.sh" --from "$tmp/saved.fresh.json" -o "$tmp/ws2/index.html" >/dev/null 2>&1; ok $? "--from: a recent watcher exits 0"
has "$tmp/ws2/index.html" 'All 1 watchers passing'; hasnt "$tmp/ws2/index.html" 'not watched'
# The chain, parked and unread blockers (optivem/claude-skills#885): api#11 waits on api#10 (Backlog, itself blocked by the
# human api#9): needs you, not unrefined; api#13 waits on the deferred api#12: parked, a grey line, not Blocked; api#14
# waits on o/other#1 in a repo not read: unknown; api#16 and api#15 block each other: the cycle stays unrefined.
mkdir -p "$tmp/ch"
jq '.repos[0].issues = ([
  {n: 9, title: "Make the secret", status: "Backlog", labels: ["human"], human: true},
  {n: 10, title: "Middle", status: "Backlog", blocked: true, blockers: [{ref: "o/api#9", labels: ["human"]}]},
  {n: 11, title: "Behind human", status: "Backlog", blocked: true, blockers: [{ref: "o/api#10", labels: []}]},
  {n: 12, title: "Later", status: "Backlog", labels: ["deferred"], deferred: true},
  {n: 13, title: "Behind deferred", status: "Backlog", blocked: true, blockers: [{ref: "o/api#12", labels: ["deferred"]}]},
  {n: 14, title: "Behind other repo", status: "Backlog", blocked: true, blockers: [{ref: "o/other#1", labels: []}]},
  {n: 15, title: "Cycle A", status: "Backlog", blocked: true, blockers: [{ref: "o/api#16", labels: []}]},
  {n: 16, title: "Cycle B", status: "Backlog", blocked: true, blockers: [{ref: "o/api#15", labels: []}]}]
  | map({updated: "2026-12-09T05:00:00Z", labels: [], run: false, deferred: false, decision: false, human: false, stuck: false,
         blocked: false, notBefore: null, pipelineRed: false} + .))' "$tmp/saved.json" > "$tmp/saved.ch.json"
bash "$scripts/dashboard.sh" --from "$tmp/saved.ch.json" -o "$tmp/ch/index.html" >/dev/null 2>"$tmp/ch.err"; ok $? "--from: the chain build exits 0 ($(cat "$tmp/ch.err"))"
has "$tmp/ch/index.html" 'on another ticket 5 (2 waiting on a ticket that needs you, 2 waiting on an unrefined ticket, 1 waiting on a ticket in a repo not read)'
has "$tmp/ch/index.html" 'waiting on a ticket that needs you (api#10)'
has "$tmp/ch/index.html" 'waiting on a ticket in a repo not read (status unknown) (other#1)'
has "$tmp/ch/index.html" '1 ticket parked behind deferred work: nothing to do until you un-defer it'
has "$tmp/ch/index.html" 'behind deferred work (api#12)'
# A P0 that waits on the user turns Blocked red (optivem/claude-skills#766); a P2 one stays yellow.
mkdir -p "$tmp/p0" "$tmp/p2"
for pr in p0 p2; do
  jq --arg pr "$pr" '.repos[0].issues = [{"n":8,"title":"Rotate","status":"Backlog","updated":"2026-12-09T05:00:00Z","labels":[$pr,"human"],"run":false,"deferred":false,"decision":false,"human":true,"stuck":false,"blocked":false,"notBefore":null,"pipelineRed":false}]' "$tmp/saved.json" > "$tmp/saved.$pr.json"
  bash "$scripts/dashboard.sh" --from "$tmp/saved.$pr.json" -o "$tmp/$pr/index.html" >/dev/null 2>&1; ok $? "--from: $pr build exits 0"
done
has "$tmp/p0/index.html" '<i class="dot red"></i>Blocked'
has "$tmp/p0/index.html" 'P0 waits on you: api#8, run /optivem:fix-pipelines'
has "$tmp/p2/index.html" '<i class="dot yellow"></i>Blocked'; hasnt "$tmp/p2/index.html" 'P0 waits on you'
# The Blocked check's fix names the command that moves the blocked group on (optivem/claude-skills#761): refine when a ticket waits on
# an unrefined one or is stuck; unblock joins them for tickets that wait on you. A ticket that waits only on a Ready one is not Blocked
# (optivem/claude-skills#811): its grey queue line names implement.
mkdir -p "$tmp/bk1" "$tmp/bk2" "$tmp/bk3"
tk='"updated":"2026-12-09T05:00:00Z","labels":[],"run":false,"deferred":false,"decision":false,"human":false,"notBefore":null,"pipelineRed":false'
jq --arg tk "{$tk}" '.repos[0].issues = [{"n":11,"title":"Waits unrefined","status":"Todo","stuck":false,"blocked":true,"blockers":[]}
  + ($tk | fromjson)]' "$tmp/saved.json" > "$tmp/saved.bk1.json"
jq --arg tk "{$tk}" '.repos[0].issues = [{"n":12,"title":"Waits Ready","status":"Todo","stuck":false,"blocked":true,"blockers":[{"ref":"o/api#13","labels":[]}]} + ($tk | fromjson),
  {"n":13,"title":"The Ready blocker","status":"Todo","stuck":false,"blocked":false} + ($tk | fromjson)]' "$tmp/saved.json" > "$tmp/saved.bk2.json"
jq --arg tk "{$tk}" '.repos[0].issues = [{"n":14,"title":"Only stuck","status":"Backlog","stuck":true,"blocked":false} + ($tk | fromjson)]' "$tmp/saved.json" > "$tmp/saved.bk3.json"
for i in 1 2 3; do bash "$scripts/dashboard.sh" --from "$tmp/saved.bk$i.json" -o "$tmp/bk$i/index.html" >/dev/null 2>&1; ok $? "--from: blocked case $i exits 0"; done
has "$tmp/bk1/index.html" '<code>/optivem:refine</code>'; hasnt "$tmp/bk1/index.html" '1 waiting on a Ready'
has "$tmp/bk2/index.html" '<i class="dot green"></i>Blocked</span><span class="one">Nothing blocked'
has "$tmp/bk2/index.html" '1 ticket waiting on the queue (a Ready or In progress ticket): nothing to do <span class="more">· details ▸</span></span><span><code>/optivem:implement</code>'
has "$tmp/bk3/index.html" 'on you 1 (0 decision, 0 human, 0 review, 1 stuck)'
for i in 1 2 3; do sed -n 's#.*Blocked</span>\(.\{0,300\}\).*#\1#p' "$tmp/bk$i/index.html" | grep -o '<code>[^<]*</code>' > "$tmp/bk$i.fix"; done
has "$tmp/bk1.fix" '/optivem:refine'; has "$tmp/bk3.fix" '/optivem:unblock'
hasnt "$tmp/bk1.fix" 'unblock'; hasnt "$tmp/bk2.fix" 'unblock'; hasnt "$tmp/bk3.fix" 'implement'
# Human tickets in two groups (optivem/claude-skills#860): api#20 can be done now, api#21 waits on api#22 (Backlog).
mkdir -p "$tmp/hg"
jq --arg tk "{$tk}" '.repos[0].issues = [({"n":20,"title":"Do it now","status":"Backlog","stuck":false,"blocked":false} + ($tk | fromjson) | .human = true | .labels = ["human"]),
  ({"n":21,"title":"Do it later","status":"Backlog","stuck":false,"blocked":true,"blockers":[{"ref":"o/api#22","labels":[]}]} + ($tk | fromjson) | .human = true | .labels = ["human"]),
  {"n":22,"title":"The blocker","status":"Backlog","stuck":false,"blocked":false} + ($tk | fromjson)]' "$tmp/saved.json" > "$tmp/saved.hg.json"
bash "$scripts/dashboard.sh" --from "$tmp/saved.hg.json" -o "$tmp/hg/index.html" >/dev/null 2>&1; ok $? "--from: human groups exits 0"
has "$tmp/hg/index.html" '<p><b>You can do now</b></p><ul class="t"><li><a href="https://github.com/o/api/issues/20">'
has "$tmp/hg/index.html" '<p><b>Waiting on a blocker</b></p><ul class="t"><li><a href="https://github.com/o/api/issues/21">'
has "$tmp/hg/index.html" 'waiting on api#22'

# Live checks never block (optivem/claude-skills#811): api#16 is a live check (human, live-check): not on you, a grey
# "N live checks to verify" line; api#17 waits only on it: not blocked, not a queue wait. api#18 waits on a Backlog
# ticket (needs refining) and api#19 on a decision ticket (needs you): both Blocked, the queue wait api#21 is not.
mkdir -p "$tmp/lc"
jq --arg tk "{$tk}" '.repos[0].issues = [
  ({"n":16,"title":"Check it live","status":"Backlog","stuck":false,"blocked":false} + ($tk | fromjson) | .human = true | .labels = ["human","live-check"]),
  {"n":17,"title":"After the check","status":"Todo","stuck":false,"blocked":true,"blockers":[{"ref":"o/api#16","labels":["human","live-check"]}]} + ($tk | fromjson),
  {"n":18,"title":"Behind backlog","status":"Backlog","stuck":false,"blocked":true,"blockers":[{"ref":"o/api#20","labels":[]}]} + ($tk | fromjson),
  {"n":19,"title":"Behind decision","status":"Backlog","stuck":false,"blocked":true,"blockers":[{"ref":"o/api#22","labels":["decision"]}]} + ($tk | fromjson),
  {"n":20,"title":"Unrefined","status":"Backlog","stuck":false,"blocked":false} + ($tk | fromjson),
  {"n":21,"title":"Behind ready","status":"Backlog","stuck":false,"blocked":true,"blockers":[{"ref":"o/api#23","labels":[]}]} + ($tk | fromjson),
  {"n":23,"title":"Ready one","status":"Todo","stuck":false,"blocked":false} + ($tk | fromjson)]' "$tmp/saved.json" > "$tmp/saved.lc.json"
bash "$scripts/dashboard.sh" --from "$tmp/saved.lc.json" -o "$tmp/lc/index.html" >/dev/null 2>&1; ok $? "--from: live checks exit 0"
has "$tmp/lc/index.html" '2 tickets: on you 0 (0 decision, 0 human, 0 review, 0 stuck); on another ticket 2 (1 waiting on a ticket that needs you, 1 waiting on an unrefined ticket)'
has "$tmp/lc/index.html" '<i class="gdot"></i>1 live check to verify <span class="more">· details ▸</span></span><span><code>/optivem:unblock</code>'
has "$tmp/lc/index.html" '<i class="gdot"></i>1 ticket waiting on the queue (a Ready or In progress ticket): nothing to do'
has "$tmp/lc/index.html" 'waiting on a ticket that needs you (api#22)'; has "$tmp/lc/index.html" 'waiting on an unrefined ticket (api#20)'
hasnt "$tmp/lc/index.html" '/issues/17"'
[ "$(grep -o '<li><a href="[^"]*/issues/16"' "$tmp/lc/index.html" | grep -c .)" = 1 ]; ok $? "the live check is listed once, on its grey line"
has "$tmp/lc/index.html" '<code>/optivem:unblock</code> · <code>/optivem:refine</code>'
# Flow order (optivem/claude-skills#799): Setup, Watchers, Trunk, Blocked, Stale, Not triaged, Deferred, To refine, Ready to build.
order="$(grep -o '<i class="dot [a-z]*"></i>[A-Za-z ]*' "$tmp/f/index.html" | sed 's/.*<\/i>//' | tr '\n' ',' | tr -d '\r')"
case "$order" in *Setup,Watchers,Trunk,Blocked,Stale,"Not triaged",Deferred,"To refine","Ready to build",*) ok 0 "checks are in flow order";; *) ok 1 "checks are in flow order (got: $order)";; esac
# A stuck ticket that is also a decision is counted once, on you, and never under On another ticket.
mkdir -p "$tmp/once"
jq --arg tk "{$tk}" '.repos[0].issues = [{"n":15,"title":"Stuck decision","status":"Backlog","stuck":true,"decision":true,"blocked":true,"blockers":[]} + ($tk | fromjson)
  | .decision = true]' "$tmp/saved.json" > "$tmp/saved.once.json"
bash "$scripts/dashboard.sh" --from "$tmp/saved.once.json" -o "$tmp/once/index.html" >/dev/null 2>&1; ok $? "--from: stuck decision exits 0"
has "$tmp/once/index.html" '1 ticket: on you 1 (1 decision, 0 human, 0 review, 0 stuck)'
has "$tmp/once/index.html" 'on another ticket 0 ('
[ "$(grep -o '<li><a href="[^"]*/issues/15"' "$tmp/once/index.html" | grep -c .)" = 1 ]; ok $? "the stuck decision is listed once"
# Expanded details use the full row width (optivem/claude-skills#730): the .det panel is never laid out as the 4-column grid.
has "$tmp/f/index.html" '.chk>summary,.chk>div:not(.det){display:grid;'; hasnt "$tmp/f/index.html" '.chk>div{'
has "$tmp/f/index.html" '.det{display:block;'
# Every link opens in a new tab (optivem/claude-skills#731): one <base target="_blank"> in the head, before any link.
has "$tmp/f/index.html" '<base target="_blank">'
[ "$(grep -n '<base target="_blank">' "$tmp/f/index.html" | cut -d: -f1)" -lt "$(grep -n '<a href' "$tmp/f/index.html" | head -1 | cut -d: -f1)" ]; ok $? "the base target comes before the first link"
bash "$scripts/dashboard.sh" --from "$tmp/none.json" -o "$tmp/f2/index.html" >/dev/null 2>"$tmp/f2.err"; [ $? -eq 1 ]; ok $? "--from: a missing data file fails (exit 1)"
rm -f "$STUB/gh.all"
bash "$scripts/dashboard.sh" --from "$out.json" -o "$tmp/g/index.html" >/dev/null 2>"$tmp/g.err"
ok $? "--from the build's own data: exit 0 ($(cat "$tmp/g.err"))"
[ ! -s "$STUB/gh.all" ]; ok $? "--from the build's own data: no gh call"
[ "$(sed 's/ · re-rendered from saved data//' "$tmp/g/index.html")" = "$(cat "$out")" ]; ok $? "--from: the same page as the build, but the footer"

# Phone notification (optivem/claude-skills#679): checks.json is written; red now and not red before notifies once; a stuck-red
# row, yellow and a first build (no previous) send nothing. curl is a stub: it logs the notification posts and answers the
# previous-states fetch from $CURL_CODE.
has "$tmp/site/checks.json" '"Setup":{"s":"red","one":"2 of 2 repos need setup"}'
cat > "$tmp/bin/curl" <<'SH'
#!/usr/bin/env bash
out="" w=false
while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift 2 ;; -w) w=true; shift 2 ;; -H|-d|--max-time) printf '%s %s\n' "$1" "$2" >>"$STUB/curl.log"; shift 2 ;; *) last="$1"; shift ;; esac; done
if $w; then [ "${CURL_CODE:-200}" != 200 ] || cp "$STUB/prev.json" "$out"; printf '%s' "${CURL_CODE:-200}"; exit 0; fi
printf 'POST %s\n' "$last" >>"$STUB/curl.log"; [ "${NTFY_FAIL:-}" != 1 ] || { echo "curl: (22) 500 $last" >&2; exit 22; }
SH
chmod +x "$tmp/bin/curl"
echo '{"Setup":{"s":"red","one":"old"},"Watchers":{"s":"yellow","one":"old"},"Stale":{"s":"red","one":"old"}}' > "$STUB/prev.json"
nt() { # <out dir> <args...>: a build with the ntfy url set
  local d="$1"; shift; : >"$STUB/curl.log"
  OPTIVEM_NTFY_URL=https://ntfy.example/secret-topic bash "$scripts/dashboard.sh" -C "$tmp/ws/api" --repo "$tmp/ws/api" --repo "$tmp/ws/web" -o "$d/index.html" --now 2026-12-10T12:00:00Z "$@" 2>"$tmp/nt.err"
}
nt "$tmp/n1" --previous "$STUB/prev.json" >"$tmp/nt.out"; ok $? "a build with notifications exits 0"
has "$tmp/nt.out" 'notified: Watchers is red'; has "$tmp/nt.out" 'notified: Trunk is red'; hasnt "$tmp/nt.out" 'notified: Setup'
[ "$(grep -c '^POST ' "$STUB/curl.log")" = 2 ]; ok $? "two notifications: Setup stays red, Stale was red before and is green now"
has "$STUB/curl.log" '-H Title: Optivem Flow: Watchers is red'
has "$STUB/curl.log" '-d 1 of 2 watchers failing; 1 red pipeline with no ticket'
has "$STUB/curl.log" 'POST https://ntfy.example/secret-topic'
hasnt "$tmp/nt.err" 'secret-topic'
nt "$tmp/n2" --previous "$tmp/n1/checks.json" >"$tmp/nt.out"; [ "$(grep -c '^POST ' "$STUB/curl.log")" = 0 ]; ok $? "a second build with the same states sends nothing"
nt "$tmp/n3" --previous "$tmp/none.json" >"$tmp/nt.out"; [ "$(grep -c '^POST ' "$STUB/curl.log")" = 0 ]; ok $? "no previous states: nothing sent"
has "$tmp/nt.err" 'no notification sent: no previous states at'
printf '{ "homeRepo": "o/api", "dashboard": { "readList": { "web": ["dep*"] }, "readyLow": 3, "siteUrl": "https://site.example/" } }\n' > "$tmp/ws/api/.claude/optivem.json"
CURL_CODE=404 nt "$tmp/n4" >"$tmp/nt.out"; [ "$(grep -c '^POST ' "$STUB/curl.log")" = 0 ]; ok $? "a first build (previous 404): nothing sent"
has "$tmp/nt.err" 'no previous build to compare with (https://site.example/checks.json: 404)'
nt "$tmp/n5" >"$tmp/nt.out"; [ "$(grep -c '^POST ' "$STUB/curl.log")" = 2 ]; ok $? "the previous states come from dashboard.siteUrl"
has "$STUB/curl.log" 'Optivem Flow: Trunk is red'
NTFY_FAIL=1 nt "$tmp/n6" --previous "$STUB/prev.json" >"$tmp/nt.out"; [ $? -eq 3 ]; ok $? "a notification that fails to send exits 3"
has "$tmp/nt.err" 'could not send the notification for Watchers'; hasnt "$tmp/nt.err" 'secret-topic'
printf '{ "homeRepo": "o/api", "dashboard": { "readList": { "web": ["dep*"] }, "readyLow": 3 } }\n' > "$tmp/ws/api/.claude/optivem.json"
: >"$STUB/curl.log"; bash "$scripts/dashboard.sh" -C "$tmp/ws/api" --repo "$tmp/ws/api" --repo "$tmp/ws/web" -o "$tmp/n7/index.html" --previous "$STUB/prev.json" --now 2026-12-10T12:00:00Z >/dev/null 2>&1
[ ! -s "$STUB/curl.log" ]; ok $? "without OPTIVEM_NTFY_URL nothing is sent"

# A repo that can't be read: on the page and stderr, exit 3, the page still written; the others are still read.
bash "$scripts/dashboard.sh" -C "$tmp/ws/api" --repo "$tmp/ws/api" --repo "$tmp/ws/old" -o "$tmp/e/index.html" --now 2026-12-10T12:00:00Z >/dev/null 2>"$tmp/err2"
[ $? -eq 3 ]; ok $? "exit 3 with a read error"
has "$tmp/e/index.html" 'o/old: could not list the open issues'
has "$tmp/e/index.html" '<b class="bad">read error</b>'
has "$tmp/e/index.html" 'could not be fully read'
has "$tmp/err2" 'o/old: could not list the open issues'
has "$tmp/err2" '1 read errors (above)'

# The read list setting (optivem/claude-skills#721): defaults {} (every active workflow) and readyLow 10; a wrong shape fails.
[ "$(bash "$scripts/config.sh" --get dashboard.readList "$tmp/ws/web" | tr -d '\r ')" = '{}' ]; ok $? "dashboard.readList defaults to {}"
[ "$(bash "$scripts/config.sh" --get dashboard.roundsDays "$tmp/ws/web" | tr -d '\r')" = 7 ]; ok $? "dashboard.roundsDays defaults to 7"
[ "$(bash "$scripts/config.sh" --get dashboard.readyLow "$tmp/ws/web" | tr -d '\r')" = 10 ]; ok $? "dashboard.readyLow defaults to 10"
printf '{ "dashboard": { "readList": ["shop"] } }\n' > "$tmp/bad.json"
! bash "$scripts/config.sh" --validate "$tmp/bad.json" >/dev/null 2>&1; ok $? "the schema refuses a readList that is not an object"
# readList is retired (optivem/claude-skills#791): a setting still in a repo's file is ignored, never a failed build.
mkdir -p "$tmp/ws/web/.claude"; printf '{ "dashboard": { "readList": "x" } }\n' > "$tmp/ws/web/.claude/optivem.json"
bash "$scripts/dashboard.sh" -C "$tmp/ws/web" --repo "$tmp/ws/web" -o "$tmp/b/index.html" >/dev/null 2>"$tmp/err3"
[ $? -ne 1 ]; ok $? "a leftover readList setting is ignored (the page is still written)"
hasnt "$tmp/err3" 'readList'

bash "$scripts/dashboard.sh" --nope >/dev/null 2>&1; [ $? -eq 2 ]; ok $? "exit 2 on a bad argument"

echo "dashboard.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
