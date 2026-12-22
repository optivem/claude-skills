#!/usr/bin/env bash
# Whether a hook runs from an older plugin copy than the installed one (optivem/claude-skills#276).
# Usage: stale-hook.sh <plugin root of the running hook> <session id>
# Claude Code binds a session's hooks to the copy it started with, so after an update the old guards
# keep running until /reload-plugins or a new session. While this copy is older than the installed version (from
# installed_plugins.json) it prints one line on every call, `first<TAB><note>` the first time per session and
# `again<TAB><note>` after it (optivem/claude-skills#541: the caller tells the model on every block), else nothing.
# Only a copy in the plugin cache counts (a clone of the plugin's own repo is never "stale").
# A marker file per session and copy (${TMPDIR:-/tmp}/optivem-stale-hook-<session id>-<copy folder>) holds the note,
# so a later call skips the jq reads, and a copy loaded by /reload-plugins is checked afresh.
# Always exits 0: it is advisory, and a failure here must never block or break the guard that calls it.
# Tests: scripts/tests/stale-hook.test.sh.
set -u
bs='\'; root="${1:-}"; root="${root//"$bs"//}"; session="${2:-}"  # Windows paths may arrive with backslashes
[ -n "$root" ] && [ -n "$session" ] || exit 0
case "$root" in */plugins/cache/*) ;; *) exit 0 ;; esac
copy="${root%/}"; copy="${copy##*/}"
marker="${TMPDIR:-/tmp}/optivem-stale-hook-${session//[^A-Za-z0-9_-]/_}-${copy//[^A-Za-z0-9_.-]/_}"
if [ -s "$marker" ]; then printf 'again\t%s\n' "$(cat "$marker" 2>/dev/null)"; exit 0; fi  # warned already: no jq reads
own="$(jq -r '.version // empty' "$root/.claude-plugin/plugin.json" 2>/dev/null | tr -d '\r')"
inst="$(jq -r '.plugins["optivem@claude-skills"][0].version // empty' \
  "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json" 2>/dev/null | tr -d '\r')"
[ -n "$own" ] && [ -n "$inst" ] && [ "$own" != "$inst" ] || exit 0
# Only older than installed (a downgrade or a dev copy ahead of the registry is not stale).
[ "$(printf '%s\n%s\n' "$own" "$inst" | sort -V | head -n1)" = "$own" ] || exit 0
# The same wording as version.sh --check: a warning, the work goes on (optivem/claude-skills#916, replacing the stop of
# #639); a script-started run (OPTIVEM_RUN=script) keeps the stop line. No colour: the note goes into hook JSON.
if [ "${OPTIVEM_RUN:-}" = script ]; then
  note="optivem: this session's guards still run the old plugin copy $own; $inst is installed. Run /reload-plugins (or /optivem:update, then /reload-plugins), then run this command again."
else
  note="⚠ Warning: optivem: this session's guards still run the old plugin copy $own; $inst is installed. The work goes on; when convenient, run /reload-plugins (or /optivem:update, then /reload-plugins)."
fi
printf '%s\n' "$note" > "$marker" 2>/dev/null || true
printf 'first\t%s\n' "$note"
exit 0
