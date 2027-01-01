#!/usr/bin/env bash
# Tests for scripts/prework.sh --start / --wait (optivem/claude-skills#581): syncs, lists, run log, scope and version
# checks, all stubbed (prework-lib.sh). No network.
# Run: bash scripts/tests/prework-start.test.sh
set -uo pipefail
. "$(dirname "$0")/prework-lib.sh"

# --start / --wait (optivem/claude-skills#581): syncs and lists of every clone in parallel, one result file; a clone's
# lane can start once its own steps are in, while a slower clone still syncs.
export HOME="$tmp/home"; mkdir -p "$HOME"  # no syncCommand from the real settings
for d in fast slow bad; do mkdir -p "$tmp/st/$d" && git -C "$tmp/st/$d" init -q; done
cat > "$tmp/bin/stub-sync.sh" <<'SH'
#!/usr/bin/env bash
case "$1" in *slow) i=0; until [ -z "${SLOW_HOLD:-}" ] || [ -f "$SLOW_HOLD" ] || [ "$i" -ge 1200 ]; do i=$((i + 1)); sleep 0.1; done; sleep 3; echo "slow: up to date" ;; *bad) echo "bad: rebase conflict, aborted" >&2; exit 1 ;; *) echo "${1##*/}: up to date" ;; esac
SH
printf '#!/usr/bin/env bash\necho "o/r#7 Pipeline red: ci"\necho "args: $*"\n' > "$tmp/bin/stub-pbugs.sh"
printf '#!/usr/bin/env bash\necho "{\\"number\\":1,\\"workable\\":true}"\n' > "$tmp/bin/stub-gho.sh"
printf '#!/usr/bin/env bash\n[ "${1:-}" = --check ] || exit 1\nif [ -f "%s/stale" ]; then echo "optivem plugin 1.0.0 is loaded (2.0.0 installed): a newer version is out"; exit 3; fi\n' "$tmp/st" > "$tmp/bin/stub-version.sh"
export OPTIVEM_VERSION_SH="$tmp/bin/stub-version.sh"
export OPTIVEM_SYNC_SH="$tmp/bin/stub-sync.sh" OPTIVEM_PIPELINE_BUGS_SH="$tmp/bin/stub-pbugs.sh" OPTIVEM_GHO_SH="$tmp/bin/stub-gho.sh"
res="$tmp/st/start.jsonl"
# The slow sync is held until the fast clone's --wait has returned, so that check does not depend on the computer's load.
SLOW_HOLD="$tmp/st/release" bash "$scripts/prework.sh" --start "$res" "$tmp/st/fast" "$tmp/st/slow" "$tmp/st/bad" >/dev/null 2>&1 & spid=$!
w="$(bash "$scripts/prework.sh" --wait "$res" "$tmp/st/fast")"; rc=$?
ok "--wait: the fast clone is ready (exit $rc) before the slow one has synced" "$([ "$rc" -eq 0 ] && [ "$(grep -c . <<<"$w")" -eq 3 ] \
  && ! jq -e --arg c "$tmp/st/slow" 'select(.clone == $c and .step == "sync")' "$res" >/dev/null; echo $?)"
touch "$tmp/st/release"
wait "$spid"; rc=$?
ok "--start: exit 1 when one sync failed" "$([ "$rc" -eq 1 ]; echo $?)"
ok "--start: sync and board per clone, one pipelines line, a start and an end line" "$([ "$(grep -c . "$res")" -eq 9 ] && head -1 "$res" | grep -q '"lists":true' && tail -1 "$res" | grep -q '"end"'; echo $?)"
ok "--start: the lists are recorded, one pipelines list for every clone and scope.json (#826)" "$(jq -e --arg c "$tmp/st/slow" 'select(.clone == "*" and .step == "pipelines") | .out | (test("Pipeline red") and test("args: --scope-default --red -C .*fast -C .*slow -C .*bad"))' "$res" >/dev/null \
  && jq -e --arg c "$tmp/st/slow" 'select(.clone == $c and .step == "board") | .rc == 0' "$res" >/dev/null; echo $?)"
w="$(bash "$scripts/prework.sh" --wait "$res" "$tmp/st/bad")"; rc=$?
ok "--wait: a failed sync is exit 1 with its line" "$([ "$rc" -eq 1 ] && grep -q 'rebase conflict' <<<"$w"; echo $?)"
bash "$scripts/prework.sh" --start "$res" --no-lists "$tmp/st/fast" >/dev/null 2>&1; rc=$?
ok "--start --no-lists: only the sync" "$([ "$rc" -eq 0 ] && [ "$(jq -s 'map(select(.clone)) | map(.step)' -c "$res")" = '["sync"]' ]; echo $?)"
# No clone dirs (optivem/claude-skills#862): the current directory's scope (scope.sh: its scope.json's repos), one call.
printf '#!/usr/bin/env bash\nprintf "scope scope.json 3 /x/repos.json\\no/fast %%s\\no/slow %%s\\no/gone %%s\\n" "%s" "%s" "%s"\n' "$tmp/st/fast" "$tmp/st/slow" "$tmp/st/gone" > "$tmp/bin/stub-scope.sh"
OPTIVEM_SCOPE_SH="$tmp/bin/stub-scope.sh" bash "$scripts/prework.sh" --start "$res" --no-lists >/dev/null 2>&1; rc=$?
ok "--start, no clone dirs: the scope.json repos with a clone are synced (got $rc: $(jq -sc 'map(select(.clone)) | map(.clone)' "$res"))" "$([ "$rc" -eq 0 ] && jq -se --arg f "$tmp/st/fast" --arg s "$tmp/st/slow" 'map(select(.step == "sync") | .clone) | sort == ([$f, $s] | sort)' "$res" >/dev/null; echo $?)"
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/bin/stub-scope-bad.sh"
OPTIVEM_SCOPE_SH="$tmp/bin/stub-scope-bad.sh" bash "$scripts/prework.sh" --start "$res" --no-lists >/dev/null 2>"$tmp/err"; rc=$?
ok "--start, no clone dirs, scope unresolved: exit 1 with why" "$([ "$rc" -eq 1 ] && grep -q 'scope.sh failed' "$tmp/err"; echo $?)"
PREWORK_WAIT_TRIES=2 bash "$scripts/prework.sh" --wait "$tmp/st/none.jsonl" "$tmp/st/fast" >/dev/null 2>&1; rc=$?
ok "--wait: a result file that never comes times out, exit 1" "$([ "$rc" -eq 1 ]; echo $?)"

# --run-log (optivem/claude-skills#883): the parallel jobs write their own rows with real start and end times.
rl="$tmp/st/run-log.tsv"
bash "$scripts/prework.sh" --start "$res" --run-log "$rl" "$tmp/st/fast" "$tmp/st/slow" "$tmp/st/bad" >/dev/null 2>&1
ok "--run-log: a start and an end row for each of 3 pulls, 3 boards and the one pipelines list, none lost or mixed" "$([ "$(awk -F'\t' 'NF == 6 && $2 == "start"' "$rl" | wc -l)" -eq 7 ] && [ "$(awk -F'\t' 'NF == 6 && $2 == "end"' "$rl" | wc -l)" -eq 7 ] && [ "$(grep -c . "$rl")" -eq 14 ]; echo $?)"
took="$(awk -F'\t' '$4 == "pull (slow)" { if ($2 == "start") s = $1; else print $1 - s }' "$rl")"
ok "--run-log: the slow sync's row has its real duration (got ${took:-none}s)" "$([ "${took:-0}" -ge 2 ]; echo $?)"
ok "--run-log: a failed sync says so" "$(awk -F'\t' '$2 == "end" && $4 == "pull (bad)" && $5 == "failed, exit 1" { f = 1 } END { exit !f }' "$rl"; echo $?)"
sum="$(bash "$scripts/run-log.sh" --file "$rl" summary --top 7)"
ok "--run-log: the timing line shows pull, pipelines and board (got $sum)" "$(grep -q 'pull (slow) [0-9]' <<<"$sum" && grep -q 'pipelines [0-9]' <<<"$sum" && grep -q 'board (fast) [0-9]' <<<"$sum"; echo $?)"
rm -f "$rl"; bash "$scripts/prework.sh" --start "$res" --run-log "$rl" "$tmp/st/fast" >/dev/null 2>&1
ok "--run-log, one clone: plain pull, board and pipelines rows" "$([ "$(awk -F'\t' '$2 == "end" { print $4 }' "$rl" | sort | paste -sd, -)" = 'board,pipelines,pull' ]; echo $?)"
# An earlier run's log in the same session does not count for the next run's token budget (optivem/claude-skills#1101).
printf '1\tend\to/r#1\tworker\tdone\t5\tagent-old\n' > "$rl"; rm -f "$rl".*
bash "$scripts/prework.sh" --start "$res" --run-log "$rl" "$tmp/st/fast" >/dev/null 2>&1
ok "--run-log: an earlier run's log is moved aside, kept, and not in the new one" "$(! grep -q agent-old "$rl" && [ -s "$rl" ] && [ "$(cat "$rl".[0-9]* | grep -c agent-old)" -eq 1 ]; echo $?)"

# A clone whose scope.json lists repos that were not passed (optivem/claude-skills#883): one warn line, nothing widened.
echo '{}' > "$tmp/st/fast/scope.json"
out="$(OPTIVEM_SCOPE_SH="$tmp/bin/stub-scope.sh" bash "$scripts/prework.sh" --start "$res" --no-lists "$tmp/st/fast" 2>/dev/null)"
ok "--start: a partial scope warns once (got $out)" "$([ "$out" = "warn scope: $tmp/st/fast's scope.json lists 3 repos, 1 given" ]; echo $?)"
ok "--start: the warn is in the clone's --wait lines, and only the given clone is synced" "$(bash "$scripts/prework.sh" --wait "$res" "$tmp/st/fast" | grep -q 'warn scope' && [ "$(jq -sc 'map(select(.step == "sync")) | length' "$res")" = 1 ]; echo $?)"
printf '#!/usr/bin/env bash\nprintf "scope scope.json 2 /x/repos.json\\no/fast %%s\\no/slow %%s\\n" "%s" "%s"\n' "$tmp/st/fast" "$tmp/st/slow" > "$tmp/bin/stub-scope-two.sh"
out="$(OPTIVEM_SCOPE_SH="$tmp/bin/stub-scope-two.sh" bash "$scripts/prework.sh" --start "$res" --no-lists "$tmp/st/fast" "$tmp/st/slow" 2>/dev/null)"
ok "--start: every listed repo passed: no warn (got $out)" "$([ -z "$out" ]; echo $?)"
rm -f "$tmp/st/fast/scope.json"

# A stale plugin copy (optivem/claude-skills#707): version.sh --check exits 3 (a script-started run): its line, exit 3, nothing synced.
touch "$tmp/st/stale"; rm -f "$tmp/st/synced"
printf '#!/usr/bin/env bash\ntouch "%s/st/synced"\n' "$tmp" > "$tmp/bin/stub-sync2.sh"
res2="$tmp/st/stale.jsonl"
out="$(OPTIVEM_SYNC_SH="$tmp/bin/stub-sync2.sh" bash "$scripts/prework.sh" --start "$res2" "$tmp/st/fast" 2>&1)"; rc=$?
ok "--start on a stale copy: exit 3 with the version line (got $rc: $out)" "$([ "$rc" -eq 3 ] && grep -q 'is loaded' <<<"$out"; echo $?)"
ok "--start on a stale copy: nothing synced, only the stale and end lines recorded" "$([ ! -f "$tmp/st/synced" ] && [ "$(jq -sc 'map(.step)' "$res2")" = '["stale","end"]' ]; echo $?)"
bash "$scripts/prework.sh" --wait "$res2" "$tmp/st/fast" >/dev/null 2>&1; rc=$?
ok "--wait on a stale start: exit 1 at once" "$([ "$rc" -eq 1 ]; echo $?)"
rm -f "$tmp/st/stale"
# Interactive (optivem/claude-skills#916): version.sh --check warns with exit 0; the line is printed and the start-up goes on.
printf '#!/usr/bin/env bash\necho "⚠ Warning: optivem plugin 1.0.0 is loaded"\n' > "$tmp/bin/stub-version-warn.sh"
out="$(OPTIVEM_RUN="" OPTIVEM_VERSION_SH="$tmp/bin/stub-version-warn.sh" OPTIVEM_SYNC_SH="$tmp/bin/stub-sync2.sh" bash "$scripts/prework.sh" --start "$res2" --no-lists "$tmp/st/fast" 2>&1)"; rc=$?
ok "--start with a stale warning: printed once, synced, exit 0 (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$(grep -c 'Warning: optivem plugin' <<<"$out")" = 1 ] && [ -f "$tmp/st/synced" ]; echo $?)"
rm -f "$tmp/st/synced"
# The check itself failing is said, never read as current; the start-up goes on.
printf '#!/usr/bin/env bash\necho "optivem: no version in plugin.json" >&2; exit 1\n' > "$tmp/bin/stub-version-fail.sh"
out="$(OPTIVEM_VERSION_SH="$tmp/bin/stub-version-fail.sh" OPTIVEM_SYNC_SH="$tmp/bin/stub-sync2.sh" bash "$scripts/prework.sh" --start "$res2" --no-lists "$tmp/st/fast" 2>&1)"; rc=$?
ok "--start when the version check fails: a warn line with its error, synced, exit 0 (got $rc: $out)" "$([ "$rc" -eq 0 ] && grep -q 'warn plugin: the version check failed.*exit 1.*no version in plugin.json' <<<"$out" && [ -f "$tmp/st/synced" ]; echo $?)"
rm -f "$tmp/st/synced"

# With no stub the sync is gh-optivem.sh's: the syncCommand setting here (its hold and version rules: gh-optivem.test.sh).
mkdir -p "$tmp/st/custom/.claude"; git -C "$tmp/st/custom" init -q; printf '{"syncCommand": "touch %s/st/custom-ran; exit 6"}\n' "$tmp" > "$tmp/st/custom/.claude/optivem.json"
OPTIVEM_SYNC_SH="" bash "$scripts/prework.sh" --start "$tmp/st/custom.jsonl" --no-lists "$tmp/st/custom" >/dev/null 2>&1; rc=$?
ok "--start: the custom syncCommand runs, its exit code is the sync line's rc" "$([ "$rc" -eq 1 ] && [ -f "$tmp/st/custom-ran" ] && [ "$(jq -r 'select(.step == "sync") | .rc' "$tmp/st/custom.jsonl" | tr -d '\r')" = 6 ]; echo $?)"

printf '#!/usr/bin/env bash\nprintf "%%200000s\\n" end\n' > "$tmp/bin/stub-sync-long.sh"
mkdir -p "$tmp/long"; git -C "$tmp/long" init -q
OPTIVEM_SYNC_SH="$tmp/bin/stub-sync-long.sh" bash "$scripts/prework.sh" --start "$tmp/long.res" --no-lists "$tmp/long" >/dev/null 2>"$tmp/err"
ok "a step with 200 KB of output still gets its result line" "$([ "$(jq -r 'select(.step == "sync") | .out | endswith("end")' "$tmp/long.res" | tr -d '\r')" = true ]; echo $?)"

finish
