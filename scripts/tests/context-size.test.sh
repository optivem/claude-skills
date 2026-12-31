#!/usr/bin/env bash
# Tests for context-size.sh (optivem/claude-skills#1022): the caller's own transcript is found by its marker, the size is
# the last request's, past 200000 exits 1, and an unreadable size is unknown. No network.
# Run: bash scripts/tests/context-size.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" OPTIVEM_TRANSCRIPTS="$tmp/transcripts" CLAUDE_CODE_SESSION_ID=s1
dir="$OPTIVEM_TRANSCRIPTS/p/s1/subagents"; mkdir -p "$dir" "$OPTIVEM_TRANSCRIPTS/p/s2/subagents"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
run() { out="$(bash "$scripts/context-size.sh" "$@" 2>/dev/null)"; rc=$?; }
req() { printf '{"type":"assistant","message":{"id":"%s","usage":{"input_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s,"output_tokens":9000}}}\n' "$@"; }
call() { printf '{"type":"assistant","message":{"id":"c","content":[{"type":"tool_use","input":{"command":"bash \\"x/scripts/context-size.sh\\" %s"}}]}}\n' "$1"; }

{ call marker-0001; req m1 900000 0 0; req m2 2 90000 8000; echo '{"type":"assi'; } > "$dir/agent-a1.jsonl"
{ call marker-0002; req m1 1 199999 1; } > "$dir/agent-a2.jsonl"
run marker-0001; ok "the last request's input, cache read and cache creation ($out)" "$([ $rc -eq 0 ] && [[ "$out" == "context: 98002 tokens, within"* ]]; echo $?)"
run marker-0002; ok "past the limit: exit 1 ($out)" "$([ $rc -eq 1 ] && [[ "$out" == "context: 200001 tokens, past"*"hand over" ]]; echo $?)"
{ call marker-0003; req m1 0 200000 0; } > "$dir/agent-a3.jsonl"
run marker-0003; ok "at the limit: within ($out)" "$([ $rc -eq 0 ]; echo $?)"
# Another agent that only read the marker is not the caller.
{ req m1 500000 0 0; echo '{"type":"user","message":{"content":"context-size.sh marker-0001"}}'; } > "$dir/agent-a4.jsonl"
run marker-0001; ok "a marker only read elsewhere is not the caller's ($out)" "$([ $rc -eq 0 ] && [[ "$out" == *98002* ]]; echo $?)"
run marker-none; ok "no such call: unknown, exit 3 ($out)" "$([ $rc -eq 3 ] && [[ "$out" == "context: unknown:"* ]]; echo $?)"
call marker-0005 > "$dir/agent-a5.jsonl"
run marker-0005; ok "no request in the transcript: unknown ($out)" "$([ $rc -eq 3 ] && [[ "$out" == "context: unknown:"* ]]; echo $?)"
{ call marker-0002; req m1 1 1 1; } > "$dir/agent-a6.jsonl"
run marker-0002; ok "two transcripts with the call: unknown ($out)" "$([ $rc -eq 3 ]; echo $?)"
{ call marker-0007; req m1 1 1 1; } > "$OPTIVEM_TRANSCRIPTS/p/s2/subagents/agent-a7.jsonl"
run marker-0007; ok "another session's transcript is not read ($out)" "$([ $rc -eq 3 ]; echo $?)"
OPTIVEM_TRANSCRIPTS="$tmp/none" run marker-0001; ok "no transcripts at all: unknown ($out)" "$([ $rc -eq 3 ]; echo $?)"
run short;  ok "a short marker: exit 2" "$([ $rc -eq 2 ]; echo $?)"
run;        ok "no marker: exit 2" "$([ $rc -eq 2 ]; echo $?)"

echo "context-size: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
