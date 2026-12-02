#!/usr/bin/env bash
# Show the installed optivem plugin version and the latest version on main, or update the plugin.
# The installed version is this copy's .claude-plugin/plugin.json (the plugin cache, when run as a skill).
# The latest version is the same file at the current commit of main in the manifest's `repository` (read by SHA, so a CDN-cached copy is never used).
# Usage: version.sh           print installed=<v>, latest=<v>, status=up-to-date|update-available
#        version.sh update    update the plugin, print old=<v>, installed=<v>, new_settings=<keys> (if any); then run /reload-plugins
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
manifest="$here/../.claude-plugin/plugin.json"

usage() { echo "Usage: version.sh [update]" >&2; exit 2; }

# jq on Windows ends lines with CRLF; strip the CR so values compare and build URLs cleanly.
jqr() { jq -er "$@" | tr -d '\r'; }

check() {
  local installed repo slug sha raw url latest
  installed="$(jqr '.version' "$manifest")" || { echo "optivem: no version in $manifest" >&2; exit 1; }
  repo="$(jqr '.repository' "$manifest")" || { echo "optivem: no repository in $manifest" >&2; exit 1; }
  slug="$(printf '%s' "$repo" | sed -nE 's#^https://github\.com/([^/]+/[^/.]+)(\.git)?/?$#\1#p')"
  [ -n "$slug" ] || { echo "optivem: repository '$repo' in $manifest is not a github.com URL; cannot find the latest version" >&2; exit 1; }
  # raw.githubusercontent.com caches a branch URL for minutes after a push, so read main's current
  # commit first (ls-remote is not cached) and fetch the manifest at that commit.
  sha="$(GIT_TERMINAL_PROMPT=0 git ls-remote "https://github.com/$slug.git" refs/heads/main | cut -f1)" \
    || { echo "optivem: 'git ls-remote https://github.com/$slug.git' failed (check your network connection, or that the repository is public)" >&2; exit 1; }
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "optivem: no main branch found in https://github.com/$slug.git; cannot find the latest version" >&2; exit 1; }
  url="https://raw.githubusercontent.com/$slug/$sha/.claude-plugin/plugin.json"
  raw="$(curl -fsSL "$url")" || { echo "optivem: could not fetch $url (check your network connection, or that the repository is public)" >&2; exit 1; }
  latest="$(printf '%s' "$raw" | jqr '.version')" || { echo "optivem: no version in $url (the manifest on main may be malformed)" >&2; exit 1; }
  echo "installed=$installed"
  echo "latest=$latest"
  if [ "$installed" = "$latest" ]; then echo "status=up-to-date"; else echo "status=update-available"; fi
}

# `claude plugin update` is the step that bumps the installed plugin: it refreshes the marketplace clone,
# then installs the plugin if the marketplace's version is newer. `claude plugin marketplace update` alone only
# refreshes the catalog and leaves the installed version as it was.
# Prints old=<v>, installed=<v> (from `claude plugin list`), and new_settings=<keys> when the new
# config/defaults.json has keys this copy's doesn't.
update() {
  local id="optivem@claude-skills" out old new list path added
  claude plugin marketplace update claude-skills >/dev/null || { echo "optivem: 'claude plugin marketplace update claude-skills' failed" >&2; exit 1; }
  out="$(claude plugin update "$id" --json | tr -d '\r')" || { echo "optivem: 'claude plugin update $id' failed: $out" >&2; exit 1; }
  old="$(printf '%s' "$out" | jq -r '.oldVersion // empty')"
  list="$(claude plugin list --json | tr -d '\r')" || { echo "optivem: 'claude plugin list --json' failed" >&2; exit 1; }
  new="$(printf '%s' "$list" | jq -er --arg id "$id" '.[] | select(.id == $id) | .version')" || { echo "optivem: $id is not in 'claude plugin list'" >&2; exit 1; }
  path="$(printf '%s' "$list" | jq -r --arg id "$id" '.[] | select(.id == $id) | .installPath' | tr '\\' '/')"
  echo "old=${old:-unknown}"
  echo "installed=$new"
  settings_keys() { jq -r '[paths(type != "object" and type != "array") | map(tostring) | join(".")] | .[]' "$1" | tr -d '\r' | sort; }
  if [ -f "$here/../config/defaults.json" ] && [ -f "$path/config/defaults.json" ]; then
    added="$(comm -13 <(settings_keys "$here/../config/defaults.json") <(settings_keys "$path/config/defaults.json") | paste -sd, -)"
    [ -n "$added" ] && echo "new_settings=$added"
  fi
  echo "Run /reload-plugins to load the new version."
}

case "$#:${1:-}" in
  0:) check ;;
  1:update) update ;;
  *) usage ;;
esac
