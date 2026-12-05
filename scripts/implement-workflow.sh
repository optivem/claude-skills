#!/usr/bin/env bash
# Render templates/workflows/implement.yml for a repo: workflow_run.workflows gets the names of the repo's
# own pipeline workflows (each .github/workflows/*.yml|yaml's top-level `name:`, else its path, as GitHub names
# it), leaving out the optivem workflows (implement, acceptance-result, board-move, and the pre-2.0.0 implement-issues).
# Then lints the result: actionlint when installed, else a YAML parse (python3 with PyYAML), else says it was not linted.
#
# Usage: implement-workflow.sh [--write] [repo-dir]
#   (default)  print the rendered file on stdout (for setup's confirmed diff)
#   --write    write it to <repo>/.github/workflows/implement.yml (refused when that file exists)
#   repo-dir   the clone (default: the current directory's repo)
# stderr: `workflows: <names as JSON>` (or a warn line when the repo has none: the "CI" placeholder stays), and
# `lint: <tool> ok` / `lint: <tool> failed` with its output / `lint: skipped (...)`.
#
# Exit codes: 0 ok, 1 error or lint failed (nothing written), 2 bad arguments, 3 the file already exists (--write).
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tpl="$here/../templates/workflows/implement.yml"

usage() { sed -n '7,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

write=false dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --write) write=true; shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) [ -z "$dir" ] || usage; dir="$1"; shift ;;
  esac
done
top="$(git -C "${dir:-.}" rev-parse --show-toplevel 2>/dev/null)" \
  || { echo "optivem: '${dir:-.}' is not a git clone" >&2; exit 1; }
[ -f "$tpl" ] || { echo "optivem: template not found: $tpl" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "optivem: jq is not installed" >&2; exit 1; }
dest="$top/.github/workflows/implement.yml"
if $write && [ -e "$dest" ]; then echo "optivem: $dest already exists; not overwritten" >&2; exit 3; fi

# The repo's pipeline workflow names.
names=()
shopt -s nullglob
for f in "$top"/.github/workflows/*.yml "$top"/.github/workflows/*.yaml; do
  case "${f##*/}" in implement.yml|implement.yaml|acceptance-result.yml|acceptance-result.yaml|board-move.yml|board-move.yaml|implement-issues.yml|implement-issues.yaml) continue ;; esac
  n="$(tr -d '\r' <"$f" | sed -nE 's/^name:[[:space:]]*//p' | head -1 | sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//')"
  case "$n" in \"*\") n="${n#\"}"; n="${n%\"}" ;; \'*\') n="${n#\'}"; n="${n%\'}" ;; esac
  [ -n "$n" ] || n=".github/workflows/${f##*/}"
  names+=("$n")
done
if [ ${#names[@]} -gt 0 ]; then
  list="$(printf '%s\n' "${names[@]}" | jq -R . | jq -sc 'unique')"
  echo "workflows: $list" >&2
else
  list='["CI"]'
  echo "warn workflows: no pipeline workflows in .github/workflows; the \"CI\" placeholder stays (edit workflow_run.workflows)" >&2
fi

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
out="$tmp/implement.yml"
L="$list" awk '
  !done && /^    workflows:/ { print "    workflows: " ENVIRON["L"] " # the names of your pipeline workflows"; done=1; next }
  { print }
  END { if (!done) exit 1 }' "$tpl" >"$out" \
  || { echo "optivem: the template has no workflow_run.workflows line" >&2; exit 1; }

# Lint.
if command -v actionlint >/dev/null 2>&1; then
  if res="$(actionlint "$out" 2>&1)"; then echo "lint: actionlint ok" >&2
  else echo "lint: actionlint failed" >&2; sed "s#$out#implement.yml#g" <<<"$res" >&2; exit 1; fi
elif command -v python3 >/dev/null 2>&1 && python3 -c 'import yaml' 2>/dev/null; then
  if res="$(python3 -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1])); assert isinstance(d, dict) and "jobs" in d' "$out" 2>&1)"; then
    echo "lint: yaml ok (actionlint not installed: https://github.com/rhysd/actionlint)" >&2
  else echo "lint: yaml failed" >&2; echo "$res" >&2; exit 1; fi
else
  echo "lint: skipped (neither actionlint nor python3 with PyYAML is installed)" >&2
fi

if $write; then
  mkdir -p "${dest%/*}" && cp "$out" "$dest" || { echo "optivem: could not write $dest" >&2; exit 1; }
  echo "wrote $dest" >&2
else
  cat "$out"
fi
