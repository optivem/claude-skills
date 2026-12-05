#!/usr/bin/env bash
# Install (or check) a user-level SessionStart hook that keeps the optivem plugin current, in cloud sessions
# (optivem/claude-skills#158) and on computers (#169; renamed from cloud-hook.sh, #174). A cloud environment's setup script runs once and its result is cached: new sessions
# start from that disk snapshot, so the install it made is never updated. The plugin's own SessionStart hook can't
# fix that from an install that predates it, so this hook lives in ~/.claude/settings.json (part of the snapshot)
# and runs whatever version is installed: it refreshes the marketplace clone, then runs that clone's
# `version.sh --check --hook`, which updates the stale install and tells Claude where the new skill files are.
#
# Usage: self-update-hook.sh            add the hook to ~/.claude/settings.json (idempotent; replaces an older copy of it)
#        self-update-hook.sh --check    exit 0 when the hook is installed, 1 when not
#        self-update-hook.sh --print    print the hook command
# Called from the cloud environment's setup script (README: Phone and web sessions). Needs jq.
set -euo pipefail

settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
marker="claude-skills/scripts/version.sh"
# Single-quoted on purpose: $HOME and PATH expand when the hook runs, not now.
# shellcheck disable=SC2016
cmd='export PATH="/opt/node22/bin:$PATH"; claude plugin marketplace update claude-skills >/dev/null 2>&1; f="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/marketplaces/claude-skills/scripts/version.sh"; [ -f "$f" ] && bash "$f" --check --hook; true'

has_hook() {
  [ -f "$settings" ] && jq -e --arg m "$marker" \
    '[.hooks.SessionStart[]?.hooks[]?.command // empty | select(contains($m))] | length > 0' "$settings" >/dev/null 2>&1
}

case "${1:-}" in
  --print) printf '%s\n' "$cmd"; exit 0 ;;
  --check) has_hook && { echo "optivem: SessionStart update hook installed in $settings"; exit 0; }
           echo "optivem: no SessionStart update hook in $settings"; exit 1 ;;
  "") ;;
  *) echo "Usage: self-update-hook.sh [--check | --print]" >&2; exit 2 ;;
esac

command -v jq >/dev/null || { echo "optivem: jq is needed to edit $settings" >&2; exit 1; }
mkdir -p "$(dirname "$settings")"
[ -s "$settings" ] || echo '{}' > "$settings"
jq -e . "$settings" >/dev/null 2>&1 || { echo "optivem: $settings is not valid JSON; left as it is" >&2; exit 1; }
tmp="$settings.optivem.tmp"
jq --arg c "$cmd" --arg m "$marker" '
  .hooks.SessionStart = (
    ((.hooks.SessionStart // [])
      | map(.hooks = ((.hooks // []) | map(select((.command // "") | contains($m) | not))))
      | map(select((.hooks | length) > 0)))
    + [{hooks: [{type: "command", command: $c, timeout: 120}]}]
  )' "$settings" > "$tmp" && mv "$tmp" "$settings"
echo "optivem: SessionStart update hook installed in $settings"
