# Shared set-up of the day*.test.sh files of day.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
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

