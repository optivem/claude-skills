#!/usr/bin/env bash
# Tests for scripts/next-refine.sh (optivem/claude-skills#367) with board.sh and priority.sh stubbed
# (OPTIVEM_BOARD_SH, OPTIVEM_PRIORITY_SH): workable only, priority then oldest, the --top and refineLimit cut, the
# priority fallback on board exit 3/4/5, and a failing script is an error. No network. Run: bash scripts/tests/next-refine.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
tab=$'\t'
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export OPTIVEM_BOARD_SH="$tmp/bin/board.sh" OPTIVEM_PRIORITY_SH="$tmp/bin/priority.sh"

cat > "$OPTIVEM_BOARD_SH" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = -C ] && shift 2
[ -z "${STUB_BOARD_RC:-}" ] || exit "$STUB_BOARD_RC"
echo "$*" > "$STUB_DIR/board.args"
cat "$STUB_DIR/board.jsonl"
SH
cat > "$OPTIVEM_PRIORITY_SH" <<'SH'
#!/usr/bin/env bash
[ -z "${STUB_PRIORITY_RC:-}" ] || exit "$STUB_PRIORITY_RC"
cat "$STUB_DIR/open-list.jsonl"
SH
chmod +x "$OPTIVEM_BOARD_SH" "$OPTIVEM_PRIORITY_SH"

repo="$tmp/repo"; mkdir -p "$repo/.claude"
git -C "$repo" init -q; git -C "$repo" remote add origin https://github.com/o/r.git

# Board order is not the sort order: #1 P2 old, #2 P0 new, #3 P1 not workable, #4 P0 old, #5 none-label P2 newer, #6 P1.
cat > "$STUB_DIR/board.jsonl" <<'J'
{"number":1,"title":"one","priority":"P2","created_at":"2026-01-01T00:00:00Z","ref":"o/r#1","workable":true}
{"number":2,"title":"two","priority":"P0","created_at":"2026-03-01T00:00:00Z","ref":"o/r#2","workable":true}
{"number":3,"title":"three","priority":"P1","created_at":"2026-01-01T00:00:00Z","ref":"o/r#3","workable":false}
{"number":4,"title":"four","priority":"P0","created_at":"2026-02-01T00:00:00Z","ref":"o/r#4","workable":true}
{"number":5,"title":"five","priority":"P2","created_at":"2026-02-01T00:00:00Z","ref":"o/r#5","workable":true}
{"number":6,"title":"six","priority":"P1","created_at":"2026-01-01T00:00:00Z","ref":"o/r#6","workable":true}
J
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":7,"title":"seven","priority":"P1","created_at":"2026-01-01T00:00:00Z","workable":true}
{"number":8,"title":"eight","priority":"P0","created_at":"2026-01-01T00:00:00Z","workable":true}
{"number":9,"title":"nine","priority":"P0","created_at":"2026-01-01T00:00:00Z","workable":false}
J

want() {  # $1 description, $2 expected output (printf %b)
  local exp; exp="$(printf '%b' "$2")"
  if [ "$out" = "$exp" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n--- got\n%s\n--- want\n%s\n' "$1" "$out" "$exp"; fi
}
run() { out="$(bash "$scripts/next-refine.sh" -C "$repo" "$@" 2>"$tmp/err")"; rc=$?; }
rc_is() { if [ "$rc" -eq "$1" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s: exit %s, want %s (%s)\n' "$2" "$rc" "$1" "$(cat "$tmp/err")"; fi; }

all="o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two\no/r#6${tab}P1${tab}six\no/r#1${tab}P2${tab}one\no/r#5${tab}P2${tab}five"
run; rc_is 0 "no limit"; want "workable only, priority then oldest, all" "$all"
grep -qx "list intake --json" "$STUB_DIR/board.args" && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: reads list intake --json (no-status items), got: $(cat "$STUB_DIR/board.args")"; }
run --top 2; rc_is 0 "--top"; want "--top 2 cuts" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two"
echo '{"refineLimit": 3}' > "$repo/.claude/optivem.json"
run; rc_is 0 "refineLimit"; want "refineLimit 3 cuts" "o/r#4${tab}P0${tab}four\no/r#2${tab}P0${tab}two\no/r#6${tab}P1${tab}six"
run --top 1; want "--top overrides refineLimit" "o/r#4${tab}P0${tab}four"
rm "$repo/.claude/optivem.json"
for rcb in 3 4 5; do
  STUB_BOARD_RC=$rcb run; rc_is 0 "board exit $rcb falls back"
  want "board exit $rcb: open-list, ref from the origin" "o/r#8${tab}P0${tab}eight\no/r#7${tab}P1${tab}seven"
done
STUB_BOARD_RC=1 run; rc_is 1 "board error"
STUB_BOARD_RC=4 STUB_PRIORITY_RC=1 run; rc_is 1 "fallback error"
run --top 0; rc_is 2 "--top 0"
run --top x; rc_is 2 "--top x"
: > "$STUB_DIR/board.jsonl"; run; rc_is 0 "empty backlog"; want "empty backlog prints nothing" ""

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
