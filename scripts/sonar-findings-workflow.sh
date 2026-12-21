#!/usr/bin/env bash
# Render templates/workflows/sonar-findings.yml for a repo (the caller of optivem/actions file-sonar-findings,
# optivem/claude-skills#619): workflow_run.workflows gets the names of the repo's workflows that run the SonarCloud scan
# (each .github/workflows/*.yml|yaml with a scanner step outside comments, its top-level `name:`, else its path; reusable
# `workflow_call`-only ones left out, they never run on their own), project-keys the SonarCloud keys the repo publishes to
# (`sonar.projectKey` and `/k:` in tracked properties, workflow, build and scanner-script files), min-severity the repo's
# `sonar.minSeverity` (left out at INFO, the action's default). The intake is the P3 label alone: no
# project input and no board token (optivem/claude-skills#281; no native status counts as backlog). Then lints the result: actionlint when
# installed, else a YAML parse (python3 with PyYAML), else says it was not linted.
#
# Usage: sonar-findings-workflow.sh [--write | --check] [repo-dir]
#   (default)  print the rendered file on stdout (for setup's confirmed diff)
#   --write    write it to <repo>/.github/workflows/sonar-findings.yml (a refresh rewrites an existing one)
#   --check    read only, one line: `off` (`sonar.enabled` is not true: no caller needed), `missing` (no caller),
#              `stale missing=<names> unwatched=<names> unlisted=<keys>` (a watched workflow no longer exists, a scan
#              workflow is not watched, or a project key is not listed; JSON lists; `stale unreadable (...)`: no names or
#              no keys found in the caller) or `ok`. A sonar-findings.yaml counts as the caller too.
#   repo-dir   the clone (default: the current directory's repo)
# stderr (render and write): `workflows: <names as JSON>`, `keys: <keys as JSON>` (or a warn line each when none is
# found: the placeholder stays), `intake: labels`, and `lint: <tool> ok|failed|skipped`.
#
# Exit codes: 0 ok, 1 error or lint failed (nothing written), 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tpl="$here/../templates/workflows/sonar-findings.yml"

usage() { sed -n '12,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

mode=render dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --write) mode="write"; shift ;;
    --check) mode="check"; shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$dir" ] || usage; dir="$1"; shift ;;
  esac
done
top="$(git -C "${dir:-.}" rev-parse --show-toplevel 2>/dev/null)" \
  || { echo "optivem: '${dir:-.}' is not a git clone" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "optivem: jq is not installed" >&2; exit 1; }
dest="$top/.github/workflows/sonar-findings.yml"
[ ! -f "$dest" ] && [ -f "${dest%.yml}.yaml" ] && dest="${dest%.yml}.yaml"

# Only `on: workflow_call`: a reusable workflow. Reads `on: x`, `on: [x, y]`, `on: {x: ..., y: ...}` and an on:
# block at any indent (its keys are the lines at the first child's indent).
reusable_only() { # <file>
  tr -d '\r' <"$1" | awk '
    function key(k) { sub(/^[[:space:]]+/, "", k); sub(/[[:space:]]*:.*$/, "", k); gsub(/["'"'"']/, "", k); if (k == "") return; seen=1; if (k != "workflow_call") other=1 }
    /^"?on"?:[[:space:]]*[^[:space:]#]/ {
      v=$0; sub(/^"?on"?:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v)
      if (v ~ /^\{/) {
        d=0; k=""; inkey=1
        for (i=1; i<=length(v); i++) { c=substr(v, i, 1)
          if (c == "{" || c == "[") { d++; if (d == 1) { k=""; inkey=1 }; continue }
          if (c == "}" || c == "]") { if (d == 1 && inkey) key(k); d--; continue }
          if (d == 1 && c == ",") { if (inkey) key(k); k=""; inkey=1; continue }
          if (d == 1 && c == ":") { if (inkey) key(k); inkey=0; continue }
          if (d == 1 && inkey) k=k c }
      } else { gsub(/[][ ]/, "", v); n=split(v, a, ","); for (i=1; i<=n; i++) key(a[i]) }
      exit }
    /^"?on"?:/ { inon=1; next }
    inon && /^[^[:space:]#]/ { exit }
    inon && /^[[:space:]]+[A-Za-z_"'"'"']/ { match($0, /^[[:space:]]+/); if (!ind) ind=RLENGTH; if (RLENGTH == ind) key($0) }
    END { exit (seen && !other) ? 0 : 1 }'
}

# The value of a YAML scalar (one line, after the key): a quoted one up to its closing quote (a JSON string
# for "...", so escapes decode), else up to a comment.
scalar() {
  local v="$1"
  case "$v" in
    \"*) v="$(sed -E 's/^("([^"\]|\.)*").*$/\1/' <<<"$v")"; jq -r . <<<"$v" 2>/dev/null || printf '%s\n' "$v" ;;
    \'*) v="${v#\'}"; v="${v%%\'*}"; printf '%s\n' "$v" ;;
    *) sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//' <<<"$v" ;;
  esac
}

# A scanner step outside comments: the SonarScanner CLI, the .NET scanner, the Gradle or Maven task, the scan actions,
# or a repo's own sonar-scan action or run-sonar script, or a `gh optivem sonar -c <config>` step (optivem/claude-skills#842).
scan_re='sonar[-_]?scan|sonarcloud-github-action|sonarqube-scan-action|run-sonar|gradlew[^#]*[[:space:]]sonar([[:space:]]|$)|sonar:sonar|gh[[:space:]]+optivem[[:space:]]+sonar([[:space:]]|$)'

# The repo's scan workflow names, as a sorted JSON list.
names=()
shopt -s nullglob
for f in "$top"/.github/workflows/*.yml "$top"/.github/workflows/*.yaml; do
  case "${f##*/}" in sonar-findings.yml|sonar-findings.yaml) continue ;; esac
  tr -d '\r' <"$f" | sed -E '/^[[:space:]]*#/d' | grep -q -i -E "$scan_re" || continue
  reusable_only "$f" && continue
  n="$(tr -d '\r' <"$f" | sed -nE 's/^name:[[:space:]]*//p' | head -1)"
  n="$(scalar "$n")"
  [ -n "$n" ] || n=".github/workflows/${f##*/}"
  names+=("$n")
done
if [ ${#names[@]} -gt 0 ]; then list="$(printf '%s\n' "${names[@]}" | jq -R . | jq -sc 'unique')"; else list='[]'; fi

# The project keys the repo publishes to: `sonar.projectKey=X`, `: X`, `', 'X'`, `>X<` and the .NET scanner's `/k:X`,
# in tracked (or new, not ignored) files of the kinds that configure a scan; a key built from a variable is skipped.
keys="$(git -C "$top" grep -h -I -o --untracked -E 'sonar\.projectKey["'"'"'>]?[[:space:]]*[=:,>][[:space:]]*["'"'"']?[^"'"'"'[:space:]<),\\]+|/k:["'"'"']?[^"'"'"'[:space:]\\]+' \
  -- sonar-project.properties .sonarcloud.properties '*/sonar-project.properties' '.github/workflows/*.yml' '.github/workflows/*.yaml' \
     '*.gradle' '*.gradle.kts' 'pom.xml' '*/pom.xml' 'package.json' '*/package.json' '*.csproj' '*.props' '*.sh' '*.ps1' 2>/dev/null \
  | tr -d '\r' | sed -E 's#^/k:["'"'"']?##; s#^sonar\.projectKey["'"'"'>]?[[:space:]]*[=:,>][[:space:]]*["'"'"']?##' \
  | grep -v -E '[$%{}]' | grep -E '^[A-Za-z0-9_.:-]+$' | jq -R . | jq -sc 'unique')"
[ -n "$keys" ] || keys='[]'
# A `gh optivem sonar -c <config>` step scans the projects its gh-optivem config names: their `sonar-project:` keys, read
# from each config a workflow step (outside comments) passes with -c or --config, relative to the clone (optivem/claude-skills#842).
# A step's line continuations (`\` at the end of a line) are joined first, so `-c` may sit on the next line. A config
# that cannot be read (a variable path, a file missing in the clone, no `sonar-project:` in it) is named in a `warn` line
# on stderr, never skipped silently: the caller would be generated with fewer keys.
ckeys='[]'
for f in "$top"/.github/workflows/*.yml "$top"/.github/workflows/*.yaml; do
  [ -f "$f" ] || continue
  case "${f##*/}" in sonar-findings.yml|sonar-findings.yaml) continue ;; esac
  steps="$(tr -d '\r' <"$f" | sed -E '/^[[:space:]]*#/d' | sed -e ':a' -e '/\\$/{N;s/\\\n[[:space:]]*/ /;ta' -e '}' | grep -o -E 'gh[[:space:]]+optivem[[:space:]]+sonar([[:space:]][^#|&;]*)?$|gh[[:space:]]+optivem[[:space:]]+sonar([[:space:]][^#|&;]*)?' || true)"
  [ -n "$steps" ] || continue
  wf="${f#"$top"/}"
  while IFS= read -r st; do
    [ -n "$st" ] || continue
    c="$(grep -o -E '(-c|--config)[[:space:]=]+[^[:space:]]+' <<<"$st" | head -n1 | sed -E 's/^(-c|--config)[[:space:]=]+//; s/^["'"'"']//; s/["'"'"']$//')"
    if [ -z "$c" ]; then echo "warn config: $wf runs gh optivem sonar without -c <config>: its project keys are not read" >&2; continue; fi
    if [[ "$c" == *'$'* ]]; then echo "warn config: $wf passes the config '$c' through a variable: its project keys are not read (list them in a literal path)" >&2; continue; fi
    if [ ! -f "$top/$c" ]; then echo "warn config: $wf names the config '$c', which is not in the clone: its project keys are not read" >&2; continue; fi
    k="$(tr -d '\r' <"$top/$c" | sed -nE 's/^[[:space:]]*sonar-project:[[:space:]]*["'"'"']?([A-Za-z0-9_.:-]+)["'"'"']?[[:space:]]*(#.*)?$/\1/p' | jq -R . | jq -sc 'unique')"
    if [ "$k" = '[]' ]; then echo "warn config: $wf names the config '$c', which has no sonar-project: line: its project keys are not read" >&2; continue; fi
    ckeys="$(jq -nc --argjson a "$ckeys" --argjson b "$k" '$a + $b | unique')"
  done <<<"$(printf '%s\n' "$steps" | sort -u)"
done
[ "$ckeys" = '[]' ] || keys="$(jq -nc --argjson a "$keys" --argjson b "$ckeys" '$a + $b | unique')"

if [ "$mode" = check ]; then
  [ "$(bash "$here/config.sh" --get sonar.enabled "$top" 2>/dev/null | tr -d '\r')" = true ] || { echo off; exit 0; }
  [ -f "$dest" ] || { echo missing; exit 0; }
  # The watched names, one per line: a flow list `workflows: [...]`, a block list under `workflows:` at any indent,
  # or a single scalar.
  items="$(tr -d '\r' <"$dest" | awk '
    function out(x) { sub(/^[[:space:]]+/, "", x); sub(/[[:space:]]+$/, "", x); if (x != "") print x }
    !w && /^[[:space:]]+workflows:/ {
      w=1; match($0, /^[[:space:]]+/); wind=RLENGTH
      v=$0; sub(/^[[:space:]]+workflows:[[:space:]]*/, "", v)
      if (v ~ /^\[/) {
        q=""; x=""
        for (i=2; i<=length(v); i++) { c=substr(v, i, 1)
          if (q != "") { x=x c; if (c == q && !(q == "\"" && substr(v, i-1, 1) == "\\")) q=""; continue }
          if (c == "\"" || c == "'"'"'") { q=c; x=x c; continue }
          if (c == ",") { out(x); x=""; continue }
          if (c == "]") { out(x); x=""; break }
          x=x c }
        exit }
      sub(/[[:space:]]+#.*$/, "", v)
      if (v != "") { out(v); exit }
      blk=1; next }
    blk && /^[[:space:]]*(#.*)?$/ { next }
    blk { match($0, /^[[:space:]]*/); if (RLENGTH < wind || ($0 !~ /^[[:space:]]*- / && RLENGTH <= wind)) exit
          if ($0 ~ /^[[:space:]]*- /) { v=$0; sub(/^[[:space:]]*- [[:space:]]*/, "", v); out(v) } }')"
  wl="$(while IFS= read -r it; do [ -n "$it" ] && scalar "$it"; done <<<"$items" | jq -R . | jq -sc 'map(select(. != "")) | unique')"
  # The listed keys: `project-keys:` inline (comma-separated) or a block scalar (| or >) below it.
  kl="$(tr -d '\r' <"$dest" | awk '
    !k && /^[[:space:]]+project-keys:/ {
      k=1; match($0, /^[[:space:]]+/); kind=RLENGTH
      v=$0; sub(/^[[:space:]]+project-keys:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v)
      if (v !~ /^[|>]/) { print v; exit }
      next }
    k && /^[[:space:]]*$/ { next }
    k { match($0, /^[[:space:]]*/); if (RLENGTH <= kind) exit; print }' \
    | tr ',' '\n' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//; s/^["'"'"']//; s/["'"'"']$//' | jq -R . | jq -sc 'map(select(. != "")) | unique')"
  if [ "$wl" = '[]' ]; then echo "stale unreadable (no workflow_run.workflows names in ${dest#"$top"/})"; exit 0; fi
  if [ "$kl" = '[]' ]; then echo "stale unreadable (no project-keys in ${dest#"$top"/})"; exit 0; fi
  gone="$(jq -nc --argjson w "$wl" --argjson c "$list" '$w - $c')"
  new="$(jq -nc --argjson w "$wl" --argjson c "$list" '$c - $w')"
  unl="$(jq -nc --argjson l "$kl" --argjson k "$keys" '$k - $l')"
  # No scan workflow found at all (e.g. an automatic analysis): the watched names can't be checked, only the keys.
  [ "$list" = '[]' ] && gone='[]'
  if [ "$gone" = '[]' ] && [ "$new" = '[]' ] && [ "$unl" = '[]' ]; then echo ok
  else echo "stale missing=$gone unwatched=$new unlisted=$unl"; fi
  exit 0
fi

[ -f "$tpl" ] || { echo "optivem: template not found: $tpl" >&2; exit 1; }
if [ "$list" = '[]' ]; then
  list='["commit-stage"]'
  echo "warn workflows: no workflow in .github/workflows runs the SonarCloud scan; the \"commit-stage\" placeholder stays (edit workflow_run.workflows)" >&2
else
  echo "workflows: $list" >&2
fi
if [ "$keys" = '[]' ]; then
  klines="            <organization>_<project>"
  echo "warn keys: no sonar.projectKey or /k: found; the <organization>_<project> placeholder stays (edit project-keys)" >&2
else
  klines="$(jq -r '.[] | "            " + .' <<<"$keys")"
  echo "keys: $keys" >&2
fi

# The intake inputs, and the severity floor when it isn't the action's default.
with="          labels: P3"
sev="$(bash "$here/config.sh" --get sonar.minSeverity "$top" 2>/dev/null | tr -d '\r')"
case "$sev" in BLOCKER|CRITICAL|MAJOR|MINOR) with="$with
          min-severity: $sev" ;; esac
echo "intake: labels (P3; the issue's native status starts empty: backlog)" >&2

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
out="$tmp/sonar-findings.yml"
L="$list" K="$klines" W="$with" awk '
  !w && /^    workflows:/ { print "    workflows: " ENVIRON["L"] " # the workflows that run the SonarCloud scan"; w=1; next }
  !k && /^            <organization>_<project>$/ { print ENVIRON["K"]; k=1; next }
  !i && /^          labels:/ { print ENVIRON["W"]; i=1; next }
  { print }
  END { if (!w || !k || !i) exit 1 }' "$tpl" >"$out" \
  || { echo "optivem: the template has no workflow_run.workflows, project-keys or labels line" >&2; exit 1; }

# Lint.
if command -v actionlint >/dev/null 2>&1; then
  if res="$(actionlint "$out" 2>&1)"; then echo "lint: actionlint ok" >&2
  else echo "lint: actionlint failed" >&2; sed "s#$out#sonar-findings.yml#g" <<<"$res" >&2; exit 1; fi
elif command -v python3 >/dev/null 2>&1 && python3 -c 'import yaml' 2>/dev/null; then
  if res="$(python3 -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1])); assert isinstance(d, dict) and "jobs" in d' "$out" 2>&1)"; then
    echo "lint: yaml ok (actionlint not installed: https://github.com/rhysd/actionlint)" >&2
  else echo "lint: yaml failed" >&2; echo "$res" >&2; exit 1; fi
else
  echo "lint: skipped (neither actionlint nor python3 with PyYAML is installed)" >&2
fi

if [ "$mode" = write ]; then
  mkdir -p "${dest%/*}" && cp "$out" "$dest" || { echo "optivem: could not write $dest" >&2; exit 1; }
  echo "wrote $dest" >&2
else
  cat "$out"
fi
