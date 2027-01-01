#!/usr/bin/env bash
# Tests for scripts/gate.sh (optivem/claude-skills#491) with gh-optivem.sh, priority.sh, next-refine.sh and triage-set.sh
# stubbed (OPTIVEM_*_SH): exit 0 on work, 1 on none, 3 on any error (never read as "no work"), 2 on bad arguments.
# No network. Run: bash scripts/tests/gate.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export OPTIVEM_GHO_SH="$tmp/bin/gho.sh" OPTIVEM_PRIORITY_SH="$tmp/bin/priority.sh" \
  OPTIVEM_NEXT_REFINE_SH="$tmp/bin/next-refine.sh" OPTIVEM_TRIAGE_SET_SH="$tmp/bin/triage-set.sh"

cat > "$OPTIVEM_GHO_SH" <<'SH'
#!/usr/bin/env bash
[ -z "${STUB_BOARD_RC:-}" ] || exit "$STUB_BOARD_RC"
cat "$STUB_DIR/ready.jsonl"
SH
cat > "$OPTIVEM_PRIORITY_SH" <<'SH'
#!/usr/bin/env bash
[ -z "${STUB_PRIORITY_RC:-}" ] || exit "$STUB_PRIORITY_RC"
cat "$STUB_DIR/open-list.jsonl"
SH
cat > "$OPTIVEM_NEXT_REFINE_SH" <<'SH'
#!/usr/bin/env bash
echo "$*" > "$STUB_DIR/next-refine.args"
[ -z "${STUB_REFINE_ERR:-}" ] || echo "$STUB_REFINE_ERR" >&2
[ -z "${STUB_REFINE_RC:-}" ] || exit "$STUB_REFINE_RC"
printf '%b' "${STUB_REFINE_OUT:-}"
SH
cat > "$OPTIVEM_TRIAGE_SET_SH" <<'SH'
#!/usr/bin/env bash
[ -z "${STUB_TRIAGE_RC:-}" ] || exit "$STUB_TRIAGE_RC"
printf '%b' "$STUB_ANCHOR"
SH
chmod +x "$tmp/bin/"*.sh
repo="$tmp/repo"; mkdir -p "$repo"; git -C "$repo" init -q; git -C "$repo" remote add origin https://github.com/o/r.git

run() { out="$(bash "$scripts/gate.sh" "$@" 2>"$tmp/err")"; rc=$?; }
rc_is() { if [ "$rc" -eq "$1" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s: exit %s, want %s (out: %s, err: %s)\n' "$2" "$rc" "$1" "$out" "$(cat "$tmp/err")"; fi; }

# implement
echo '{"number":1,"workable":false}' > "$STUB_DIR/ready.jsonl"
run implement -C "$repo"; rc_is 1 "implement: no workable ready ticket"
echo '{"number":2,"workable":true}' >> "$STUB_DIR/ready.jsonl"
run implement -C "$repo"; rc_is 0 "implement: a workable ready ticket"
run implement -C "$repo" --skip "o/r#9 o/r#7"; rc_is 0 "implement --skip: a ticket not skipped still counts"
echo '{"number":2,"ref":"o/r#2","workable":true}' > "$STUB_DIR/ready.jsonl"
run implement -C "$repo" --skip "o/r#2"; rc_is 1 "implement --skip: the only workable ticket was skipped by ref"
echo '{"number":3,"workable":true}' > "$STUB_DIR/ready.jsonl"
run implement -C "$repo" --skip "o/r#3"; rc_is 1 "implement --skip: the only workable ticket skipped by number"
STUB_BOARD_RC=5 run implement -C "$repo"; rc_is 3 "implement: unreachable board is an error"
STUB_BOARD_RC=1 run implement -C "$repo"; rc_is 3 "implement: board error"

# implement --round: what a round would take (pick.sh --check, optivem/claude-skills#1085)
cat > "$tmp/bin/pick.sh" <<'SH'
#!/usr/bin/env bash
printf '%b' "$STUB_PICK_OUT"; exit "$STUB_PICK_RC"
SH
export OPTIVEM_PICK_SH="$tmp/bin/pick.sh"
STUB_PICK_OUT='pick\to/r#4\n' STUB_PICK_RC=0 run implement -C "$repo" --round; rc_is 0 "implement --round: a ticket to take"
STUB_PICK_OUT='none\tevery ready ticket waits\n' STUB_PICK_RC=1 run implement -C "$repo" --round; rc_is 1 "implement --round: every ticket waits"
STUB_PICK_OUT='' STUB_PICK_RC=3 run implement -C "$repo" --round; rc_is 3 "implement --round: an error is never no work"
# --round and implement.waitingLimit (optivem/claude-skills#1112): over it no session starts
export OPTIVEM_WAITING_LIMIT_SH="$tmp/bin/waiting-limit.sh"
printf '#!/usr/bin/env bash\nprintf "%%b" "$STUB_LIMIT_OUT"; exit "$STUB_LIMIT_RC"\n' > "$OPTIVEM_WAITING_LIMIT_SH"
export STUB_PICK_OUT='pick\to/r#4\n' STUB_PICK_RC=0
STUB_LIMIT_OUT='over\to/r: no new ticket, 3 tickets wait\n' STUB_LIMIT_RC=1 run implement -C "$repo" --round; rc_is 1 "implement --round: over the waiting limit"
case "$out" in "no work: o/r: no new ticket, 3 tickets wait") pass=$((pass + 1)) ;; *) fail=$((fail + 1)); echo "FAIL: over the waiting limit, said why: $out" ;; esac
STUB_LIMIT_OUT='ok\to/r: 1 waiting\n' STUB_LIMIT_RC=0 run implement -C "$repo" --round; rc_is 0 "implement --round: below the waiting limit"
STUB_LIMIT_OUT='unread\to/r: could not be counted\n' STUB_LIMIT_RC=3 run implement -C "$repo" --round; rc_is 0 "implement --round: a count that can't be read goes on"
if grep -q 'could not be counted' "$tmp/err"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: an unread count is said"; fi
STUB_LIMIT_OUT='' STUB_LIMIT_RC=2 run implement -C "$repo" --round; rc_is 3 "implement --round: a bad waitingLimit is an error"
unset OPTIVEM_WAITING_LIMIT_SH STUB_PICK_OUT STUB_PICK_RC

# refine
STUB_REFINE_OUT='o/r#4\tP0\tfour\n' run refine -C "$repo"; rc_is 0 "refine: a ticket to refine"
grep -q -- "--to-target" "$STUB_DIR/next-refine.args" && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: refine asks next-refine.sh --to-target"; }
STUB_REFINE_ERR='ready queue full (5 of 5)' run refine -C "$repo"; rc_is 1 "refine: full queue"
grep -q "ready queue full" <<<"$out" && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: refine says the queue is full, got: $out"; }
run refine -C "$repo"; rc_is 1 "refine: empty backlog"
STUB_REFINE_RC=1 run refine -C "$repo"; rc_is 3 "refine: next-refine error"

# triage
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":5,"labels":["P1"],"created_at":"2026-01-01T00:00:00Z","outside":false}
{"number":6,"labels":[],"created_at":"2026-01-01T00:00:00Z","outside":true}
J
STUB_ANCHOR='mode=full\nanchor=full pass\n' run triage -C "$repo"; rc_is 0 "triage: full pass due"
export STUB_ANCHOR='mode=incremental\nanchor=last triage pass\nsince=2026-06-01T00:00:00Z\n'
run triage -C "$repo"; rc_is 1 "triage: all prioritised, nothing new (an outside one doesn't count)"
echo '{"number":7,"labels":["bug"],"created_at":"2026-01-01T00:00:00Z","outside":false}' >> "$STUB_DIR/open-list.jsonl"
run triage -C "$repo"; rc_is 0 "triage: an issue with no priority"
sed -i '$d' "$STUB_DIR/open-list.jsonl"
echo '{"number":8,"labels":["P2"],"created_at":"2026-07-01T00:00:00Z","outside":false}' >> "$STUB_DIR/open-list.jsonl"
run triage -C "$repo"; rc_is 0 "triage: an issue opened since the last pass"
STUB_TRIAGE_RC=5 run triage -C "$repo"; rc_is 3 "triage: triage-set error"

# units (optivem/claude-skills#580): gateUnits maps path globs to commands
run units -C "$repo" src/a.cs; rc_is 0 "units: no gateUnits"
grep -qx "full gateUnits is empty" <<<"$out" && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: units with no gateUnits is the full gate, got: $out"; }
mkdir -p "$repo/.claude"
cat > "$repo/.claude/optivem.json" <<'J'
{ "gateUnits": [
  { "paths": ["dotnet/**"], "command": "dotnet test" },
  { "paths": ["ui/**", "**/*.ts"], "command": "npm test" },
  { "paths": ["dotnet/Shared/**"], "command": "dotnet build Shared" } ] }
J
run units -C "$repo" dotnet/Api/A.cs; rc_is 0 "units: one mapped file"
[ "$out" = "unit dotnet test" ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: units runs only the dotnet unit, got: $out"; }
run units -C "$repo" ./dotnet/Shared/S.cs lib/x.ts dotnet/B.cs; rc_is 0 "units: several units"
[ "$out" = "$(printf 'unit dotnet test\nunit npm test\nunit dotnet build Shared')" ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: units lists each matched unit once, in settings order, got: $out"; }
run units -C "$repo" top.ts; rc_is 0 "units: ** matches the top level"
[ "$out" = "unit npm test" ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: **/*.ts matches top.ts, got: $out"; }
run units -C "$repo" dotnet/A.cs README.md; rc_is 0 "units: an unmapped file"
grep -qx "full README.md matches no gateUnits entry" <<<"$out" && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: an unmapped file falls back to the full gate, got: $out"; }
echo '{ "gateUnits": [ { "paths": ["x/**"] } ] }' > "$repo/.claude/optivem.json"
run units -C "$repo" x/a; rc_is 3 "units: an entry without a command is an error"
rm -rf "$repo/.claude"
run units -C "$repo"; rc_is 2 "units: no files"
run units -C "$repo" --skip 1 a; rc_is 2 "units: --skip is implement only"
run implement -C "$repo" a.cs; rc_is 2 "implement takes no files"

# arguments
run; rc_is 2 "no loop"
run deploy -C "$repo"; rc_is 2 "unknown loop"
run implement -C; rc_is 2 "-C without a dir"
run implement -C "$tmp/nope"; rc_is 3 "missing clone"

# --refs: which tickets wait (optivem/claude-skills#1083)
refs_are() { if [ "$(sed -n 's/^refs: //p' <<<"$out")" = "$1" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (out: %s)\n' "$2" "$out"; fi; }
cat > "$STUB_DIR/open-list.jsonl" <<'J'
{"number":5,"labels":["P1"],"created_at":"2026-01-01T00:00:00Z","outside":false}
{"number":8,"labels":[],"created_at":"2026-01-01T00:00:00Z","outside":false}
{"number":9,"labels":[],"created_at":"2026-01-01T00:00:00Z","outside":true}
J
STUB_ANCHOR='mode=incremental\nsince=2026-06-01T00:00:00Z\n' run triage -C "$repo" --refs; refs_are "#8" "triage --refs names the waiting issues"
STUB_ANCHOR='mode=full\n' run triage -C "$repo" --refs; refs_are "#5 #8" "triage --refs names the issues of a full pass"
STUB_REFINE_OUT='o/r#4\tP0\tfour\no/r#6\tP1\tsix\n' run refine -C "$repo" --refs; refs_are "o/r#4 o/r#6" "refine --refs names the tickets"
run implement -C "$repo" --refs; rc_is 2 "implement --refs is refused"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
