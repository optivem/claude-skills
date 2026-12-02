#!/usr/bin/env bash
# Show the installed optivem plugin version and the latest version on main, or update the plugin.
# The installed version is this copy's .claude-plugin/plugin.json (the plugin cache, when run as a skill).
# The latest version is the same file on the main branch of the manifest's `repository`.
# Usage: version.sh           print installed=<v>, latest=<v>, status=up-to-date|update-available
#        version.sh update    update the marketplace and the plugin; then run /reload-plugins
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
manifest="$here/../.claude-plugin/plugin.json"

usage() { echo "Usage: version.sh [update]" >&2; exit 2; }

# jq on Windows ends lines with CRLF; strip the CR so values compare and build URLs cleanly.
jqr() { jq -er "$@" | tr -d '\r'; }

check() {
  local installed repo raw url latest
  installed="$(jqr '.version' "$manifest")" || { echo "optivem: no version in $manifest" >&2; exit 1; }
  repo="$(jqr '.repository' "$manifest")" || { echo "optivem: no repository in $manifest" >&2; exit 1; }
  url="$(printf '%s' "$repo" | sed -E 's#^https://github\.com/([^/]+/[^/.]+)(\.git)?/?$#https://raw.githubusercontent.com/\1/main/.claude-plugin/plugin.json#')"
  case "$url" in
    https://raw.githubusercontent.com/*) ;;
    *) echo "optivem: repository '$repo' in $manifest is not a github.com URL; cannot find the latest version" >&2; exit 1 ;;
  esac
  raw="$(curl -fsSL "$url")" || { echo "optivem: could not fetch $url (check your network connection, or that the repository is public)" >&2; exit 1; }
  latest="$(printf '%s' "$raw" | jqr '.version')" || { echo "optivem: no version in $url (the manifest on main may be malformed)" >&2; exit 1; }
  echo "installed=$installed"
  echo "latest=$latest"
  if [ "$installed" = "$latest" ]; then echo "status=up-to-date"; else echo "status=update-available"; fi
}

update() {
  claude plugin marketplace update claude-skills || { echo "optivem: 'claude plugin marketplace update claude-skills' failed" >&2; exit 1; }
  claude plugin update optivem@claude-skills || { echo "optivem: 'claude plugin update optivem@claude-skills' failed" >&2; exit 1; }
  echo "Updated. Run /reload-plugins to load the new version."
}

case "$#:${1:-}" in
  0:) check ;;
  1:update) update ;;
  *) usage ;;
esac
