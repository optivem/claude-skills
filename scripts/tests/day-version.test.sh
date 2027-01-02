#!/usr/bin/env bash
# Tests for scripts/day.sh: the restart on a newer installed version
# (the other cases: day.test.sh). Run: bash scripts/tests/day-version.test.sh
# Covers: scripts/day.sh scripts/morning.sh scripts/loop-lock.sh
# Also named, so that run.sh selects this part for them: gate.sh, topics.sh.
set -uo pipefail
. "$(dirname "$0")/day-lib.sh"

# A newer installed version (optivem/claude-skills#1162): the window goes on with it, between rounds.
cur_v="$(jq -r .version "$scripts/../.claude-plugin/plugin.json" | tr -d '\r')"
# A copy of this plugin as version 99.0.0 in $tmp/$1, and its registry file $tmp/$1.json. $2: a line run at the top of
# its morning.sh.
version_copy() {
  mkdir -p "$tmp/$1/.claude-plugin"; cp -r "$scripts" "$tmp/$1/scripts"
  jq '.version = "99.0.0"' "$scripts/../.claude-plugin/plugin.json" > "$tmp/$1/.claude-plugin/plugin.json"
  printf '%s\n' "$2" > "$tmp/$1/top"
  sed -i "/^set -euo pipefail\$/r $tmp/$1/top" "$tmp/$1/scripts/morning.sh"
  jq -n --arg p "$tmp/$1" '{plugins: {"optivem@claude-skills": [{version: "99.0.0", installPath: $p}]}}' > "$tmp/$1.json"
}
# The new window itself (not a job or a dry run) records what it was handed.
version_copy new 'case " $* " in *" --dry-run "*|*" --job "*) ;; *)
  echo "pid=$$ lock=$(cat "$HOME/.claude/optivem-day/window.pid") loops=$(cat "$STUB_REPO"/.git/optivem-loop-*.pid | tr "\n" ,) started=${OPTIVEM_STARTED:-} deadline=${OPTIVEM_DEADLINE:-}" >> "$STUB_DIR/new-ran"
  echo new-window >> "$STUB_DIR/events"
  [ -z "${STUB_STOP_AT_NEW:-}" ] || bash "$DAY" stop >/dev/null ;;
esac'
version_copy broken 'exit 1'
version_copy halfbroken 'case " $* " in *" --jobs "*) exit 1 ;; esac'
export STUB_REPO="$repo"
fresh() { reset; rm -f "${HOME:?}/.claude/plugins/installed_plugins.json" "${HOME:?}/.claude/optivem.json"; echo "${1:-$cfg_plain}" > "$repo/.claude/optivem.json"; }
cfg_plain='{"watchWaitMinutes": 1, "remoteControl": false}'
restarted() { grep -c "restarting the window on the new plugin version: $cur_v -> 99.0.0" <<<"$out"; }
clean() { [ -z "$(ls "$repo/.git"/optivem-loop-*.pid "$HOME/.claude/optivem-day/window.pid" "$tmp"/optivem-spend-* 2>/dev/null)" ]; }

fresh '{"watchWaitMinutes": 1, "remoteControl": false, "dailyBudgetUsd": 2}'
day start -C "$repo" --jobs triage
STUB_INSTALL="$tmp/new.json" day run --until 23:59
ok "restart: one line with the old and new version, then day.sh's window goes on" '[ "$rc" = 0 ] && [ "$(restarted)" = 1 ] && [ "$(grep -c . "$STUB_DIR/new-ran")" = 1 ]'
read -r pid lock loops start_at deadline_at <"$STUB_DIR/new-ran"
ok "restart: same pid, which still holds the window and loop locks" '[ "${pid#pid=}" = "${lock#lock=}" ] && [ "${loops#loops=}" = "${pid#pid=}," ]'
ok "restart: the start time and --until are handed over" '[[ "$start_at" =~ ^started=[0-9]+$ ]] && [[ "$deadline_at" =~ ^deadline=[0-9]+$ ]]'
ok "restart: the money spent counts on" '[ "$(grep -c . "$STUB_DIR/rounds")" = 2 ] && grep -q "spent 2.00 of 2 USD" <<<"$out"'
ok "restart: nothing refused, nothing left behind, nobody asked" '! grep -q "already run\|ended (exit [1-9]\|only one per computer" <<<"$out" && clean && [ "$(grep -c . "$STUB_DIR/push")" = 1 ]'

fresh; STUB_INSTALL="$tmp/new.json" STUB_STOP_AT_NEW=1 watch --jobs triage
ok "restart: a stop given meanwhile ends the new window before a round" '[ "$rc" = 0 ] && [ "$(restarted)" = 1 ] && [ "$(grep -c . "$STUB_DIR/rounds")" = 1 ] && grep -q "stopped: optivem-day stop was run" <<<"$out" && clean'

fresh; STUB_INSTALL="$tmp/new.json" STUB_SLOW="/optivem:implement" STUB_SLEEPS=12 watch --jobs triage,implement
ok "restart: waits for the running round" '[ "$rc" = 0 ] && [ "$(restarted)" = 1 ] && [ "$(head -n3 "$STUB_DIR/events" | tr "\n" " ")" = "round-start round-done new-window " ]'

fresh; STUB_INSTALL="$tmp/new.json" STUB_SLEEPS=9 watch --jobs prepare
ok "restart: announced questions are not announced again" '[ "$(restarted)" = 1 ] && [ "$(grep -c . "$STUB_DIR/rounds")" = 2 ] && [ "$(grep -c "question(s) wait" "$STUB_DIR/push")" = 1 ]'

fresh; echo '{"pluginAutoUpdate": false}' > "$HOME/.claude/optivem.json"
STUB_INSTALL="$tmp/new.json" watch --jobs triage
ok "pluginAutoUpdate false: no restart" '[ "$rc" = 0 ] && [ "$(restarted)" = 0 ] && [ ! -f "$STUB_DIR/new-ran" ] && ! grep -q "cannot start" <<<"$out" && clean'

for copy in broken halfbroken; do
  fresh; STUB_INSTALL="$tmp/$copy.json" STUB_SLEEPS=12 watch --jobs triage,prepare
  ok "$copy new version: said once, in the window and by push" '[ "$(grep -c "99.0.0 cannot start: the window goes on with $cur_v" <<<"$out")" = 1 ] && [ "$(grep -c "99.0.0 cannot start" "$STUB_DIR/push")" = 1 ]'
  ok "$copy new version: the old window goes on and is not tried again" '[ "$rc" = 0 ] && [ "$(restarted)" = 0 ] && grep -q "stopped: optivem-day stop was run" <<<"$out" && [ "$(grep -c . "$STUB_DIR/sleep")" -ge 12 ] && ! grep -q "already run" <<<"$out" && clean'
done
fresh

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
