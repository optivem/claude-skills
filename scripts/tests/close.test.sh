#!/usr/bin/env bash
# Tests for scripts/close.sh with `gh` stubbed: comments, then closes with the reason (default completed;
# --reason not_planned); an already closed issue is left alone; a bad reason is usage (exit 2).
# No network. Run: bash scripts/tests/close.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$(cd "$(dirname "$0")" && pwd)/ticket-lock-stub.sh"
pass=0; fail=0
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export HOME="$tmp/home"; mkdir -p "$HOME"

# gh stub: o/r#1 is open (status In progress), o/r#2 closed (Done), o/r#3 closed (In progress); every call is logged.
# Parents (optivem/claude-skills#708): o/r#5 is the last open sub-issue of o/r#6 (open); o/r#8 is a sub-issue of o/r#9,
# which still has o/r#10 open; o/r#11's parent can't be read (HTTP 500); every other issue has no parent (HTTP 404).
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
printf '%s\n' "$*" >> "$STUB_DIR/calls"
case "$*" in *" --jq .visibility")   # a repo is private (#973) unless a vis-<owner>_<repo> file says otherwise
  r="${2#repos/}"; v="$(cat "$STUB_DIR/vis-${r/\//_}" 2>/dev/null || echo private)"
  [ "$v" != fail ] || { echo 'gh: Server Error (HTTP 502)' >&2; exit 1; }
  echo "$v"; exit 0 ;;
esac
f="${@: -1}"
# gh optivem tickets, as the REST calls below
case "$*" in
  "optivem --version") echo "gh-optivem v1.19.0"; exit 0 ;;
  "optivem tickets status "*) t="${4/\#//issues/}"; exec "$0" api -H "X-GitHub-Api-Version: 2026-03-10" "repos/$t" --jq '.status.name // ""' ;;
  "optivem tickets move o/r#50 "*) echo "ERROR: o/r#50 is a story (it has a status: label)" >&2; exit 1 ;;
  "optivem tickets move "*) t="${4/\#//issues/}"; case "$5" in done) s=Done ;; ready) s=Todo ;; *) exit 1 ;; esac
    "$0" api -H "X-GitHub-Api-Version: 2026-03-10" -X PATCH "repos/$t" -f "status=$s" >/dev/null && echo "$4 $s"; exit ;;
  "optivem tickets links "*" --json") t="${4/\#//issues/}"
    if ! p="$("$0" api "repos/$t/parent" --jq . 2>&1)"; then
      case "$p" in *"HTTP 404"*) p=null ;; *) echo "ERROR: read the parent of $4: $p" >&2; exit 1 ;; esac
    fi
    s="$("$0" api --paginate "repos/$t/sub_issues?per_page=100" --jq . 2>/dev/null)" || s='[]'
    jq -nc --argjson p "$p" --argjson s "$s" 'def l: {ref: "\(.repository_url | sub(".*/repos/"; ""))#\(.number)", state, state_reason, title};
      {blocked_by: [], parent: ($p | if . then l else null end), sub_issues: [$s[] | l]}'; exit ;;
esac
case "$*" in
  "api --paginate user/repos?visibility=private&per_page=100 "*) cat "$STUB_DIR/private-repos" ;;   # the public-text check's list
  *"repos/o/r/issues/20/dependencies/blocking --jq "*) jq -r "$f" "$STUB_DIR/blocking.json" ;;
  "api repos/o/other/releases/latest "*) echo v1.4.0 ;;
  *"repos/o/r/issues/"@(2[1-9]|34|37|38|7[0-6])"/dependencies/blocked_by --jq "*) n="$(sed -E 's#.*issues/([0-9]+)/dependencies.*#\1#' <<<"$*")"; jq -r "$f" "$STUB_DIR/blocked-$n.json" ;;
  "api repos/o/r/issues/"@(2[1-9]|34|37|38|7[0-6])) n="${2##*/}"; jq -nc --arg a "$(cat "$STUB_DIR/assignees-$n" 2>/dev/null)" --rawfile b "$STUB_DIR/body-$n" --arg l "$(cat "$STUB_DIR/labels-$n" 2>/dev/null)" '{body: $b, labels: ($l | split(",") | map(select(. != "") | {name: .})), assignees: ($a | split(",") | map(select(. != "") | {login: .}))}' ;;
  "api user "*) echo me ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/"@(2[1-9]|34|37|38|7[0-6])" --jq .status.name // \"\"") n="$(sed -E 's#.*issues/([0-9]+) .*#\1#' <<<"$*")"; cat "$STUB_DIR/status-$n" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 -X PATCH repos/o/r/issues/"@(2[1-9]|34|37|38|7[0-6])" -f status=Todo") echo "{}" ;;
  "api repos/o/r/issues/5/parent --jq "*) echo '{"number":6,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "$f" ;;
  "api repos/o/r/issues/8/parent --jq "*) echo '{"number":9,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "$f" ;;
  "api repos/o/r/issues/11/parent --jq "*) echo 'gh: Server Error (HTTP 500)' >&2; exit 1 ;;
  "api repos/o/r/issues/43/parent --jq "*) echo '{"number":42,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "$f" ;;
  # optivem/claude-skills#1068: #81 and #82 are parents in o/r with sub-issues in other repos.
  "api repos/o/r/issues/80/parent --jq "*) echo '{"number":81,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "$f" ;;
  "api repos/o/secret/issues/5/parent --jq "*) echo '{"number":82,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "$f" ;;
  "api --paginate repos/o/r/issues/"@(81|82)"/sub_issues?per_page=100 --jq "*) jq -r "$f" "$STUB_DIR/subs-$(cut -d/ -f5 <<<"$3").json" ;;
  "api repos/o/r/issues/"@(80|81|82)|"api repos/o/secret/issues/5") echo '{"state":"open"}' ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 "*@(/o/r/issues/8[0-2]|/o/secret/issues/5)" --jq .status.name // \"\"") echo Done ;;
  "api repos/o/"@(r/issues/8[0-2]|secret/issues/5)"/comments -F body=@"*) cp "${4#body=@}" "$STUB_DIR/comment-$(cut -d/ -f5 <<<"$2")"; echo https://x ;;
  "api -X PATCH repos/o/"@(r/issues/8[0-2]|secret/issues/5)" "*) echo closed ;;
  "api repos/o/r/issues/"*"/parent --jq "*) echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
  "api --paginate repos/o/r/issues/6/sub_issues?per_page=100 --jq "*) echo '[{"number":7,"title":"first","state":"closed","state_reason":"completed","repository_url":"https://api.github.com/repos/o/r"},{"number":5,"title":"last","state":"closed","state_reason":"completed","repository_url":"https://api.github.com/repos/o/r"}]' | jq -r "$f" ;;
  "api --paginate repos/o/r/issues/9/sub_issues?per_page=100 --jq "*) echo '[{"number":8,"title":"done","state":"closed","state_reason":"completed","repository_url":"https://api.github.com/repos/o/r"},{"number":10,"title":"open","state":"open","state_reason":null,"repository_url":"https://api.github.com/repos/o/r"}]' | jq -r "$f" ;;
  "api repos/o/r/issues/"@(5|6|8|11|20)) echo '{"state":"open"}' ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/"@(5|6|8|11|20)" --jq .status.name // \"\"") echo "In progress" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 -X PATCH repos/o/r/issues/"@(5|6|8|11|20)" -f status=Done") echo "{}" ;;
  "api repos/o/r/issues/"@(5|6|8|11|20)"/comments -F body=@"*) cp "${4#body=@}" "$STUB_DIR/comment-$(cut -d/ -f5 <<<"$2")"; echo https://x ;;
  "api -X PATCH repos/o/r/issues/"@(5|6|8|11|20)" "*) echo closed ;;
  "api repos/o/r/issues/50") echo '{"state":"open","labels":[{"name":"status: test-review"}]}' ;;
  "api repos/o/r/issues/50/comments -F body=@"*) echo https://x ;;
  "api -X PATCH repos/o/r/issues/50 "*) echo closed ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/50 --jq .status.name // \"\"") echo "In review" ;;
  "api repos/o/r/issues/50/parent --jq "*) echo '{"number":9,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' | jq -r "$f" ;;
  "api repos/o/r/issues/1") echo '{"state":"open"}' ;;
  "api repos/o/r/issues/2") echo '{"state":"closed"}' ;;
  "api repos/o/r/issues/3") echo '{"state":"closed"}' ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/1 --jq .status.name // \"\"") [ -z "${STUB_GET_FAIL:-}" ] || exit 1; echo "In progress" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/2 --jq .status.name // \"\"") echo Done ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/3 --jq .status.name // \"\"") echo "In progress" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 -X PATCH repos/o/r/issues/"[13]" -f status=Done") echo "{}" ;;
  # optivem/claude-skills#904: #40 stuck, #41 an open question, #42 both (parent of nothing); #43's parent #42 is stuck.
  "api repos/o/r/issues/40") echo '{"state":"open","labels":[{"name":"Stuck"}],"body":"## Open questions\n- [x] a?\n"}' ;;
  "api repos/o/r/issues/41") printf '%s\n' '{"state":"open","labels":[],"body":"## Open questions\r\n- [x] a?\r\n- [ ] which way?\r\n\r\n## Steps\r\n- [ ] one\r\n"}' ;;
  "api repos/o/r/issues/42") echo '{"state":"open","labels":[{"name":"stuck"}],"body":"**Open questions**\n- [ ] why?\n"}' ;;
  "api repos/o/r/issues/43") echo '{"state":"open","labels":[],"body":"## Done when\n- [ ] unticked, but no question\n"}' ;;
  "api --paginate repos/o/r/issues/42/sub_issues?per_page=100 --jq "*) echo '[{"number":43,"title":"child","state":"closed","state_reason":"completed","repository_url":"https://api.github.com/repos/o/r"}]' | jq -r "$f" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/"@(4[0-3])" --jq .status.name // \"\"") echo Done ;;
  "api repos/o/r/issues/"@(4[013])"/comments -F body=@"*) echo https://x ;;
  "api -X PATCH repos/o/r/issues/"@(4[013])" "*) echo closed ;;
  "api repos/o/r/issues/1/comments -F body=@"*) echo https://x ;;
  "api -X PATCH repos/o/r/issues/1 "*) echo closed ;;
  # #60-#62: GitHub ties the closing status to the reason (optivem/claude-skills#1089): setting one sets the other.
  "api repos/o/r/issues/"@(6[0-2])) n="${2##*/}"; jq -nc --arg s "$(cat "$STUB_DIR/state-$n")" --arg r "$(cat "$STUB_DIR/reason-$n")" '{state: $s, state_reason: $r}' ;;
  "api repos/o/r/issues/"@(6[0-2])"/comments -F body=@"*) echo https://x ;;
  "api -X PATCH repos/o/r/issues/"@(6[0-2])" -f state=closed -f state_reason="*) n="${4##*/}"; r="${8#state_reason=}"
    echo closed > "$STUB_DIR/state-$n"; echo "$r" > "$STUB_DIR/reason-$n"
    [ -n "${STUB_LAGS:-}" ] && [ ! -f "$STUB_DIR/lagged-$n" ] && { : > "$STUB_DIR/lagged-$n"; exit 0; }   # the first close leaves the status
    case "$r" in not_planned) echo "Not planned" ;; duplicate) echo Duplicate ;; *) echo Done ;; esac > "$STUB_DIR/status-$n" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 -X PATCH repos/o/r/issues/"@(6[0-2])" -f status="*) n="${6##*/}"; t="${8#status=}"
    echo "$t" > "$STUB_DIR/status-$n"; case "$t" in Done) echo completed ;; "Not planned") echo "${STUB_REASON:-not_planned}" ;; *) exit 1 ;; esac > "$STUB_DIR/reason-$n"; echo "{}" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/"@(6[0-2])" --jq "*) n="${4##*/}"
    jq -nr --arg s "$(cat "$STUB_DIR/status-$n")" --arg r "$(cat "$STUB_DIR/reason-$n")" '{state_reason: $r, status: {name: $s}}' | jq -r "$f" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 -X PATCH repos/o/r/issues/"@(1|40|41)" -f status=Not planned") echo "{}" ;;
  "api -H X-GitHub-Api-Version: 2026-03-10 repos/o/r/issues/"@(1|40|41)" --jq "*state_reason*) echo "not_planned Not planned" ;;
  *) echo "gh stub: unexpected: $*" >&2; exit 1 ;;
esac
SH
sed -i '2a shopt -s extglob' "$tmp/bin/gh"
chmod +x "$tmp/bin/gh"
printf 'Done: proof\n' > "$tmp/c.md"

ok() {  # $1 description, $2 condition result
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi
}
run() { rm -f "$STUB_DIR/calls"; out="$(bash "$scripts/close.sh" "$@" 2>"$tmp/err")"; rc=$?; }

case="default reason"
bash "$scripts/ticket-lock.sh" take o/r#1 --run r1 --login me >/dev/null || exit 1
run o/r#1 "$tmp/c.md"
ok "closing releases the ticket's lock (#1084)" "$([ "$(bash "$scripts/ticket-lock.sh" read o/r#1)" = "free o/r#1" ]; echo $?)"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "comment before close" "$(grep -E 'comments|state=closed' "$STUB_DIR/calls" | head -1 | grep -q comments && grep -q 'state=closed' "$STUB_DIR/calls"; echo $?)"
ok "closed as completed" "$(grep -q 'state_reason=completed' "$STUB_DIR/calls"; echo $?)"
ok "prints closed" "$([ "$(head -1 <<<"$out")" = 'closed o/r#1' ]; echo $?)"

case="--commented: a close cut off after its comment posts no second one"
run o/r#1 "$tmp/c.md" --commented
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "closed, no comment" "$(! grep -q comments "$STUB_DIR/calls" && grep -q 'state=closed' "$STUB_DIR/calls"; echo $?)"

case="--reason not_planned"
run o/r#1 "$tmp/c.md" --reason not_planned
ok "exit 0 (got $rc)" "$rc"
ok "closed as not_planned" "$(grep -q 'state_reason=not_planned' "$STUB_DIR/calls"; echo $?)"

case="the close reason asked for is the one that stays (optivem/claude-skills#1089)"
seed() { echo "$2" > "$STUB_DIR/state-$1"; echo "$3" > "$STUB_DIR/reason-$1"; echo "$4" > "$STUB_DIR/status-$1"; rm -f "$STUB_DIR/lagged-$1"; }
is() { [ "$(cat "$STUB_DIR/reason-$1")/$(cat "$STUB_DIR/status-$1")" = "$2" ]; echo $?; }
got() { echo "exit $rc, $(cat "$STUB_DIR/reason-$1")/$(cat "$STUB_DIR/status-$1"): $(cat "$tmp/err")"; }
seed 60 open "" "In progress"; run o/r#60 "$tmp/c.md" --reason not_planned
ok "not_planned: not moved to Done, which makes it completed ($(got 60))" "$([ "$rc" = 0 ] && is 60 "not_planned/Not planned")"
seed 61 open "" "In progress"; run o/r#61 "$tmp/c.md" --reason duplicate
ok "duplicate ($(got 61))" "$([ "$rc" = 0 ] && is 61 duplicate/Duplicate)"
export STUB_LAGS=1
seed 60 open "" "In progress"; run o/r#60 "$tmp/c.md" --reason not_planned
ok "not_planned, the close left the status: set to Not planned ($(got 60))" "$([ "$rc" = 0 ] && is 60 "not_planned/Not planned")"
seed 61 open "" "In progress"; run o/r#61 "$tmp/c.md" --reason duplicate
ok "duplicate, the close left the status ($(got 61))" "$([ "$rc" = 0 ] && is 61 duplicate/Duplicate)"
seed 60 open "" "In progress"; STUB_REASON=completed run o/r#60 "$tmp/c.md" --reason not_planned
ok "a move that changes the reason fails, naming both ($(got 60))" "$([ "$rc" = 1 ] && grep -q "not_planned.*completed" "$tmp/err"; echo $?)"
unset STUB_LAGS
seed 62 closed not_planned "Not planned"; run o/r#62 "$tmp/c.md"
ok "already closed as not planned: stays so ($(got 62))" "$([ "$rc" = 0 ] && is 62 "not_planned/Not planned")"

case="already closed"
run o/r#2 "$tmp/c.md"
ok "exit 0 (got $rc)" "$rc"
ok "no comment, no PATCH" "$(! grep -qE 'comments|PATCH' "$STUB_DIR/calls"; echo $?)"
ok "says so" "$([ "$out" = 'already closed o/r#2' ]; echo $?)"

case="bad reason"
run o/r#1 "$tmp/c.md" --reason wontfix
ok "usage exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
ok "no gh call" "$([ ! -f "$STUB_DIR/calls" ]; echo $?)"

case="the closed ticket's status is set to Done (optivem/claude-skills#355, #259)"
run o/r#1 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "closed first, then the status set" "$(grep -n PATCH "$STUB_DIR/calls" | head -1 | grep -q 'state=closed'; echo $?)"
ok "status set to Done" "$(grep -qF 'PATCH repos/o/r/issues/1 -f status=Done' "$STUB_DIR/calls"; echo $?)"
ok "says moved" "$(grep -q "moved o/r#1 to Done" <<<"$out"; echo $?)"

case="already closed and Done: no write"
run o/r#2 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "no comment or PATCH" "$(! grep -qE 'comments|PATCH' "$STUB_DIR/calls"; echo $?)"

case="already closed with a stale status: a retry sets Done"
run o/r#3 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "no comment, only the status PATCH" "$(! grep -q comments "$STUB_DIR/calls" && grep -qF 'PATCH repos/o/r/issues/3 -f status=Done' "$STUB_DIR/calls"; echo $?)"

case="a story keeps its status, the rest still runs (optivem/claude-skills#898)"
run o/r#50 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "closed, the status left and named" "$(grep -qx 'closed o/r#50' <<<"$out" && grep -q 'left the status of o/r#50 - In review: it is a story (label status: test-review)' <<<"$out"; echo $?)"
ok "no move is tried" "$(! grep -q 'tickets move' "$STUB_DIR/calls"; echo $?)"
ok "its parent is still checked" "$(grep -q 'issues/50/parent' "$STUB_DIR/calls"; echo $?)"

case="the last open sub-issue closed closes its parent (optivem/claude-skills#708)"
run o/r#5 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the parent closed as completed" "$(grep -q 'PATCH repos/o/r/issues/6 -f state=closed -f state_reason=completed' "$STUB_DIR/calls"; echo $?)"
ok "the parent set to Done" "$(grep -qF 'PATCH repos/o/r/issues/6 -f status=Done' "$STUB_DIR/calls"; echo $?)"
ok "says closed parent" "$(grep -qx 'closed parent o/r#6' <<<"$out"; echo $?)"
ok "the parent's comment lists the closed sub-issues" "$(grep -q 'every sub-issue is closed' "$STUB_DIR/comment-6" && grep -qx -- '- o/r#7 first (completed)' "$STUB_DIR/comment-6" && grep -qx -- '- o/r#5 last (completed)' "$STUB_DIR/comment-6"; echo $?)"
ok "the parent's own parent is checked (up the chain)" "$(grep -q 'issues/6/parent' "$STUB_DIR/calls"; echo $?)"

case="a parent with an open sub-issue left stays open"
run o/r#8 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the parent is not closed" "$(! grep -q 'issues/9 -f state=closed' "$STUB_DIR/calls" && ! grep -q 'issues/9/comments' "$STUB_DIR/calls"; echo $?)"
ok "no closed parent line" "$(! grep -q 'parent' <<<"$out"; echo $?)"

case="an unreadable parent fails loud after the close"
run o/r#11 "$tmp/c.md"
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "names the parent read" "$(grep -q 'could not read its parent' "$tmp/err"; echo $?)"

case="status unreadable: fails loud after the close"
STUB_GET_FAIL=1 run o/r#1 "$tmp/c.md"
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "closed anyway" "$(grep -q 'state=closed' "$STUB_DIR/calls"; echo $?)"
ok "message names the problem" "$(grep -q 'could not read its status' "$tmp/err"; echo $?)"

case="--ready-dependents: refined, now-free dependents move to Ready (optivem/claude-skills#737)"
# o/r#20 blocks: #21 (refined, Backlog, no other blocker: ready), #22 (refined, also blocked by o/r#30 in Backlog: left),
# #23 (not refined: left), #24 (also blocked by a spike In progress: left), #25 (also blocked by o/r#32 Ready: a chain,
# ready), #26 (already Ready: left), #27 (blocked by a Ready ticket of a repo outside the run: left). The shared
# blocker-kind rule (optivem/claude-skills#812): #28 (only a live-check blocker: ready), #29 (a stuck Ready blocker: left),
# #34 (itself labelled stuck, no blocker: left, never moved).
mk() { echo "$2" > "$STUB_DIR/status-$1"; printf '%b' "$3" > "$STUB_DIR/body-$1"; printf '%s' "$4" > "$STUB_DIR/blocked-$1.json"; }
dep() { printf '{"number":%s,"state":"open","repository_url":"https://api.github.com/repos/%s","status":{"name":"%s"},"labels":[%s]}' "$1" "$2" "$3" "$4"; }
ref='## Why\nx\n\n## Done when\n- it works\n\n## Open questions\n- [x] a? - Recommended: b\n'
printf '[%s]' "$(for n in 21 22 23 24 25 26 27 28 29 34 37 38 70 71 72 73 74 75 76; do printf '%s{"number":%s,"state":"open","repository_url":"https://api.github.com/repos/o/r"}' "$([ "$n" = 21 ] || echo ,)" "$n"; done)" > "$STUB_DIR/blocking.json"
mk 21 Backlog "$ref" '[]'
mk 22 Backlog "$ref" "[$(dep 30 o/r Backlog '')]"
mk 23 Backlog '## Why\nx\n\n## Open questions\n- [ ] which?\n' '[]'
mk 24 '' "$ref" "[$(dep 31 o/r 'In progress' '{"name":"spike"}')]"
mk 25 Backlog "$ref" "[$(dep 32 o/r Todo '')]"
mk 26 Todo "$ref" '[]'
mk 27 Backlog "$ref" "[$(dep 33 o/other Todo '')]"
mk 28 Backlog "$ref" "[$(dep 35 o/other Backlog '{"name":"human"},{"name":"live-check"}')]"
mk 29 Backlog "$ref" "[$(dep 36 o/r Todo '{"name":"stuck"}')]"
mk 34 Backlog "$ref" '[]'; echo "P2,stuck" > "$STUB_DIR/labels-34"
mk 37 Backlog "$ref"'\nNot before: o/other 1.5.0\n' '[]'
mk 38 Backlog "$ref"'\nNot before: o/other 1.4.0\n' '[]'
# A draft design or mockup holds (optivem/claude-skills#1094); approved ones don't, nor does #21, which has neither.
mk 70 Backlog "$ref"'\n## Design\n\nDesign status: draft\n' '[]'
mk 71 Backlog "$ref"'\n## Mockup\n\nMockup status: draft\n' '[]'
mk 72 Backlog "$ref"'\n## Design\n\nDesign status: approved (2027-01-01)\n\n## Mockup\n\nMockup status: approved (2027-01-01)\n' '[]'
# Waiting for a person (optivem/claude-skills#1103): another person's and a human one stay; your own moves.
mk 73 Backlog "$ref" '[]'; echo "me,bob" > "$STUB_DIR/assignees-73"
mk 74 Backlog "$ref" '[]'; echo "me" > "$STUB_DIR/assignees-74"
mk 75 Backlog "$ref" '[]'; echo "human" > "$STUB_DIR/labels-75"
mk 76 Backlog "$ref"'\nNot for implement: coded in o/r#20; reply after the release\n' '[]'
run o/r#20 "$tmp/c.md" --ready-dependents
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "free and refined: ready" "$(grep -qx 'ready o/r#21' <<<"$out"; echo $?)"
ok "a Backlog blocker left: left, named" "$(grep -qx 'left o/r#22 - blocked by o/r#30' <<<"$out"; echo $?)"
ok "not refined: left" "$(grep -q '^left o/r#23 - not refined' <<<"$out"; echo $?)"
ok "a spike blocker: left" "$(grep -qx 'left o/r#24 - blocked by o/r#31' <<<"$out"; echo $?)"
ok "a chain of a Ready blocker: ready" "$(grep -qx 'ready o/r#25' <<<"$out"; echo $?)"
ok "already Ready: left alone" "$(grep -qx 'left o/r#26 - status Todo' <<<"$out"; echo $?)"
ok "a Ready blocker outside the run's repos: left" "$(grep -qx 'left o/r#27 - blocked by o/other#33' <<<"$out"; echo $?)"
ok "only a live-check blocker: ready" "$(grep -qx 'ready o/r#28' <<<"$out"; echo $?)"
ok "a stuck Ready blocker: left" "$(grep -qx 'left o/r#29 - blocked by o/r#36' <<<"$out"; echo $?)"
ok "a stuck dependent: left, labelled" "$(grep -qx 'left o/r#34 - labelled stuck' <<<"$out"; echo $?)"
ok "a release not yet out: left, and says so (optivem/claude-skills#920)" "$(grep -qx 'left o/r#37 - waiting on release 1.5.0 of o/other' <<<"$out"; echo $?)"
ok "a release already out: ready" "$(grep -qx 'ready o/r#38' <<<"$out"; echo $?)"
ok "a draft design: left, and says so (optivem/claude-skills#1094)" "$(grep -qx 'left o/r#70 - draft design' <<<"$out"; echo $?)"
ok "a draft mockup: left, and says so" "$(grep -qx 'left o/r#71 - draft mockup' <<<"$out"; echo $?)"
ok "an approved design and mockup: ready" "$(grep -qx 'ready o/r#72' <<<"$out"; echo $?)"
ok "assigned to another person: left (optivem/claude-skills#1103)" "$(grep -qx 'left o/r#73 - assigned to bob' <<<"$out"; echo $?)"
ok "assigned to you: ready" "$(grep -qx 'ready o/r#74' <<<"$out"; echo $?)"
ok "a human dependent: left, labelled" "$(grep -qx 'left o/r#75 - labelled human' <<<"$out"; echo $?)"
ok "not for implement: left, and says what it waits for (optivem/claude-skills#1077)" "$(grep -qx 'left o/r#76 - not for implement: coded in o/r#20; reply after the release' <<<"$out"; echo $?)"
ok "only the freed ones are moved" "$([ "$(grep -c 'status=Todo' "$STUB_DIR/calls")" = 6 ] && ! grep -q 'issues/34 -f status=Todo' "$STUB_DIR/calls"; echo $?)"
run o/r#20 "$tmp/c.md" --ready-dependents --scope o/other
ok "--scope o/other: its Ready blocker chains" "$(grep -qx 'ready o/r#27' <<<"$out"; echo $?)"
run o/r#20 "$tmp/c.md"
ok "without --ready-dependents: nothing moved" "$(! grep -q 'status=Todo' "$STUB_DIR/calls" && ! grep -q '^ready ' <<<"$out"; echo $?)"

case="a stuck ticket or an open question is not closed as completed (optivem/claude-skills#904)"
run o/r#40 "$tmp/c.md"
ok "stuck: exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"
ok "names the label" "$(grep -q 'o/r#40 not closed as completed, it has the stuck label' "$tmp/err"; echo $?)"
ok "nothing written" "$(! grep -qE 'comments|PATCH' "$STUB_DIR/calls"; echo $?)"
run o/r#41 "$tmp/c.md"
ok "open question: exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"
ok "names the question" "$(grep -q 'it has an unticked open question: which way?' "$tmp/err" && ! grep -q 'stuck label' "$tmp/err"; echo $?)"
ok "nothing written" "$(! grep -qE 'comments|PATCH' "$STUB_DIR/calls"; echo $?)"
run o/r#42 "$tmp/c.md" --reason completed
ok "both named (got $rc)" "$([ "$rc" -eq 3 ] && grep -q 'the stuck label and an unticked open question: why?' "$tmp/err"; echo $?)"
for n in 40 41; do
  run "o/r#$n" "$tmp/c.md" --reason not_planned
  ok "#$n: --reason not_planned still closes (got $rc: $(cat "$tmp/err"))" "$([ "$rc" -eq 0 ] && grep -q 'state_reason=not_planned' "$STUB_DIR/calls"; echo $?)"
done
run o/r#43 "$tmp/c.md"
ok "an unticked item outside Open questions closes (got $rc: $(cat "$tmp/err"))" "$rc"
ok "a stuck parent is left, named" "$(grep -qx 'left parent o/r#42 - the stuck label and an unticked open question: why?' <<<"$out"; echo $?)"
ok "the parent is not written" "$(! grep -qE 'issues/42/comments|issues/42 -f state' "$STUB_DIR/calls"; echo $?)"

run $'o/r#1\r' "$tmp/c.md"
ok "a ref with a trailing CR is accepted (optivem/claude-skills#882) (got $rc: $(cat "$tmp/err"))" "$rc"

case="a public parent's comment names no private sub-issue (optivem/claude-skills#1068)"
mkdir -p "$HOME/.claude"; cd "$tmp"   # no repo settings but this one
printf '%s\n' '{"namedPrivateRepos":["o/shown"]}' > "$HOME/.claude/optivem.json"
echo public > "$STUB_DIR/vis-o_r"; echo public > "$STUB_DIR/vis-o_pub"; echo fail > "$STUB_DIR/vis-o_broken"
printf 'o/secret\n' > "$STUB_DIR/private-repos"
si() { printf '{"number":%s,"title":"%s","state":"closed","state_reason":"completed","repository_url":"https://api.github.com/repos/%s"}' "$1" "$2" "$3"; }
printf '[%s,%s,%s,%s,%s]' "$(si 1 hidden-title o/secret)" "$(si 2 named o/shown)" "$(si 3 open-source o/pub)" "$(si 4 unread-title o/broken)" "$(si 80 last o/r)" > "$STUB_DIR/subs-81.json"
run o/r#80 "$tmp/c.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the parent closed" "$(grep -qx 'closed parent o/r#81' <<<"$out" && grep -q 'PATCH repos/o/r/issues/81 -f state=closed' "$STUB_DIR/calls"; echo $?)"
ok "no private or unread repo, ref or title" "$(! grep -qE 'secret|broken|hidden-title|unread-title' "$STUB_DIR/comment-81"; echo $?)"
ok "public, named and own sub-issues listed" "$([ "$(grep -cE -- '^- (o/shown#2 named|o/pub#3 open-source|o/r#80 last) ' "$STUB_DIR/comment-81")" = 3 ]; echo $?)"
ok "says how many were left out" "$(grep -qx -- '- and 2 in private repos' "$STUB_DIR/comment-81"; echo $?)"
printf '[%s,%s]' "$(si 3 open-source o/pub)" "$(si 5 hidden-title o/secret)" > "$STUB_DIR/subs-82.json"
run o/secret#5 "$tmp/c.md"
ok "the last one private: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the last one private: the parent closed" "$(grep -qx 'closed parent o/r#82' <<<"$out"; echo $?)"
ok "the last one private: not named" "$(! grep -qE 'secret|hidden-title' "$STUB_DIR/comment-82"; echo $?)"
ok "the last one private: counted" "$(grep -qx -- '- and 1 in a private repo' "$STUB_DIR/comment-82"; echo $?)"

echo "close: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
