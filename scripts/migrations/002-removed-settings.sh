#!/usr/bin/env bash
# Migration: drop the removed settings keys (repoBoard, dependencyBoard, statusSource, statuses) from the settings files
# Called by migrate.sh as: 002-removed-settings.sh check|show|apply <owner/repo> <clone>
# GitHub Projects are gone from the plugin (optivem/claude-skills#281) and ticket status is the native issue status
# (#259), so these keys only make `config.sh --validate` fail. Pending while ~/.claude/optivem.json
# ($OPTIVEM_USER_SETTINGS) or <clone>/.claude/optivem.json has one of them; apply rewrites each file without them
# (every other key and the order kept). check: exit 0 pending, 1 none, 3 error (a file that is not valid JSON).
set -uo pipefail
cmd="${1:?usage: 002-removed-settings.sh check|show|apply <owner/repo> <clone>}" clone="${3:?clone}"
keys='["repoBoard", "dependencyBoard", "statusSource", "statuses"]'
files=("${OPTIVEM_USER_SETTINGS:-$HOME/.claude/optivem.json}" "$clone/.claude/optivem.json")

found=() rc=0
for f in "${files[@]}"; do
  [ -f "$f" ] || continue
  have="$(jq -r --argjson k "$keys" '[keys_unsorted[] | select(IN($k[]))] | join(", ")' "$f" 2>/dev/null | tr -d '\r')" \
    || { echo "$f is not valid JSON; fix it by hand" >&2; exit 3; }
  [ -z "$have" ] || found+=("$f: $have")
  if [ -n "$have" ] && [ "$cmd" = apply ]; then
    tmp="$(mktemp)"
    if jq --argjson k "$keys" 'with_entries(select(.key | IN($k[]) | not))' "$f" >"$tmp" && mv "$tmp" "$f"; then
      echo "dropped $have from $f"
    else rm -f "$tmp"; echo "could not rewrite $f" >&2; rc=3; fi
  fi
done
case "$cmd" in
  check) [ "${#found[@]}" -gt 0 ] || exit 1; echo "removed keys left in ${#found[@]} file(s): $(printf '%s; ' "${found[@]}" | sed 's/; $//')" ;;
  show) for x in "${found[@]}"; do echo "drop from ${x%%: *}: ${x#*: }"; done ;;
esac
exit "$rc"
