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
# Run it, or source it and call stale_hook <root> <session id>, which sets STALE and starts no process on the usual
# call (optivem/claude-skills#1140).
stale_hook() {
  local bs='\' root="${1:-}" session="${2:-}" copy marker own="" inst="" note="" text="" list inst_file
  local version_re='"version"[[:space:]]*:[[:space:]]*"([^"]*)"'
  local entry_re='"optivem@claude-skills"[[:space:]]*:[[:space:]]*\[[[:space:]]*\{([^{}]*)\}'
  STALE=""
  root="${root//"$bs"//}"  # Windows paths may arrive with backslashes
  [ -n "$root" ] && [ -n "$session" ] || return 0
  case "$root" in */plugins/cache/*) ;; *) return 0 ;; esac
  copy="${root%/}"; copy="${copy##*/}"
  marker="${TMPDIR:-/tmp}/optivem-stale-hook-${session//[^A-Za-z0-9_-]/_}-${copy//[^A-Za-z0-9_.-]/_}"
  if [ -s "$marker" ]; then  # warned already: no jq reads
    IFS= read -r -d '' note 2>/dev/null <"$marker"
    while [[ "$note" == *$'\n' ]]; do note="${note%$'\n'}"; done
    STALE="again"$'\t'"$note"; return 0
  fi
  inst_file="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json"
  # The same version in both files, read by bash: not stale. Anything else is read again with jq.
  if [ -f "$root/.claude-plugin/plugin.json" ] && [ -f "$inst_file" ]; then
    IFS= read -r -d '' text <"$root/.claude-plugin/plugin.json"
    [[ "$text" =~ $version_re ]] && own="${BASH_REMATCH[1]}"
    IFS= read -r -d '' list <"$inst_file"
    [[ "$list" =~ $entry_re ]] && [[ "${BASH_REMATCH[1]}" =~ $version_re ]] && inst="${BASH_REMATCH[1]}"
    [ -n "$own" ] && [ "$own" = "$inst" ] && return 0
  fi
  own="$(jq -r '.version // empty' "$root/.claude-plugin/plugin.json" 2>/dev/null | tr -d '\r')"
  inst="$(jq -r '.plugins["optivem@claude-skills"][0].version // empty' "$inst_file" 2>/dev/null | tr -d '\r')"
  [ -n "$own" ] && [ -n "$inst" ] && [ "$own" != "$inst" ] || return 0
  # Only older than installed (a downgrade or a dev copy ahead of the registry is not stale).
  [ "$(printf '%s\n%s\n' "$own" "$inst" | sort -V | head -n1)" = "$own" ] || return 0
  # The same wording as version.sh --check: a warning, the work goes on (optivem/claude-skills#916, replacing the stop of
  # #639); a script-started run (OPTIVEM_RUN=script) keeps the stop line. No colour: the note goes into hook JSON.
  if [ "${OPTIVEM_RUN:-}" = script ]; then
    note="optivem: this session's guards still run the old plugin copy $own; $inst is installed. Run /reload-plugins (or /optivem:update, then /reload-plugins), then run this command again."
  else
    note="⚠ Warning: optivem: this session's guards still run the old plugin copy $own; $inst is installed. The work goes on; when convenient, run /reload-plugins (or /optivem:update, then /reload-plugins)."
  fi
  printf '%s\n' "$note" 2>/dev/null >"$marker" || true
  STALE="first"$'\t'"$note"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -u
  stale_hook "$@"
  [ -z "$STALE" ] || printf '%s\n' "$STALE"
  exit 0
fi
