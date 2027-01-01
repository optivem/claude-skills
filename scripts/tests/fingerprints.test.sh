#!/usr/bin/env bash
# Tests for fingerprints.sh (optivem/claude-skills#546, #547) with `gh` stubbed: a ticket whose title, body and comment
# count match the stored fingerprint is unchanged, whatever its labels, assignees or updated_at; a changed title, body
# or comment count is not; record keeps the other skill's section, stores only --numbers and the questions; an
# unreadable variable means nothing is unchanged; a value over 48 KB is not written. No network.
# Run: bash scripts/tests/fingerprints.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin" "$tmp/clone"
git -C "$tmp/clone" init -q && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

# gh stub: $STUB_VAR is the variable's value (empty: 404; "ERR": HTTP 500); writes are logged to $tmp/writes.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"actions/variables/OPTIVEM_FINGERPRINTS"*"--jq"*)
    [ "${STUB_VAR:-}" != ERR ] || { echo "gh: boom (HTTP 500)" >&2; exit 1; }
    [ -n "${STUB_VAR:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    echo "$STUB_VAR" ;;
  *"-X PATCH"*|*"-X POST"*) echo "$args" >> "$TMP_WRITES" ;;
  *) echo "gh stub: unexpected: $args" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"; export TMP_WRITES="$tmp/writes"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
fp() { bash "$scripts/fingerprints.sh" "$@" -C "$tmp/clone" 2>"$tmp/err"; }
nums() { jq -r .number <<<"$1" | tr -d '\r' | tr '\n' ' '; }

cat > "$tmp/list1.jsonl" <<'J'
{"number":1,"title":"one","body":"body one","comments":0,"labels":["P1"],"updated_at":"2026-12-01T00:00:00Z"}
{"number":2,"title":"two","body":"body two","comments":2,"labels":[],"updated_at":"2026-12-01T00:00:00Z"}
{"number":3,"title":"three","body":null,"comments":0,"labels":[],"updated_at":"2026-12-01T00:00:00Z"}
J
# the same tickets later: #1 only relabelled and updated, #2 has a new comment, #3 a new title
cat > "$tmp/list2.jsonl" <<'J'
{"number":1,"title":"one","body":"body one","comments":0,"labels":["P1","status: ready"],"assignees":["x"],"updated_at":"2026-12-09T00:00:00Z"}
{"number":2,"title":"two","body":"body two","comments":3,"labels":[],"updated_at":"2026-12-09T00:00:00Z"}
{"number":3,"title":"three!","body":null,"comments":0,"labels":[],"updated_at":"2026-12-09T00:00:00Z"}
{"number":4,"title":"new","body":"b","comments":0,"labels":[],"updated_at":"2026-12-09T00:00:00Z"}
J

export STUB_VAR=""; : > "$tmp/writes"
out="$(fp record --skill triage --list "$tmp/list1.jsonl" --read 1,2,3 --now 2026-12-08T12:00:00Z)"
ok "record, none yet: POST ($out)" "$(grep -q -- '-X POST' "$tmp/writes" && [ "$out" = recorded=3 ]; echo $?)"
val="$(sed -n 's/.*-f value=//p' "$tmp/writes")"
ok "the stored value has the triage section with the record time and a hash per ticket" "$(jq -e '.triage.at == "2026-12-08T12:00:00Z" and (.triage.f | keys == ["1","2","3"]) and (.triage.f["1"].h | length == 10)' <<<"$val" >/dev/null; echo $?)"

export STUB_VAR="$val"
out="$(fp unchanged --skill triage --list "$tmp/list2.jsonl")"
ok "unchanged: only #1 (labels, assignees, updated_at do not count; a new comment, a new title and a new ticket do) (got: $(nums "$out"))" "$([ "$(nums "$out")" = '1 ' ]; echo $?)"
out="$(fp unchanged --skill refine --list "$tmp/list1.jsonl")"
ok "the other skill has stored nothing: nothing unchanged" "$([ -z "$out" ]; echo $?)"
export STUB_VAR=ERR
out="$(fp unchanged --skill triage --list "$tmp/list1.jsonl")"; rc=$?
ok "unreadable variable: nothing unchanged, exit 0, said on stderr" "$([ -z "$out" ] && [ "$rc" -eq 0 ] && grep -q 'nothing counts as unchanged' "$tmp/err"; echo $?)"
export STUB_VAR="not json"
out="$(fp unchanged --skill triage --list "$tmp/list1.jsonl")"
ok "malformed variable: nothing unchanged" "$([ -z "$out" ]; echo $?)"

# triage (optivem/claude-skills#950): a ticket is stored when the pass read it, or it equals its stored fingerprint;
# a changed or new ticket the pass did not read is stored nothing, so the next pass does not count it as unchanged.
export STUB_VAR="$val"; : > "$tmp/writes"
out="$(fp record --skill triage --list "$tmp/list2.jsonl" --read "#2" --now 2026-12-09T07:00:00Z)"
got="$(sed -n 's/.*-f value=//p' "$tmp/writes")"
ok "triage record: #1 (unchanged) and #2 (read) stored; #3 (changed) and #4 (new), unread, are not ($out)" "$([ "$out" = recorded=2 ] && jq -e '.triage.f | keys == ["1","2"]' <<<"$got" >/dev/null; echo $?)"
: > "$tmp/writes"
out="$(fp record --skill triage --list "$tmp/list2.jsonl" --read "")"
got="$(sed -n 's/.*-f value=//p' "$tmp/writes")"
ok "triage record, nothing read: only the unchanged ticket is kept ($out)" "$([ "$out" = recorded=1 ] && jq -e '.triage.f | keys == ["1"]' <<<"$got" >/dev/null; echo $?)"
: > "$tmp/writes"
fp record --skill triage --list "$tmp/list2.jsonl" >/dev/null; rc=$?
ok "triage record without --read fails and writes nothing ($rc)" "$([ "$rc" -eq 2 ] && [ ! -s "$tmp/writes" ]; echo $?)"
fp record --skill triage --list "$tmp/list2.jsonl" --read "two" >/dev/null; rc=$?
ok "--read that is not numbers fails and writes nothing ($rc)" "$([ "$rc" -eq 2 ] && [ ! -s "$tmp/writes" ]; echo $?)"
fp record --skill triage --list "" --read 1 >/dev/null; rc=$?
ok "an empty --list fails ($rc)" "$([ "$rc" -eq 2 ] && [ ! -s "$tmp/writes" ]; echo $?)"
fp record --skill triage --list "$tmp/nope" --read 1 >/dev/null; rc=$?
ok "a missing --list file fails ($rc)" "$([ "$rc" -eq 2 ] && [ ! -s "$tmp/writes" ]; echo $?)"
echo 'not json' > "$tmp/bad.jsonl"
fp record --skill triage --list "$tmp/bad.jsonl" --read 1 >/dev/null; rc=$?
ok "a malformed list is exit 1, not the not-attached exit 5, and writes nothing ($rc)" "$([ "$rc" -eq 1 ] && [ ! -s "$tmp/writes" ]; echo $?)"

# refine: --numbers and --questions; the triage section is kept
export STUB_VAR="$val"; : > "$tmp/writes"
echo '{"2":[{"s":"later","t":"Which scope?"}],"9":[{"s":"open","t":"x"}]}' > "$tmp/q.json"
out="$(fp record --skill refine --list "$tmp/list1.jsonl" --numbers 2,3 --questions "$tmp/q.json" --now 2026-12-09T08:00:00Z)"
val2="$(sed -n 's/.*-f value=//p' "$tmp/writes")"
ok "refine record: only the numbers given, the question kept with its state, the triage section untouched ($out)" "$(jq -e '(.refine.f | keys == ["2","3"]) and .refine.f["2"].q[0].s == "later" and (.refine.f["3"] | has("q") | not) and (.triage.f | keys == ["1","2","3"])' <<<"$val2" >/dev/null; echo $?)"
export STUB_VAR="$val2"
cat > "$tmp/list3.jsonl" <<'J'
{"number":2,"title":"two","body":"body two","comments":2}
{"number":3,"title":"three","body":null,"comments":0}
J
out="$(fp unchanged --skill refine --list "$tmp/list3.jsonl")"
ok "unchanged for refine returns the stored questions" "$(jq -e -s 'length == 2 and .[0].number == 2 and .[0].questions[0].t == "Which scope?" and (.[1].questions == [])' <<<"$out" >/dev/null; echo $?)"

# An empty --numbers is "none", not "no filter" (optivem/claude-skills#943): refine passes it when every candidate moved to
# ready. Without the flag the whole list is stored (triage's use, tested above).
export STUB_VAR="$val2"; : > "$tmp/writes"
out="$(fp record --skill refine --list "$tmp/list1.jsonl" --numbers "" --now 2026-12-10T08:00:00Z)"
val3="$(sed -n 's/.*-f value=//p' "$tmp/writes")"
ok "refine record with an empty --numbers: nothing stored, recorded=0 ($out)" "$([ "$out" = recorded=0 ] && jq -e '.refine == {at: "2026-12-10T08:00:00Z", f: {}}' <<<"$val3" >/dev/null; echo $?)"
ok "empty --numbers: the triage section stays as it was" "$([ "$(jq -cS .triage <<<"$val3")" = "$(jq -cS .triage <<<"$val2")" ]; echo $?)"
: > "$tmp/writes"
out="$(fp record --skill refine --list "$tmp/list1.jsonl")"
ok "no --numbers: the whole list is stored ($out)" "$([ "$out" = recorded=3 ]; echo $?)"

# --numbers, --keep and --read take numbers separated by commas or spaces; any other entry is named and exits 2, and a
# number the list does not have is said, never a silent recorded=0 (optivem/claude-skills#1056).
export STUB_VAR=""
for sep in "1,2,3" "1 2 3" "#1, #2  3" $'1\n2\r\n3'; do
  : > "$tmp/writes"; out="$(fp record --skill refine --list "$tmp/list1.jsonl" --numbers "$sep")"
  ok "--numbers $(printf %q "$sep"): all three stored ($out)" "$([ "$out" = recorded=3 ]; echo $?)"
done
: > "$tmp/writes"; out="$(fp record --skill triage --list "$tmp/list1.jsonl" --read "1 2 3")"
ok "--read with spaces: all three stored ($out)" "$([ "$out" = recorded=3 ]; echo $?)"
for flag in --numbers --read --keep; do
  : > "$tmp/writes"; fp record --skill refine --list "$tmp/list1.jsonl" "$flag" "1 two 3" >/dev/null; rc=$?
  ok "$flag with an invalid entry: exit 2 naming it, nothing written ($rc)" "$([ "$rc" -eq 2 ] && [ ! -s "$tmp/writes" ] && grep -q -- "$flag: not a ticket number: two" "$tmp/err"; echo $?)"
done
: > "$tmp/writes"; fp record --skill refine --list "$tmp/list1.jsonl" --numbers "1;2" >/dev/null; rc=$?
ok "--numbers with another separator: exit 2 naming it ($rc)" "$([ "$rc" -eq 2 ] && grep -q -- 'not a ticket number: 1;2' "$tmp/err"; echo $?)"
: > "$tmp/writes"; out="$(fp record --skill refine --list "$tmp/list1.jsonl" --numbers "7 8")"; rc=$?
ok "numbers not in the list: exit 0, recorded=0 and they are named ($out, $rc)" "$([ "$rc" -eq 0 ] && [ "$out" = recorded=0 ] && grep -q -- '--numbers: not in the list, so not stored: 7 8$' "$tmp/err"; echo $?)"
: > "$tmp/writes"; out="$(fp record --skill triage --list "$tmp/list1.jsonl" --read "1,9")"
ok "a --read number not in the list is named ($out)" "$(grep -q -- '--read: not in the list, so not stored: 9$' "$tmp/err"; echo $?)"
: > "$tmp/writes"; out="$(fp record --skill refine --list "$tmp/list1.jsonl" --numbers "" )"
ok "empty --numbers: nothing stored, nothing said ($out)" "$([ "$out" = recorded=0 ] && [ ! -s "$tmp/err" ]; echo $?)"

# over the 48 KB limit: not written
: > "$tmp/writes"; export STUB_VAR=""
for i in $(seq 1 2500); do printf '{"number":%d,"title":"t%d","body":"b","comments":0}\n' "$i" "$i"; done > "$tmp/big.jsonl"
out="$(fp record --skill triage --list "$tmp/big.jsonl" --read "$(seq -s, 1 2500)")"
ok "a value over 48 KB is not written ($out)" "$([ ! -s "$tmp/writes" ] && [ "$out" = recorded=none ]; echo $?)"

fp bogus >/dev/null; ok "unknown command exits 2" "$([ $? -eq 2 ]; echo $?)"
fp record --skill nope --list "$tmp/list1.jsonl" >/dev/null; ok "unknown skill exits 2" "$([ $? -eq 2 ]; echo $?)"

# --keep (optivem/claude-skills#1008): a topic not checked again keeps its stored hash and questions
export STUB_VAR='{"refine":{"at":"x","f":{"1":{"h":"old1","q":[{"s":"open","t":"q?"}]},"2":{"h":"old2"},"3":{"h":"old3"},"9":{"h":"gone"}}}}'
: > "$tmp/writes"
out="$(fp record --skill refine --list "$tmp/list1.jsonl" --numbers 2 --keep "1,#2,9")"
kept="$(sed -n 's/.* value=//p' "$tmp/writes")"
ok "--keep: kept as stored; --numbers wins; unnamed and closed ones dropped ($out)" "$(jq -e '.refine.f | keys == ["1","2"] and .["1"].h == "old1" and .["1"].q[0].t == "q?" and .["2"].h != "old2"' <<<"$kept" >/dev/null; echo $?)"
fp record --skill refine --list "$tmp/list1.jsonl" --keep two >/dev/null; ok "--keep not numbers exits 2" "$([ $? -eq 2 ]; echo $?)"

# A busy repo (optivem/claude-skills#845): a store over 32k characters goes to jq as a file, never as an argument, so
# Windows' command-line limit never drops it ("Argument list too long").
export STUB_VAR="$(jq -c -n '{other: {at: "2026-12-01T00:00:00Z", f: ([range(1000; 2300)] | map({key: tostring, value: {h: "0123456789"}}) | from_entries)}}')"
ok "busy repo: the store is over 32k characters" "$([ "${#STUB_VAR}" -gt 32768 ]; echo $?)"
: > "$tmp/writes"
out="$(fp record --skill triage --list "$tmp/list1.jsonl" --read 1,2,3 --now 2026-12-08T12:00:00Z)"
ok "busy repo: record keeps the other skill's big section and adds its own ($out)" "$(grep -q -- '-X PATCH' "$tmp/writes" && [ "$out" = recorded=3 ]; echo $?)"
ok "busy repo: no argument-list error" "$(! grep -q "Argument list too long" "$tmp/err"; echo $?)"
export STUB_VAR="$(jq -c -n --slurpfile l "$tmp/list1.jsonl" '{triage: {at: "x", f: ([range(1000; 2300)] | map({key: tostring, value: {h: "0123456789"}}) | from_entries) + {"1": {h: "zz"}}}}')"
out="$(fp unchanged --skill triage --list "$tmp/list1.jsonl")"
ok "busy repo: unchanged reads the big store: no error, nothing falsely unchanged" "$([ -z "$out" ] && ! grep -q "Argument list too long" "$tmp/err"; echo $?)"

printf 'fingerprints.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
