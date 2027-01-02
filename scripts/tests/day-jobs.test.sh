#!/usr/bin/env bash
# Tests for scripts/day.sh: the jobs side by side, and several repos
# (the other cases: day.test.sh). Run: bash scripts/tests/day-jobs.test.sh
# Covers: scripts/day.sh scripts/morning.sh scripts/loop-lock.sh
# Also named, so that run.sh selects this part for them: gate.sh, topics.sh.
set -uo pipefail
. "$(dirname "$0")/day-lib.sh"

# The autonomous window runs the jobs side by side; one failing does not stop the others.
reset; STUB_FAIL="/optivem:triage --unattended" STUB_SLEEPS=12 watch --jobs triage,implement
ok "a failed job makes the window exit non-zero" '[ "$rc" = 1 ] && grep -q "1 with an error" <<<"$out"'
ok "the window says the version and the stale warning once" '[ "$(grep -c "optivem plugin: installed" <<<"$out")" = 1 ] && [ "$(grep -c "warning: installed .* is older" <<<"$out")" = 1 ]'
ok "a round sees no window variable" '[ -f "$STUB_DIR/leak" ] && [ ! -s "$STUB_DIR/leak" ]'
ok "both jobs ran, prefixed" '[ "$rc" = 1 ] && grep -q "^\[triage\] .*round 1 failed" <<<"$out" && grep -q "^\[implement\] .*cycle 1" <<<"$out"'
ok "each ends and says so" 'grep -q "^\[triage\] the triage job ended (exit 1)" <<<"$out" && grep -q "the implement job ended (exit 0)" <<<"$out"'
ok "the locks are released" '[ ! -f "$HOME/.claude/optivem-day/window.pid" ] && [ -z "$(ls "$repo/.git"/optivem-loop-*.pid 2>/dev/null)" ]'

# --after-release and --tracking reach the implement job, and are refused without one.
reset; STUB_SLEEPS=1 watch --jobs implement --after-release --tracking o/r#5 o/r#7
ok "--after-release waits in the implement job" '[ "$rc" = 0 ] && grep -q -- "--wait" "$STUB_DIR/not-before"'
ok "--tracking reaches the implement job" 'grep -q "repos/o/r/issues/5/comments" "$STUB_DIR/gh"'
for opt in "--after-release" "--tracking o/r#5"; do
  reset; watch --jobs triage,prepare $opt
  ok "$opt refused without implement" '[ "$rc" = 2 ] && grep -q "implement job only" <<<"$out" && [ ! -f "$STUB_DIR/rounds" ]'
done

# Several repos (optivem/claude-skills#1121): --repo, else scope.json, else the current repo. In their own workspace root.
ws="$tmp/ws"
for n in alpha beta home; do
  mkdir -p "$ws/$n/.claude"; git -C "$ws/$n" init -q
  git -C "$ws/$n" remote add origin "https://github.com/o/$n.git"
  cp "$repo/.claude/optivem.json" "$ws/$n/.claude/"
done
multi() { out="$(bash "$scripts/morning.sh" -C "$ws/home" --watch --log-dir "$tmp/logs" "$@" 2>&1)"; rc=$?; }
rounds() { tr '\n' '|' < "$STUB_DIR/rounds"; }

reset; STUB_SLEEPS=1 multi --jobs triage
ok "no scope.json: the current repo, no --repo in the round" '[ "$rc" = 0 ] && grep -q "window for o/home (from the current repo)" <<<"$out" && [ "$(rounds)" = "/optivem:triage --unattended|" ]'
echo '{"repos": ["alpha", "beta"]}' > "$ws/home/scope.json"
reset; STUB_SLEEPS=1 multi --jobs triage
ok "scope.json over the current repo, worked in turn" '[ "$rc" = 0 ] && grep -q "window for o/alpha, o/beta (from .*scope.json)" <<<"$out" && [ "$(rounds)" = "/optivem:triage --unattended --repo o/alpha|/optivem:triage --unattended --repo o/beta|" ]'
reset; STUB_SLEEPS=1 multi --jobs triage --repo beta
ok "--repo wins over scope.json" '[ "$rc" = 0 ] && grep -q "window for o/beta (from --repo)" <<<"$out" && [ "$(rounds)" = "/optivem:triage --unattended --repo o/beta|" ]'
for job in triage implement; do
  reset; p="/optivem:$job --unattended"; [ "$job" = triage ] || p="/optivem:implement"
  STUB_FAIL="$p --repo o/alpha" STUB_SLEEPS=6 multi --jobs "$job"
  ok "$job: one repo fails, the other goes on" '[ "$rc" = 1 ] && grep -q "o/alpha: .* failed.*skipped until its next turn" <<<"$out" && grep -qx -- "$p --repo o/beta" "$STUB_DIR/rounds" && [ "$(grep -c "repo o/alpha" "$STUB_DIR/rounds")" -ge 2 ] && grep -q "still failing at the end: o/alpha" <<<"$out"'
  ok "$job: the failure is pushed once" '[ "$(grep -c "o/alpha" "$STUB_DIR/push")" = 1 ]'
done
rm -f "$ws"/*/.git/optivem-announced-questions
reset; STUB_SLEEPS=1 multi --jobs prepare
ok "prepare: each repo remembers its own announced questions" '[ "$rc" = 0 ] && [ -s "$ws/alpha/.git/optivem-announced-questions" ] && [ -s "$ws/beta/.git/optivem-announced-questions" ]'
ok "no lock left in any repo" '[ -z "$(ls "$ws"/*/.git/optivem-loop-*.pid 2>/dev/null)" ] && [ ! -f "$HOME/.claude/optivem-day/window.repos" ]'
reset; echo '{"dailyBudgetUsd": 2, "watchWaitMinutes": 1, "remoteControl": false}' > "$ws/home/.claude/optivem.json"
multi --jobs triage
ok "the daily cap counts the repos together" '[ "$(grep -c . "$STUB_DIR/rounds")" = 2 ] && grep -q "spent 2.00 of 2 USD" <<<"$out"'
cp "$repo/.claude/optivem.json" "$ws/home/.claude/"
reset; day start -C "$ws/home" --repo alpha,beta
ok "start shows the repos and passes --repo to the window" '[ "$rc" = 0 ] && grep -q "works o/alpha, o/beta (from --repo)" <<<"$out" && grep -q "day.sh run --repo alpha,beta --hold" "$STUB_DIR/wt"'
reset; day start -C "$ws/home" --repo nosuch
ok "an unknown --repo opens nothing" '[ "$rc" = 1 ] && [ ! -f "$STUB_DIR/wt" ]'
reset; echo "$$" > "$HOME/.claude/optivem-day/window.pid"; echo "o/alpha, o/beta" > "$HOME/.claude/optivem-day/window.repos"
day start -C "$ws/home"; ok "a second start names what is covered" '[ "$rc" = 1 ] && grep -q "covers o/alpha, o/beta" <<<"$out"'
multi --jobs triage; ok "a second window names what is covered" '[ "$rc" = 1 ] && grep -q "covers o/alpha, o/beta" <<<"$out" && [ ! -f "$STUB_DIR/rounds" ]'
rm -f "${HOME:?}/.claude/optivem-day/window.pid" "${HOME:?}/.claude/optivem-day/window.repos"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
