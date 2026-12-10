#!/usr/bin/env bash
# Tests for scripts/stage.sh: start / progress / end write ~/.claude/optivem-stage.json, segment prints the running
# stage with its progress, then the last finished run with its age, a stale running stage shows as last, bad input is
# refused, and statusline-command finds an installed copy. Run: bash scripts/tests/stage.test.sh
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
st="$root/scripts/stage.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
file="$HOME/.claude/optivem-stage.json"
pass=0; fail=0
eq() {  # $1 expected, $2 got, $3 what
  if [ "$1" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s: expected [%s], got [%s]\n' "$3" "$1" "$2"; fi
}
seg() { bash "$st" segment | tr -d '\r'; }

eq "" "$(seg)" "segment with no state file is empty"
eq "$file" "$(bash "$st" --file)" "--file"

bash "$st" start refine; eq "optivem: refine" "$(seg)" "start without progress"
bash "$st" progress 3/7; eq "optivem: refine · 3/7 tickets" "$(seg)" "progress"
bash "$st" start implement 0/4; eq "optivem: implement · 0/4 tickets" "$(seg)" "start with progress replaces the stage"
bash "$st" end; eq "optivem: last: implement, just now" "$(seg)" "end shows the last run"
bash "$st" end; eq "optivem: last: implement, just now" "$(seg)" "a second end changes nothing"

# Ages of the last run.
t="$(date -u +%s)"
for c in "7200 2h ago" "600 10 min ago" "259200 3d ago"; do
  echo "{\"last\":{\"stage\":\"triage\",\"ended\":$((t - ${c%% *}))}}" > "$file"
  eq "optivem: last: triage, ${c#* }" "$(seg)" "age ${c%% *}s"
done
# A running stage older than 12 hours died: shown as last.
echo "{\"current\":{\"stage\":\"refine\",\"progress\":\"2/5\",\"started\":$((t - 50000))}}" > "$file"
eq "optivem: last: refine, 13h ago" "$(seg)" "stale running stage"
# A broken file never breaks the status line.
echo 'not json' > "$file"; eq "" "$(seg)" "broken state file"; bash "$st" segment >/dev/null; eq 0 "$?" "segment exit on a broken file"

# unblock counts questions and human tickets (optivem/claude-skills#591)
rm -f "$file"
bash "$st" start unblock 0/5; eq "optivem: unblock · 0/5" "$(seg)" "unblock: questions and human tickets, no 'tickets' word (optivem/claude-skills#591)"
bash "$st" progress 2/5; eq "optivem: unblock · 2/5" "$(seg)" "unblock progress"
bash "$st" end; eq "optivem: last: unblock, just now" "$(seg)" "unblock ended"

# Bad input is refused and writes nothing.
rm -f "$file"
bash "$st" start review 2>/dev/null; eq 2 "$?" "unknown stage"
bash "$st" start refine 3 2>/dev/null; eq 2 "$?" "bad progress"
bash "$st" progress x/y 2>/dev/null; eq 2 "$?" "bad progress value"
bash "$st" bogus 2>/dev/null; eq 2 "$?" "unknown command"
eq "" "$(seg)" "nothing written by refused calls"

# statusline-command finds the copy in the plugin cache, whatever its version.
mkdir -p "$HOME/.claude/plugins/cache/claude-skills/optivem/9.9.9/scripts"
cp "$st" "$HOME/.claude/plugins/cache/claude-skills/optivem/9.9.9/scripts/stage.sh"
bash "$st" start triage
eq "optivem: triage" "$(bash -c "$(bash "$st" statusline-command)" | tr -d '\r')" "statusline-command"

echo "stage: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
