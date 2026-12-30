#!/usr/bin/env bash
# The automatic compaction point (optivem/claude-skills#1048): the top-level `autoCompactWindow` key of the user settings,
# a token count (minimum 100000; Claude Code caps it at the model's context window; unset is `auto`). /optivem:setup shows
# it and offers 150000; it writes only on the user's yes. Docs: https://code.claude.com/docs/en/model-config.md, "Set the
# auto-compact window".
#
# Usage: auto-compact.sh --status        print four lines:
#                                          value=<autoCompactWindow | unset>
#                                          override=<CLAUDE_CODE_AUTO_COMPACT_WINDOW value | none>  (environment, or the
#                                                   settings `env` block; when set, the key has no effect)
#                                          off=<none | DISABLE_AUTO_COMPACT | autoCompactEnabled>    (compaction is off)
#                                          offer=<yes | no>                                          (yes: unset, no override, on)
#        auto-compact.sh --write [N]     set autoCompactWindow to N (default 150000), keeping every other key (creates the file)
# Exit codes: 0 ok, 1 settings.json is not a valid JSON object (left as it is), jq is missing or an override makes the
# write useless, 2 bad arguments.
# The settings file is ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json. Needs jq. Tests: scripts/tests/auto-compact.test.sh.
set -euo pipefail

usage() { echo "Usage: auto-compact.sh --status | --write [tokens, at least 100000]" >&2; exit 2; }

settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
# A symlinked settings.json (dotfiles) is written through, not replaced by a regular file.
if [ -L "$settings" ]; then settings="$(readlink -f "$settings")" || { echo "optivem: can't resolve the symlink $settings" >&2; exit 1; }; fi

command -v jq >/dev/null || { echo "optivem: jq is needed to read $settings" >&2; exit 1; }

# Reads value, override, disabled and enabled from the settings file and the environment; fails on a broken file.
read_state() {
  value=unset override="${CLAUDE_CODE_AUTO_COMPACT_WINDOW:-}" off=none
  local disabled="${DISABLE_AUTO_COMPACT:-}" out
  if [ -s "$settings" ]; then
    out="$(jq -r 'if type != "object" then error("not an object") else
        (.autoCompactWindow // "unset" | tostring),
        (.env.CLAUDE_CODE_AUTO_COMPACT_WINDOW // "" | tostring),
        (.env.DISABLE_AUTO_COMPACT // "" | tostring),
        (.autoCompactEnabled == false | tostring) end' "$settings" 2>/dev/null | tr -d '\r')" \
      || { echo "optivem: $settings is not a valid JSON object (or env is not one); left as it is" >&2; exit 1; }
    { read -r value; read -r env_window; read -r env_disabled; read -r switched_off; } <<<"$out"
    [ "$value" != auto ] || value=unset
    override="${override:-$env_window}"
    disabled="${disabled:-$env_disabled}"
    [ "$switched_off" != true ] || off=autoCompactEnabled
  fi
  [ "$disabled" != 1 ] || off=DISABLE_AUTO_COMPACT
}

case "${1:-}" in
  --status)
    [ $# -eq 1 ] || usage
    read_state
    offer=no
    if [ "$value" = unset ] && [ -z "$override" ] && [ "$off" = none ]; then offer=yes; fi
    printf 'value=%s\noverride=%s\noff=%s\noffer=%s\n' "$value" "${override:-none}" "$off" "$offer"
    ;;
  --write)
    [ $# -le 2 ] || usage
    n="${2-150000}"
    [[ "$n" =~ ^[1-9][0-9]*$ ]] && [ "$n" -ge 100000 ] || usage
    read_state
    [ -z "$override" ] || { echo "optivem: CLAUDE_CODE_AUTO_COMPACT_WINDOW=$override wins over autoCompactWindow, so writing it has no effect; change or remove that variable" >&2; exit 1; }
    mkdir -p "$(dirname "$settings")"
    [ -s "$settings" ] || echo '{}' > "$settings"
    tmp="$settings.optivem.$$.tmp"
    if ! jq --argjson n "$n" '.autoCompactWindow = $n' "$settings" > "$tmp"; then
      rm -f "$tmp"
      echo "optivem: couldn't set autoCompactWindow in $settings; left as it is" >&2
      exit 1
    fi
    mv "$tmp" "$settings"  # atomic: a crash never leaves a half-written settings.json
    echo "optivem: autoCompactWindow is $n in $settings"
    ;;
  *) usage ;;
esac
