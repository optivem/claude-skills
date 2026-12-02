#!/usr/bin/env bash
# Print the effective optivem plugin settings as JSON.
# Merge order (later wins, key by key): plugin defaults, ~/.claude/optivem.json, <repo>/.claude/optivem.json.
# Usage: config.sh [repo-dir]   (default: the current directory's repo)
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(git -C "${1:-.}" rev-parse --show-toplevel 2>/dev/null || true)"
for f in "$here/../config/defaults.json" "$HOME/.claude/optivem.json" "${repo:+$repo/.claude/optivem.json}"; do
  if [ -n "$f" ] && [ -f "$f" ]; then
    jq -e 'type == "object"' "$f" >/dev/null || { echo "optivem: $f is not a JSON object" >&2; exit 1; }
    cat "$f"
  else
    echo '{}'
  fi
done | jq -s '.[0] * .[1] * .[2] | del(."$schema")'
