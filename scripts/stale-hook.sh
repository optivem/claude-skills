#!/usr/bin/env bash
# Whether a hook runs from an older plugin copy than the installed one (optivem/claude-skills#276).
# Usage: stale-hook.sh <plugin root of the running hook> <session id>
# Claude Code binds a session's hooks to the copy it started with, so after an update the old guards
# keep running until /reload-plugins or a new session. Prints one warning line the first time per
# session that this copy is older than the installed version (from installed_plugins.json), else nothing.
# Only a copy in the plugin cache counts (a clone of the plugin's own repo is never "stale").
# A marker file per session (${TMPDIR:-/tmp}/optivem-stale-hook-<session id>) keeps it to once per session.
# Always exits 0: it is advisory, and a failure here must never block or break the guard that calls it.
# Tests: scripts/tests/stale-hook.test.sh.
set -u
bs='\'; root="${1:-}"; root="${root//"$bs"//}"; session="${2:-}"  # Windows paths may arrive with backslashes
[ -n "$root" ] && [ -n "$session" ] || exit 0
case "$root" in */plugins/cache/*) ;; *) exit 0 ;; esac
marker="${TMPDIR:-/tmp}/optivem-stale-hook-${session//[^A-Za-z0-9_-]/_}"
[ -e "$marker" ] && exit 0  # already warned this session: skip the jq reads on every later command
own="$(jq -r '.version // empty' "$root/.claude-plugin/plugin.json" 2>/dev/null | tr -d '\r')"
inst="$(jq -r '.plugins["optivem@claude-skills"][0].version // empty' \
  "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json" 2>/dev/null | tr -d '\r')"
[ -n "$own" ] && [ -n "$inst" ] && [ "$own" != "$inst" ] || exit 0
# Only older than installed (a downgrade or a dev copy ahead of the registry is not stale).
[ "$(printf '%s\n%s\n' "$own" "$inst" | sort -V | head -n1)" = "$own" ] || exit 0
: > "$marker" 2>/dev/null || true
echo "optivem: this session's guards still run the old plugin copy $own; $inst is installed. Run /reload-plugins (or start a new session) to load it."
exit 0
