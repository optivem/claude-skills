#!/usr/bin/env bash
# Tests for scripts/started.sh (optivem/claude-skills#807, #808) with gh-optivem.sh stubbed (OPTIVEM_GHO_SH): the started
# epics (in-flight first), their open sub-issues by kind, the started tickets outside any epic, the not-started epics,
# --refs and --kind, and a failing ticket read. No network. Run: bash scripts/tests/started.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
tab=$'\t'
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export OPTIVEM_GHO_SH="$tmp/bin/gho.sh"
cat > "$OPTIVEM_GHO_SH" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = tickets ] || exit 9; shift
[ "${1:-}" = -C ] && shift 2
[ ! -f "$STUB_DIR/fail" ] || exit 1
case "$1" in
  epics) cat "$STUB_DIR/epics.jsonl" ;;
  list) cat "$STUB_DIR/list-$2.jsonl" 2>/dev/null ;;
esac
SH
chmod +x "$OPTIVEM_GHO_SH"
repo="$tmp/repo"; mkdir -p "$repo"; git -C "$repo" init -q; git -C "$repo" remote add origin https://github.com/o/r.git

cat > "$STUB_DIR/epics.jsonl" <<'J'
{"ref":"o/r#10","title":"started epic","total":4,"closed":1,"ready":1,"in_progress":0,"in_review":0,"blocked":0,"in_flight":false}
{"ref":"o/r#20","title":"flying epic","total":3,"closed":0,"ready":0,"in_progress":1,"in_review":0,"blocked":0,"in_flight":true}
{"ref":"o/r#30","title":"untouched epic","total":2,"closed":0,"ready":2,"in_progress":0,"in_review":0,"blocked":0,"in_flight":false}
J
cat > "$STUB_DIR/list-intake.jsonl" <<'J'
{"number":11,"title":"needs refining","ref":"o/r#11","labels":[],"status":"Backlog","epic":"o/r#10","parent":false}
{"number":12,"title":"needs you","ref":"o/r#12","labels":["human"],"status":"Backlog","epic":"o/r#10","parent":false}
{"number":31,"title":"untouched child","ref":"o/r#31","labels":[],"status":"Backlog","epic":"o/r#30","parent":false}
{"number":40,"title":"new standalone","ref":"o/r#40","labels":[],"status":null,"epic":null,"parent":false}
{"number":10,"title":"started epic","ref":"o/r#10","labels":["epic"],"status":"Backlog","epic":null,"parent":true}
J
cat > "$STUB_DIR/list-ready.jsonl" <<'J'
{"number":13,"title":"ready child","ref":"o/r#13","labels":[],"status":"Todo","epic":"o/r#10","parent":false}
{"number":41,"title":"ready standalone","ref":"o/r#41","labels":[],"status":"Todo","epic":null,"parent":false}
J
cat > "$STUB_DIR/list-inProgress.jsonl" <<'J'
{"number":21,"title":"flying child","ref":"o/r#21","labels":[],"status":"In progress","epic":"o/r#20","parent":false}
{"number":42,"title":"working standalone","ref":"o/r#42","labels":[],"status":"In progress","epic":null,"parent":false}
J
cat > "$STUB_DIR/list-inReview.jsonl" <<'J'
{"number":43,"title":"reviewed standalone","ref":"o/r#43","labels":[],"status":"In review","epic":null,"parent":false}
J

ck() { # <name> <expected> <actual>
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  want: $2"; echo "  got:  $3"; fi
}
full="$(bash "$scripts/started.sh" -C "$repo")"
ck "default view" "epic${tab}o/r#20${tab}0${tab}3${tab}in-flight${tab}flying epic
epic${tab}o/r#10${tab}1${tab}4${tab}-${tab}started epic
ticket${tab}implement${tab}o/r#21${tab}o/r#20${tab}flying child
ticket${tab}refine${tab}o/r#11${tab}o/r#10${tab}needs refining
ticket${tab}unblock${tab}o/r#12${tab}o/r#10${tab}needs you
ticket${tab}implement${tab}o/r#13${tab}o/r#10${tab}ready child
outside${tab}o/r#42${tab}In progress${tab}working standalone
outside${tab}o/r#43${tab}In review${tab}reviewed standalone
notstarted${tab}o/r#30${tab}2${tab}untouched epic" "$full"
ck "--refs" "o/r#21
o/r#11
o/r#12
o/r#13
o/r#42
o/r#43" "$(bash "$scripts/started.sh" -C "$repo" --refs)"
ck "--refs --kind refine" "o/r#11" "$(bash "$scripts/started.sh" -C "$repo" --refs --kind refine)"
ck "--refs --kind implement" "o/r#21
o/r#13
o/r#42" "$(bash "$scripts/started.sh" -C "$repo" --refs --kind implement)"
bash "$scripts/started.sh" -C "$repo" --kind refine >/dev/null 2>&1; ck "--kind needs --refs" 2 $?
bash "$scripts/started.sh" -C "$repo" --refs --kind nope >/dev/null 2>&1; ck "bad kind" 2 $?
# optivem/claude-skills#917: only a human ticket is unblock's; a decision, a deferred or parked one is refine's.
cat >> "$STUB_DIR/list-intake.jsonl" <<'J'
{"number":14,"title":"to decide","ref":"o/r#14","labels":["decision"],"status":"Backlog","epic":"o/r#10","parent":false}
{"number":15,"title":"put off","ref":"o/r#15","labels":["deferred"],"status":"Backlog","epic":"o/r#10","parent":false}
{"number":16,"title":"parked","ref":"o/r#16","labels":["parked"],"status":"Todo","epic":"o/r#10","parent":false}
{"number":17,"title":"yours, put off","ref":"o/r#17","labels":["human","deferred"],"status":"Backlog","epic":"o/r#10","parent":false}
J
ck "--kind unblock: human only" "o/r#12
o/r#17" "$(bash "$scripts/started.sh" -C "$repo" --refs --kind unblock)"
ck "--kind refine: decision, deferred and parked too" "o/r#11
o/r#14
o/r#15
o/r#16" "$(bash "$scripts/started.sh" -C "$repo" --refs --kind refine)"
ck "--kind implement: unchanged" "o/r#21
o/r#13
o/r#42" "$(bash "$scripts/started.sh" -C "$repo" --refs --kind implement)"

# optivem/claude-skills#960: a sub-issue waiting for its reporter is in no list, and does not start its epic.
mkdir -p "$tmp/bin"; cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *labels=pending-verification*) echo https://api.github.com/repos/o/r/issues/30 ;; *) exit 1 ;; esac
SH
chmod +x "$tmp/bin/gh"
cp "$STUB_DIR/epics.jsonl" "$STUB_DIR/epics.keep"
sed -i '/"o\/r#30"/s/"in_review":0/"in_review":1/' "$STUB_DIR/epics.jsonl"
out="$(PATH="$tmp/bin:$PATH" bash "$scripts/started.sh" -C "$repo")"
ck "an epic whose only sub-issue in review waits for its reporter is not started" "notstarted${tab}o/r#30${tab}2${tab}untouched epic" "$(grep "o/r#30${tab}" <<<"$out")"
mv "$STUB_DIR/epics.keep" "$STUB_DIR/epics.jsonl"

: > "$STUB_DIR/epics.jsonl"; : > "$STUB_DIR/list-inProgress.jsonl"; : > "$STUB_DIR/list-inReview.jsonl"
ck "no epics, no started ticket: no refs" "" "$(bash "$scripts/started.sh" -C "$repo" --refs)"
touch "$STUB_DIR/fail"; bash "$scripts/started.sh" -C "$repo" >/dev/null 2>&1; ck "a ticket read failing: exit 1" 1 $?
echo "started: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
