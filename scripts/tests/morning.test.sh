#!/usr/bin/env bash
# Tests for the stop notice of scripts/morning.sh (optivem/claude-skills#134) with stubbed `claude` and `gh` on PATH:
# a stop at maxCycles or on no-progress comments on the tracking issue and sends a push; done does neither.
# No network. Run: bash scripts/tests/morning.test.sh
# More cases: morning-watch.test.sh; the shared set-up: morning-lib.sh.
# Also named, so that run.sh selects this part for them: in-progress.sh, lib.sh.
set -uo pipefail
. "$(dirname "$0")/morning-lib.sh"

case="maxCycles, newest Implement run issue"
settings; run continue
ok "two cycles ran" "$(grep -c 'cycle [12] of up to 2 finished' <<<"$out" | grep -qx 2; echo $?)"
ok "comment posted on o/r#40" "$([ -f "$STUB_DIR/comment-40" ]; echo $?)"
ok "comment says why" "$(grep -q 'maxCycles (2)' "$STUB_DIR/comment-40"; echo $?)"
ok "comment lists what is left" "$(grep -qx -- '- o/r#2 Left two' "$STUB_DIR/comment-40" && grep -qx -- '- o/r#3 Left three' "$STUB_DIR/comment-40" && ! grep -q 'Done one' "$STUB_DIR/comment-40"; echo $?)"
ok "push sent" "$(grep -q 'PushNotification' "$STUB_DIR/push" && grep -q 'o/r#40' "$STUB_DIR/push"; echo $?)"

case="the token budget goes on with the run (optivem/claude-skills#1126)"
rm -f "$STUB_DIR/carry"; settings; run continue
ok "the cycle after a continue gets the same carry file" "$([ "$(wc -l < "$STUB_DIR/carry")" -eq 2 ] && [ -n "$(head -n1 "$STUB_DIR/carry")" ] && [ "$(uniq "$STUB_DIR/carry" | wc -l)" -eq 1 ] && [ -f "$(head -n1 "$STUB_DIR/carry")" ]; echo $?)"
rm -f "$STUB_DIR/carry"; OPTIVEM_BUDGET_CARRY="$tmp/handed.tsv" run continue
ok "a carry file the caller set is kept" "$([ "$(uniq "$STUB_DIR/carry")" = "$tmp/handed.tsv" ]; echo $?)"

case="no-progress, --tracking"
settings; run no-progress --tracking o/r#77
ok "one cycle ran" "$(grep -q 'cycle 1 of up to 2 finished' <<<"$out" && ! grep -q 'cycle 2' <<<"$out"; echo $?)"
ok "comment posted on o/r#77" "$([ -f "$STUB_DIR/comment-77" ] && [ ! -f "$STUB_DIR/comment-40" ]; echo $?)"
ok "comment says why" "$(grep -q 'no-progress' "$STUB_DIR/comment-77"; echo $?)"
ok "push sent" "$([ -f "$STUB_DIR/push" ]; echo $?)"

case="optivem-tracking line (optivem/claude-skills#156)"
settings; STUB_TRACKING=o/r#55 run continue
ok "comment posted on o/r#55, not the searched o/r#40" "$([ -f "$STUB_DIR/comment-55" ] && [ ! -f "$STUB_DIR/comment-40" ]; echo $?)"
ok "push names o/r#55" "$(grep -q 'o/r#55' "$STUB_DIR/push"; echo $?)"
settings; STUB_TRACKING=o/r#55 run no-progress --tracking o/r#77
ok "an explicit --tracking wins" "$([ -f "$STUB_DIR/comment-77" ] && [ ! -f "$STUB_DIR/comment-55" ]; echo $?)"

case="token budget (optivem/claude-skills#1101)"
settings; run budget
ok "no further cycle" "$(grep -q 'cycle 1 of up to 2 finished' <<<"$out" && ! grep -q 'cycle 2' <<<"$out"; echo $?)"
ok "said, on the tracking issue too" "$(grep -q "stopped at the run's token budget" <<<"$out" && grep -q 'optivem-cycle: budget' "$STUB_DIR/comment-40"; echo $?)"

case="done"
settings; run done
ok "no comment" "$(! ls "$STUB_DIR"/comment-* >/dev/null 2>&1; echo $?)"
ok "no push" "$([ ! -f "$STUB_DIR/push" ]; echo $?)"

case="--once, continue"
settings; run continue --once
ok "no comment" "$(! ls "$STUB_DIR"/comment-* >/dev/null 2>&1; echo $?)"

case="homeRepo none"
settings '"homeRepo": "none"'; run continue
ok "no comment" "$(! ls "$STUB_DIR"/comment-* >/dev/null 2>&1; echo $?)"
ok "says so" "$(grep -q 'no tracking issue found' <<<"$out"; echo $?)"
ok "push still sent" "$([ -f "$STUB_DIR/push" ]; echo $?)"

case="no Implement run issue in homeRepo"
settings '"homeRepo": "o/none"'; run continue
ok "no comment" "$(! ls "$STUB_DIR"/comment-* >/dev/null 2>&1; echo $?)"
ok "says so" "$(grep -q 'no tracking issue found (homeRepo: o/none)' <<<"$out"; echo $?)"

case="--dry-run"
settings; run continue --dry-run
ok "names the stop notice" "$(grep -q 'comment on the optivem-tracking issue of the cycle, else the newest open Implement run issue' <<<"$out"; echo $?)"
ok "runs no cycle" "$(! grep -q 'finished' <<<"$out"; echo $?)"

case="--dry-run shows remote control (optivem/claude-skills#691)"
settings; run continue --dry-run
ok "flag with a name" "$(grep -q -- '--remote-control optivem-morning-' <<<"$out"; echo $?)"
settings '"remoteControl": false'; run continue --dry-run
ok "setting false switches it off" "$(! grep -q -- '--remote-control' <<<"$out"; echo $?)"

case="script-started run (optivem/claude-skills#328)"
settings; run done --once
ok "prompt has no --unattended" "$(! grep -q -- '--unattended' "$STUB_DIR/prompt"; echo $?)"
ok "OPTIVEM_RUN=script is set" "$(grep -q '|script$' "$STUB_DIR/prompt"; echo $?)"

case="cycles repeat on continue"
settings; run continue
ok "cycles repeat on continue" "$(grep -c 'cycle [12] of up to 2 finished' <<<"$out" | grep -qx 2; echo $?)"

case="plugin version line (optivem/claude-skills#168)"
settings; run done --once
ok "prints installed and latest" "$(grep -qx "optivem plugin: installed $installed_v, latest $installed_v on main" <<<"$out"; echo $?)"
ok "current: no warning" "$(! grep -q 'warning' <<<"$out"; echo $?)"
rm -f "$tmp"/optivem-version-*; STUB_LATEST=99.0.0
settings; run done --once
ok "stale: warns" "$(grep -q "optivem: warning: installed $installed_v is older than 99.0.0 on main" <<<"$out"; echo $?)"
rm -f "$tmp"/optivem-version-*; STUB_LATEST=""
settings; run done --once
ok "offline: says so, no warning" "$(grep -q 'latest unknown (offline) on main' <<<"$out" && ! grep -q warning <<<"$out"; echo $?)"

echo "morning: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
