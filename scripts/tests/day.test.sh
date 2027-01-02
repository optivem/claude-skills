#!/usr/bin/env bash
# Tests for scripts/day.sh and the autonomous window of scripts/morning.sh (--job, --jobs; optivem/claude-skills#1083),
# with claude, sleep, gate.sh, topics.sh and the window opener stubbed: no window opens, no Claude starts, nothing is
# scheduled. No network. Run: bash scripts/tests/day.test.sh
# The restart on a new plugin version (optivem/claude-skills#1162) runs copies of this plugin as the "new version",
# listed in the temporary HOME's installed_plugins.json.
# Covers: scripts/day.sh scripts/morning.sh scripts/loop-lock.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "${tmp:?}"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH" TMPDIR="$tmp"
unset OPTIVEM_ROUND OPTIVEM_SPEND_FILE OPTIVEM_STARTED

# claude: a round is logged with its prompt; a push is logged apart. STUB_FAIL: the prompt that fails.
cat > "$tmp/bin/claude" <<'SH'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "--help "*) echo "  --permission-prompts <target>" ;;
  "-p Send exactly"*) printf '%s\n' "$2" >> "$STUB_DIR/push" ;;
  "-p "*) printf '%s\n' "$2" >> "$STUB_DIR/rounds"
    printf '%s' "${OPTIVEM_SPEND_FILE:-}${OPTIVEM_STARTED:-}" >> "$STUB_DIR/leak"
    [ -z "${STUB_STOP_IN_ROUND:-}" ] || bash "$STUB_STOP_IN_ROUND" stop >/dev/null
    # A newer version gets installed during a round; STUB_SLOW's round is still going then.
    if [ "$2" = "${STUB_SLOW:-none}" ]; then
      echo round-start >> "$STUB_DIR/events"; /usr/bin/sleep 5; echo round-done >> "$STUB_DIR/events"
    elif [ -n "${STUB_INSTALL:-}" ]; then
      for _ in $(seq 100); do [ -z "${STUB_SLOW:-}" ] || grep -qs round-start "$STUB_DIR/events" || { /usr/bin/sleep 0.2; continue; }; break; done
      mkdir -p "$HOME/.claude/plugins"; cp "$STUB_INSTALL" "$HOME/.claude/plugins/installed_plugins.json"
    fi
    rc=0; [ "$2" != "${STUB_FAIL:-none}" ] || rc=1
    echo '{"result":"optivem-cycle: done","total_cost_usd":1}'; exit "$rc" ;;
  *) printf '%s\n' "${1:-}" >> "$STUB_DIR/interactive" ;;
esac
SH
# sleep: after STUB_SLEEPS calls it runs `day.sh stop`, so a waiting loop ends.
cat > "$tmp/bin/sleep" <<'SH'
#!/usr/bin/env bash
echo "$1" >> "$STUB_DIR/sleep"
[ "$(wc -l < "$STUB_DIR/sleep")" != "${STUB_REFS_AT:-0}" ] || echo "$STUB_REFS_NEXT" > "$STUB_DIR/refs"
[ "$(wc -l < "$STUB_DIR/sleep")" -lt "${STUB_SLEEPS:-3}" ] || bash "$DAY" stop >/dev/null
SH
cat > "$tmp/bin/gate" <<'SH'
#!/usr/bin/env bash
if [ "${STUB_GATE_RC:-0}" = 0 ]; then echo "work: 2 tickets"; [[ "$*" != *--refs* ]] || echo "refs: $(cat "$STUB_DIR/refs" 2>/dev/null || echo '#1 #2')"; else echo "no work: nothing"; fi
exit "${STUB_GATE_RC:-0}"
SH
cat > "$tmp/bin/topics" <<'SH'
#!/usr/bin/env bash
printf 'o/r#7\tquestions\tT\t%s\n' "${STUB_QUESTIONS:-2}"
SH
cat > "$tmp/bin/wt" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/wt"
SH
cat > "$tmp/bin/curl" <<'SH'
#!/usr/bin/env bash
echo '{"version":"99.0.0"}'
SH
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/gh"
case "$*" in *" --jq .visibility") echo private ;; "issue view "*) echo "Not before: x/y 1.0.0" ;; esac
SH
cat > "$tmp/bin/not-before" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/not-before"
SH
chmod +x "$tmp/bin/"*
export OPTIVEM_NOT_BEFORE_SH="$tmp/bin/not-before"
export DAY="$scripts/day.sh" OPTIVEM_GATE_SH="$tmp/bin/gate" OPTIVEM_TOPICS_SH="$tmp/bin/topics" OPTIVEM_WT="$tmp/bin/wt"
repo="$tmp/repo"; mkdir -p "$repo/.claude"; git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/o/r.git
echo '{"watchWaitMinutes": 1, "remoteControl": false}' > "$repo/.claude/optivem.json"

ok() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (rc %s, out: %s)\n' "$1" "${rc:-}" "${out:-}"; fi; }
reset() { rm -rf "${STUB_DIR:?}"/* "${HOME:?}/.claude/optivem-day/stop" "${repo:?}/.git/optivem-announced-questions"; }
day() { out="$(cd "$tmp" && bash "$DAY" "$@" 2>&1)"; rc=$?; }
watch() { out="$(bash "$scripts/morning.sh" -C "$repo" --watch --log-dir "$tmp/logs" "$@" 2>&1)"; rc=$?; }

# status (optivem/claude-skills#1161) before the first start.
reset; day status
ok "status: first start, nothing runs, nothing written" '[ "$rc" = 0 ] && grep -q "first start on this computer" <<<"$out" && grep -q "not running" <<<"$out" && [ ! -e "$HOME/.claude/optivem-day/config.json" ] && [ ! -f "$STUB_DIR/wt" ]'

# Start and the remembered choice.
reset; day start -C "$repo"
ok "start opens two windows" '[ "$rc" = 0 ] && [ "$(grep -c "new-tab" "$STUB_DIR/wt")" = 2 ]'
ok "autonomous and human windows" 'grep -q "day.sh run --hold" "$STUB_DIR/wt" && grep -q "day.sh human" "$STUB_DIR/wt"'
ok "all three jobs by default" 'jq -e ".jobs == \"triage,prepare,implement\"" "$HOME/.claude/optivem-day/config.json" >/dev/null'
day start --jobs implement; day start
ok "the choice is remembered" '[ "$rc" = 0 ] && grep -q "runs: implement, in " <<<"$out"'
reset; OPTIVEM_WT="$tmp/bin/no-wt" day start
ok "no Windows Terminal: says so and prints both commands" '[ "$rc" = 0 ] && grep -q "wt.exe) is not here" <<<"$out" && grep -q "day.sh\" run" <<<"$out" && grep -q "day.sh\" human" <<<"$out"'

# A broken remembered choice stops start: no default, no overwrite.
cfg="$HOME/.claude/optivem-day/config.json"
cp "$cfg" "$tmp/config.good"
for broken in '{"clone": "x", "jobs": "impl' '' '{"jobs": "implement"}'; do
  reset; printf '%s' "$broken" > "$cfg"; day start -C "$repo"
  sout="$(bash "$DAY" status 2>&1)"; src=$?
  ok "broken config '$broken': status fails and names it" '[ "$src" = 1 ] && grep -q "optivem-day/config.json.*delete it" <<<"$sout" && ! grep -q "first start" <<<"$sout"'
  ok "broken config '$broken': named, kept, nothing opened" '[ "$rc" = 1 ] && grep -q "optivem-day/config.json.*delete it" <<<"$out" && [ "$(cat "$cfg")" = "$broken" ] && [ ! -f "$STUB_DIR/wt" ]'
done
cp "$tmp/config.good" "$cfg"

reset; day status
ok "status: stopped, with the remembered choice" '[ "$rc" = 0 ] && grep -q "remembered: implement, in " <<<"$out" && grep -q "not running" <<<"$out"'
reset; echo "$$" > "$HOME/.claude/optivem-day/window.pid"; echo "o/r" > "$HOME/.claude/optivem-day/window.repos"; day status
ok "status: running, with its repos" '[ "$rc" = 0 ] && grep -q "running: the autonomous window (pid $$), covering o/r" <<<"$out" && ! grep -q "told to stop" <<<"$out"'
day stop; day status
ok "status: running but told to stop" '[ "$rc" = 0 ] && grep -q "told to stop" <<<"$out"'
rm -f "${HOME:?}/.claude/optivem-day/window.pid" "${HOME:?}/.claude/optivem-day/window.repos"

# A second autonomous window is refused (a live pid: this test's shell).
reset; echo "$$" > "$HOME/.claude/optivem-day/window.pid"
day start; ok "second start refused" '[ "$rc" = 1 ] && grep -q "already running" <<<"$out" && [ ! -f "$STUB_DIR/wt" ]'
watch --jobs triage; ok "second autonomous window refused" '[ "$rc" = 1 ] && grep -q "only one per computer" <<<"$out" && [ ! -f "$STUB_DIR/rounds" ]'
rm -f "${HOME:?}/.claude/optivem-day/window.pid"
reset; echo "$$" > "$repo/.git/optivem-loop-implement.pid"
watch --job implement; ok "a second implement loop of the repo is refused" '[ "$rc" = 1 ] && grep -q "already runs" <<<"$out" && [ ! -f "$STUB_DIR/rounds" ]'
rm -f "${repo:?}/.git/optivem-loop-implement.pid"

# The windows are their own sessions: a window opened from /optivem:start does not pass on that session's marks.
cp "$tmp/bin/claude" "$tmp/claude.good"; printf '#!/usr/bin/env bash\necho "${CLAUDECODE:-}${CLAUDE_CODE_SESSION_ID:-}" > "$STUB_DIR/marks"\n' > "$tmp/bin/claude"
reset; printf '1\nq\n' | CLAUDECODE=1 CLAUDE_CODE_SESSION_ID=abc bash "$DAY" human >/dev/null 2>&1; rc=$?
ok "no marks of the calling session" '[ "$rc" = 0 ] && [ -f "$STUB_DIR/marks" ] && [ -z "$(tr -d "\n" < "$STUB_DIR/marks")" ]'
cp "$tmp/claude.good" "$tmp/bin/claude"

# The human window: two modes.
reset; out="$(printf '1\n2\nq\n' | bash "$DAY" human 2>&1)"; rc=$?
ok "ideas and answers" '[ "$rc" = 0 ] && [ "$(tr "\n" "|" < "$STUB_DIR/interactive")" = "/optivem:create --ideas|/optivem:refine|" ]'

# An empty queue starts no Claude; stop ends the wait.
reset; STUB_GATE_RC=1 watch --job triage
ok "no work: no Claude" '[ "$rc" = 0 ] && [ ! -f "$STUB_DIR/rounds" ] && grep -q "waiting: no work" <<<"$out"'
ok "stop ends a waiting loop without a push" 'grep -q "stopped: optivem-day stop was run" <<<"$out" && [ ! -f "$STUB_DIR/push" ]'

# A round going finishes first, then the loop stops; an unchanged queue is not worked again.
reset; STUB_STOP_IN_ROUND="$DAY" watch --job triage
ok "stop after the round" '[ "$rc" = 0 ] && [ "$(grep -c . "$STUB_DIR/rounds")" = 1 ] && grep -q "round 1 finished" <<<"$out"'
reset; STUB_SLEEPS=9 watch --job prepare
ok "same work left: one round only" '[ "$(grep -c . "$STUB_DIR/rounds")" = 1 ] && grep -q "left the same work" <<<"$out"'
ok "questions announced with number and command" 'grep -q "2 question(s) wait for you.*/optivem:refine" <<<"$out" && grep -q "2 question(s)" "$STUB_DIR/push"'
rm -f "${HOME:?}/.claude/optivem-day/stop" "${STUB_DIR:?}/rounds" "${STUB_DIR:?}/push" "${STUB_DIR:?}/sleep"
watch --job prepare; ok "questions announced once" 'grep -q "round 1 finished" <<<"$out" && ! grep -q "wait for you" <<<"$out"'

# A ticket the last round did not see starts a round at the next check, even with the same count; fewer do not.
reset; echo "#1" > "$STUB_DIR/refs"; STUB_REFS_AT=2 STUB_REFS_NEXT="#2" STUB_SLEEPS=10 watch --job triage
ok "a new ticket starts a round" '[ "$(grep -c . "$STUB_DIR/rounds")" = 2 ]'
reset; STUB_REFS_AT=2 STUB_REFS_NEXT="#2" STUB_SLEEPS=10 watch --job triage
ok "only settled tickets gone: no new round" '[ "$(grep -c . "$STUB_DIR/rounds")" = 1 ]'

# A failing job says so, pushes and ends.
reset; STUB_FAIL="/optivem:triage --unattended" watch --job triage
ok "failing job: exit 1, message and push" '[ "$rc" = 1 ] && grep -q "round 1 failed" <<<"$out" && grep -q "triage loop stopped" "$STUB_DIR/push"'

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
