#!/usr/bin/env bash
# Tests for scripts/sonar-untracked.sh (optivem/claude-skills#604): a finding counts as tracked when its key, or its
# `<rule> <path>:<line>` (or `<rule> <path>` when the line moved), appears in an open SonarCloud ticket's body.
# No network. Run: bash scripts/tests/sonar-untracked.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
cat > "$tmp/bodies.md" <<'B'
## Findings
AAA-1 MAJOR java:S1192 src/A.java:10 Define a constant
AAA-2 MINOR java:S1118 src/B.java:5 Add a private constructor
B
cat > "$tmp/findings.jsonl" <<'F'
{"key":"AAA-1","rule":"java:S1192","component":"proj:src/A.java","line":10}
{"key":"NEW-2","rule":"java:S1192","component":"proj:src/A.java","line":10}
{"key":"NEW-3","rule":"java:S1118","component":"proj:src/B.java","line":99}
{"key":"NEW-4","rule":"java:S1118","component":"proj:src/B.java.bak","line":5}
{"key":"NEW-5","rule":"java:S3776","component":"proj:src/A.java","line":10}
F
# the keys of the findings on stdin, one line, without carriage returns (jq on Windows prints CRLF)
keys() { jq -r .key | tr -d '\r' | tr '\n' ' '; }
check() { if [ "$out" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (got: %s)\n' "$1" "$out"; fi; }
out="$(bash "$scripts/sonar-untracked.sh" --bodies "$tmp/bodies.md" < "$tmp/findings.jsonl" | keys)"
check "only the genuinely new findings are untracked (key, rule+path:line and rule+path match; other rule or path do not)" "NEW-4 NEW-5 "
out="$(bash "$scripts/sonar-untracked.sh" --bodies /dev/null < "$tmp/findings.jsonl" | keys)"
check "no tickets: everything is untracked" "AAA-1 NEW-2 NEW-3 NEW-4 NEW-5 "
out="$(jq -s . "$tmp/findings.jsonl" | bash "$scripts/sonar-untracked.sh" --bodies "$tmp/bodies.md" | keys)"
check "a JSON array on stdin works too" "NEW-4 NEW-5 "
bash "$scripts/sonar-untracked.sh" </dev/null >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && pass=$((pass + 1)) || { fail=$((fail + 1)); echo "FAIL: no --bodies: exit $rc, want 2"; }
echo "sonar-untracked: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
