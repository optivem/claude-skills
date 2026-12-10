#!/usr/bin/env bash
# Print the effective optivem plugin settings as JSON.
# Merge order (later wins, key by key): plugin defaults, ~/.claude/optivem.json, <repo>/.claude/optivem.json.
# Usage: config.sh [repo-dir]   (default: the current directory's repo)
#        config.sh --get <key> [repo-dir]   print one effective value (dots for nested keys, e.g. sonar.enabled);
#                                      empty for null or a missing key; objects and arrays as compact JSON
#        config.sh --validate <file>   check a settings file's keys and types against config/schema.json;
#                                      prints one line per error and exits 1, or exits 0 when valid
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ "${1:-}" = "--validate" ]; then
  f="${2:?usage: config.sh --validate <file>}"
  [ -f "$f" ] || { echo "optivem: $f not found" >&2; exit 1; }
  jq -e . "$f" >/dev/null 2>&1 || { echo "optivem: $f is not valid JSON" >&2; exit 1; }
  # Keys removed from the schema: a settings file that still has one gets this line, not "unknown key".
  removed='{"$.repoBoard": "removed: the plugin uses no GitHub project (optivem/claude-skills#281); delete it, or run /optivem:migrate",
    "$.dependencyBoard": "removed: the plugin uses no GitHub project; /optivem:board --workspace is the cross-repo view (optivem/claude-skills#281); delete it, or run /optivem:migrate",
    "$.statusSource":"removed: ticket status is the GitHub native issue status (optivem/claude-skills#259); delete it, or run /optivem:migrate",
    "$.statuses": "removed: the statuses are the GitHub native ones (Backlog, Todo, In progress, In review, Done), not settings (optivem/claude-skills#259); delete it, or run /optivem:migrate",
    "$.strategyRepo": "removed in 2.26.0: run records go to homeRepo (set it to the same repo, or the repo for run records); strategy tickets are routed by your CLAUDE.md or create --repo; delete it, or run /optivem:setup"}'
  errs="$(jq -r --slurpfile s "$here/../config/schema.json" --argjson removed "$removed" '
    def jtype: if type == "number" and . == floor then ["integer", "number"] else [type] end;
    def check($v; $s; $p):
      ( if $s.enum and ($s.enum | index([$v]) | not) then "\($p): \($v | tojson) is not one of \($s.enum | map(tojson) | join(", "))" else empty end ),
      ( if $s.type then ($s.type | if type == "array" then . else [.] end) as $t
          | if ($v | jtype) - ($v | jtype - $t) == [] then "\($p): \($v | tojson) is not \($t | join(" or "))" else empty end
        else empty end ),
      ( if ($v | type) == "number" and $s.minimum and $v < $s.minimum then "\($p): \($v) is below \($s.minimum)" else empty end ),
      ( if ($v | type) == "string" and $s.pattern and ($v | test($s.pattern) | not) then "\($p): \($v | tojson) does not match \($s.pattern)" else empty end ),
      ( if ($v | type) == "object" and ($s.properties or $s.additionalProperties == false) then
          $v | to_entries[] | .key as $k
          | if $s.properties[$k] then check(.value; $s.properties[$k]; "\($p).\($k)")
            elif $removed["\($p).\($k)"] then "\($p).\($k): \($removed["\($p).\($k)"])"
            elif $s.additionalProperties == false then "\($p): unknown key \($k | tojson)"
            else empty end
        else empty end ),
      ( if ($v | type) == "array" and $s.items then $v | to_entries[] | check(.value; $s.items; "\($p)[\(.key)]") else empty end );
    check(.; $s[0]; "$")' "$f")"
  [ -z "$errs" ] || { printf 'optivem: %s does not match config/schema.json:\n%s\n' "$f" "$errs" >&2; exit 1; }
  exit 0
fi
key=""
if [ "${1:-}" = "--get" ]; then
  key="${2:?usage: config.sh --get <key> [repo-dir]}"; shift 2
  [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$ ]] || { echo "optivem: bad key '$key' (letters, digits, _ and dots)" >&2; exit 2; }
fi
repo="$(git -C "${1:-.}" rev-parse --show-toplevel 2>/dev/null || true)"
for f in "$here/../config/defaults.json" "$HOME/.claude/optivem.json" "${repo:+$repo/.claude/optivem.json}"; do
  if [ -n "$f" ] && [ -f "$f" ]; then
    jq -e 'type == "object"' "$f" >/dev/null || { echo "optivem: $f is not a JSON object" >&2; exit 1; }
    cat "$f"
  else
    echo '{}'
  fi
done | jq -s '.[0] * .[1] * .[2] | del(."$schema")' | if [ -n "$key" ]; then
  jq -r --arg k "$key" 'getpath($k | split(".")) | if . == null then empty elif type == "object" or type == "array" then tojson else tostring end' | tr -d '\r'
else cat; fi
