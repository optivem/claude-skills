#!/usr/bin/env bash
# Print the plugin's commands, one line each, generated from every skill's SKILL.md frontmatter, then which one to use
# when (optivem/claude-skills#265). Reads only local files: no gh, no network.
#
# Usage: help.sh [--markdown] [--root <plugin dir>]
#   --markdown   print the README commands table (header and one row per command) instead
#   --root       the plugin folder (default: the folder above this script)
# A line is `/optivem:<name>  <what it is for>  (<flags>)`: the text is the description up to its first " - ", else its
# first sentence; the flags are the `--flags` named in `argument-hint`. Skills are listed in the order of the areas in
# .claude-plugin/plugin.json, then by name. Exit codes: 0 ok, 1 a skill folder without a SKILL.md or a description,
# 2 bad arguments.
set -euo pipefail

usage() { sed -n '5,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
markdown=0; root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
while [ $# -gt 0 ]; do
  case "$1" in
    --markdown) markdown=1; shift ;;
    --root) [ $# -ge 2 ] || usage; root="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ -d "$root/skills" ] || { echo "help.sh: no skills/ folder in $root" >&2; exit 2; }

# Frontmatter value of key $1 in file $2 (one line; surrounding quotes removed).
field() {
  awk -v k="$1" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
    NR > 1 && index($0, k ":") == 1 { v = substr($0, length(k) + 2); sub(/^[ \t]+/, "", v); sub(/[ \t\r]+$/, "", v)
      if (v ~ /^".*"$/ || v ~ /^'\''.*'\''$/) v = substr(v, 2, length(v) - 2); print v; exit }' "$2"
}

# Areas: as listed in plugin.json ("./skills/<area>/"), then any other area folder.
areas="$(grep -o '"\./skills/[^"/]*/\{0,1\}"' "$root/.claude-plugin/plugin.json" 2>/dev/null | sed 's#^"\./skills/##; s#/\{0,1\}"$##' || true)"
for d in "$root"/skills/*/; do
  a="$(basename "$d")"; grep -qx "$a" <<<"$areas" || areas="$areas"$'\n'"$a"
done

names=(); texts=(); flags=(); missing=0
while IFS= read -r area; do
  [ -n "$area" ] && [ -d "$root/skills/$area" ] || continue
  for dir in "$root/skills/$area"/*/; do
    [ -d "$dir" ] || continue
    f="$dir/SKILL.md"; folder="$(basename "$dir")"
    if [ ! -f "$f" ]; then echo "help.sh: skills/$area/$folder has no SKILL.md" >&2; missing=1; continue; fi
    desc="$(field description "$f")"
    if [ -z "$desc" ]; then echo "help.sh: skills/$area/$folder/SKILL.md has no description" >&2; missing=1; continue; fi
    name="$(field name "$f")"; name="${name:-$folder}"
    case "$desc" in
      *" - "*) text="${desc%% - *}" ;;
      *". "*) text="${desc%%. *}" ;;
      *) text="${desc%.}" ;;
    esac
    hint="$(field argument-hint "$f")"
    fl="$(grep -oE -- '--[a-z][a-z-]*' <<<"$hint" | awk '!seen[$0]++' | paste -sd' ' - || true)"
    names+=("$name"); texts+=("$text"); flags+=("$fl")
  done
done <<<"$areas"
[ "$missing" -eq 0 ] || exit 1

if [ "$markdown" -eq 1 ]; then
  printf '| Command | What it does |\n|---|---|\n'
  for i in "${!names[@]}"; do
    bs='\|'; t="${texts[$i]//|/$bs}"
    if [ -n "${flags[$i]}" ]; then t="$t; \`${flags[$i]// /\`, \`}\`"; fi
    printf '| `/optivem:%s` | %s |\n' "${names[$i]}" "$t"
  done
  exit 0
fi

for i in "${!names[@]}"; do
  if [ -n "${flags[$i]}" ]; then
    printf '/optivem:%-16s %s  (%s)\n' "${names[$i]}" "${texts[$i]}" "${flags[$i]}"
  else
    printf '/optivem:%-16s %s\n' "${names[$i]}" "${texts[$i]}"
  fi
done
cat <<'WHEN'

Which one when:
  An idea, bug, failure or hand-off       /optivem:create
  Just talk, the ideas become tickets      /optivem:create --ideas
  A new product: idea to use case diagram /optivem:kickoff
  Cover a legacy app with tests           /optivem:characterize
  Sort the backlog, set priorities         /optivem:triage
  Decisions and questions, get it ready    /optivem:refine
  Review mockups from your phone           /optivem:mobile-review [off]
  Review one repo's screens and UI code    /optivem:ux-review [--look | --reuse]
  Get red pipelines green, with you        /optivem:fix-pipelines
  Watch running pipelines                  /optivem:monitor
  Do the work (unattended)                 /optivem:implement
  Where things stand (started work)        /optivem:progress
  Where given tickets stand                /optivem:progress <ref>...
  Find a ticket by words                   /optivem:search <words>
  One pipeline run, in detail              /optivem:fix-pipelines --run <id|url>
  Things only you can do                   /optivem:unblock
  Delete leftover clones and branches      /optivem:cleanup
  Save work / end the session              /optivem:commit, /optivem:wrap-up
  Pull and push without committing         /optivem:sync [--all]
  Add or remove a repo in the workspace    /optivem:workspace
  A problem with the plugin                /optivem:plugin-feedback
  Settings, version, update                /optivem:setup, /optivem:version, /optivem:update
  Open or stop the all-day windows         /optivem:start, /optivem:stop
  Start, list or stop the scheduled loops  /optivem:setup --loops [list | remove]
WHEN
