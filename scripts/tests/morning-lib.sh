# Shared set-up of the morning*.test.sh files of morning.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0

export HOME="$tmp/home"; mkdir -p "$HOME"   # no user settings
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
unset OPTIVEM_BUDGET_CARRY

# claude stub: a cycle prints `optivem-cycle: $STUB_OUTCOME`; the push call is logged to $STUB_DIR/push.
cat > "$tmp/bin/claude" <<'SH'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "plugin list") printf '[{"id":"optivem@claude-skills","enabled":true,"installPath":"%s"}]\n' "${STUB_PLUGIN:-}" ;;
  "--help "*) echo "  --permission-prompts <target>"; echo "  --remote-control [name]" ;;
  "-p /optivem:implement"*) echo "${OPTIVEM_BUDGET_CARRY:-}" >> "$STUB_DIR/carry"; printf '%s|%s
' "$2" "${OPTIVEM_RUN:-}" > "$STUB_DIR/prompt"
    text="$(echo "summary"; [ -z "${STUB_TRACKING:-}" ] || echo "optivem-tracking: $STUB_TRACKING"; echo "optivem-cycle: $STUB_OUTCOME")"
    if [ -n "${STUB_RAW:-}" ] || [[ " $* " != *" --output-format json "* ]]; then printf '%s\n' "$text"
    else jq -cn --arg r "$text" '{type: "result", result: $r, total_cost_usd: 1.23456,
      usage: {input_tokens: 1000, output_tokens: 200, cache_creation_input_tokens: 30, cache_read_input_tokens: 4000}}'; fi ;;
  "-p "*) printf '%s\n' "$2" >> "$STUB_DIR/push" ;;
esac
SH
# gh stub: lists one open tracking issue (o/r#40, one ticked and two unticked lines); a comment is saved to
# $STUB_DIR/comment-<N>.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
args="$*"
case "$*" in *" --jq .visibility") echo private; exit 0 ;; esac   # the public-text check: a private target (#973)
case "$args" in
  "issue view 12 -R o/r --json body -q .body") echo "Not before: x/y 1.11.0" ;;
  *"repos/o/r/issues?state=open"*) echo 40 ;;
  *"repos/o/none/issues?state=open"*) ;;
  *"-X POST repos/o/r/issues/"*"/comments"*)
    n="${args#*repos/o/r/issues/}"; n="${n%%/*}"
    while [ $# -gt 0 ]; do [ "$1" = -f ] && { printf '%s\n' "${2#body=}" > "$STUB_DIR/comment-$n"; printf '%s\n' "${2#body=}" >> "$STUB_DIR/all-$n"; shift; }; shift; done ;;
  *"repos/o/r/issues/"*) printf '%s\n' "Last audit: never" "- [x] o/r#1 Done one" "- [ ] o/r#2 Left two" "  - [ ] o/r#3 Left three" ;;
  *) echo "gh stub: unexpected: $args" >&2; exit 1 ;;
esac
SH
# curl stub: the plugin.json on main says $STUB_LATEST (empty: offline).
cat > "$tmp/bin/curl" <<'SH'
#!/usr/bin/env bash
[ -n "${STUB_LATEST:-}" ] || exit 7
echo "{\"version\":\"$STUB_LATEST\"}"
SH
export TMPDIR="$tmp"
installed_v="$(jq -r .version "$scripts/../.claude-plugin/plugin.json")"
mkdir -p "$HOME/.claude/plugins"
printf '{"plugins":{"optivem@claude-skills":[{"version":"%s"}]}}\n' "$installed_v" > "$HOME/.claude/plugins/installed_plugins.json"
export STUB_LATEST="$installed_v"
chmod +x "$tmp/bin/claude" "$tmp/bin/gh" "$tmp/bin/curl"

repo="$tmp/repo"
mkdir -p "$repo/.claude"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/o/r.git
settings() { printf '{"maxCycles": 2%s}\n' "${1:+, $1}" > "$repo/.claude/optivem.json"; }

ok() {  # $1 description, $2 condition result
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi
}
run() {  # $1 outcome, then morning.sh args
  export STUB_OUTCOME="$1"; shift
  rm -f "$STUB_DIR"/comment-* "$STUB_DIR/push" "$STUB_DIR/prompt"
  out="$(bash "$scripts/morning.sh" -C "$repo" --log-dir "$tmp/logs" "$@" 2>&1)"; rc=$?
  ok "exit 0 (got $rc: $out)" "$rc"
}

