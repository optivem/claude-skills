#!/usr/bin/env bash
# The download-and-run deny list (optivem/claude-skills#279): permission rules that refuse shell commands which download
# and execute code (an obfuscated `iex (irm ...)` one-liner, `curl ... | bash`), the kind of command a bait comment on an
# issue tells a reader to paste. The list lives in one place, config/deny-rules.json; /optivem:setup writes it into the
# user settings and preflight.sh reports when it is missing.
#
# Usage: deny-rules.sh --list       print every rule, one per line
#        deny-rules.sh --missing    print the rules ~/.claude/settings.json (permissions.deny) lacks, one per line; nothing: all there
#        deny-rules.sh --write      merge the missing rules into permissions.deny of ~/.claude/settings.json (creates the
#                                   file; de-duplicated; every other key and the user's own entries are kept; idempotent)
# Accepted limits (optivem/claude-skills#293): the Bash rules are plain substring matches, so a harmless line that merely
# contains `DownloadString` or `Invoke-Expression` (a grep, a commit message) is refused too: the rules are a backstop, the
# precise check is hooks guard-shell.sh. `PowerShell(*-EncodedCommand*)` refuses every encoded command although the guard
# decodes and checks them: stricter on purpose, since the guard may be a stale copy. If Claude Code splits a pipeline on `|`
# before matching, the `curl ... | bash` rules never match (unverified offline); they are harmless then, and the guard,
# which sees the whole line, still blocks it. A UTF-8 BOM in settings.json is read fine by jq (tested).
# Exit codes: 0 ok, 1 settings.json is not valid JSON (left as it is) or jq is missing, 2 bad arguments.
# The settings file is ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json. Needs jq. Tests: scripts/tests/deny-rules.test.sh.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rules_file="$here/../config/deny-rules.json"
settings="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json"
# A symlinked settings.json (dotfiles) is written through, not replaced by a regular file.
if [ -L "$settings" ]; then settings="$(readlink -f "$settings")" || { echo "optivem: can't resolve the symlink $settings" >&2; exit 1; }; fi

command -v jq >/dev/null || { echo "optivem: jq is needed to read the deny list" >&2; exit 1; }
[ -f "$rules_file" ] || { echo "optivem: $rules_file is missing; reinstall the plugin" >&2; exit 1; }

list() { jq -r '.[]' "$rules_file" | tr -d '\r'; }
missing() {
  local have=""
  if [ -s "$settings" ]; then
    have="$(jq -r '(.permissions.deny // [])[]' "$settings" | tr -d '\r')" \
      || { echo "optivem: can't read permissions.deny in $settings (not valid JSON, or not a list); left as it is" >&2; return 1; }
  fi
  while IFS= read -r r; do grep -qxF -- "$r" <<<"$have" || echo "$r"; done < <(list)
}

case "${1:-}" in
  --list) list ;;
  --missing) missing ;;
  --write)
    mkdir -p "$(dirname "$settings")"
    [ -s "$settings" ] || echo '{}' > "$settings"
    jq -e . "$settings" >/dev/null 2>&1 || { echo "optivem: $settings is not valid JSON; left as it is" >&2; exit 1; }
    tmp="$settings.optivem.$$.tmp"
    if ! jq --slurpfile r "$rules_file" '.permissions.deny = (reduce $r[0][] as $x ((.permissions.deny // []); if index($x) != null then . else . + [$x] end))' "$settings" > "$tmp"; then
      rm -f "$tmp"
      echo "optivem: couldn't add the deny rules to $settings (permissions or permissions.deny has an unexpected shape); left as it is" >&2
      exit 1
    fi
    mv "$tmp" "$settings"  # atomic: a crash never leaves a half-written settings.json
    echo "optivem: download-and-run deny rules are in $settings"
    ;;
  *) echo "Usage: deny-rules.sh --list | --missing | --write" >&2; exit 2 ;;
esac
