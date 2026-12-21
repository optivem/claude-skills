#!/usr/bin/env bash
# Render templates/workflows/pipeline-bug.yml for a repo (the caller of optivem/actions file-pipeline-bug,
# optivem/claude-skills#527): workflow_run.workflows gets the names of the repo's own pipeline workflows (each
# .github/workflows/*.yml|yaml's top-level `name:`, else its path, as GitHub names it), leaving out the optivem
# workflows (pipeline-bug, implement, board-move, implement-issues) and reusable ones (only `on: workflow_call`,
# which never run on their own). The intake is the P0 label alone: no project input and no board token
# (optivem/claude-skills#281; an issue with no native status counts as backlog). Then lints the result:
# actionlint when installed, else a YAML parse (python3 with PyYAML), else says it was not linted.
#
# Usage: pipeline-bug-workflow.sh [--write | --check] [repo-dir]
#   (default)  print the rendered file on stdout (for setup's confirmed diff)
#   --write    write it to <repo>/.github/workflows/pipeline-bug.yml (a refresh rewrites an existing one)
#   --check    read only, one line: `none` (no pipeline workflow, nothing to watch), `missing` (no caller), `stale missing=<names> unwatched=<names>` (a watched
#              workflow no longer exists, e.g. renamed, or a pipeline workflow is not watched; JSON lists; `stale
#              unreadable (...)`: no names found in the caller) or `ok`. A pipeline-bug.yaml counts as the caller too.
#   repo-dir   the clone (default: the current directory's repo)
# stderr (render and write): `workflows: <names as JSON>` (or a warn line when the repo has none: the "CI"
# placeholder stays), `intake: labels`, and `lint: <tool> ok|failed|skipped`.
#
# Exit codes: 0 ok, 1 error or lint failed (nothing written), 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tpl="$here/../templates/workflows/pipeline-bug.yml"

usage() { sed -n '11,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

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
dest="$top/.github/workflows/pipeline-bug.yml"
[ ! -f "$dest" ] && [ -f "${dest%.yml}.yaml" ] && dest="${dest%.yml}.yaml"

# One awk pass over all the workflow files (optivem/claude-skills#687: a fork per file took 25 s on a repo with 92):
# one line per file, `<path><TAB><reusable 1|0><TAB><name>`. Reusable: only `on: workflow_call`. It reads `on: x`,
# `on: [x, y]`, `on: {x: ..., y: ...}` and an on: block at any indent (its keys are the lines at the first child's
# indent). The name is the first top-level `name:` scalar, decoded (a quoted one up to its closing quote, else up to a
# comment); empty when there is none.
scan_workflows() { # <file>...
  awk '
    function key(k) { sub(/^[[:space:]]+/, "", k); sub(/[[:space:]]*:.*$/, "", k); gsub(/["'"'"']/, "", k); if (k == "") return; seen=1; if (k != "workflow_call") other=1 }
    function flush() { if (cur != "") printf "%s\t%d\t%s\n", cur, (seen && !other) ? 1 : 0, nm }
    function scalar(v,   i, c, o) {
      if (substr(v, 1, 1) == "\"") {
        o=""; for (i=2; i<=length(v); i++) { c=substr(v, i, 1)
          if (c == "\\") { i++; o=o substr(v, i, 1); continue }
          if (c == "\"") break
          o=o c }
        return o }
      if (substr(v, 1, 1) == "'"'"'") { v=substr(v, 2); sub(/'"'"'.*$/, "", v); return v }
      sub(/[[:space:]]+#.*$/, "", v); sub(/[[:space:]]+$/, "", v); return v }
    FNR == 1 { flush(); cur=FILENAME; seen=0; other=0; inon=0; ind=0; fin=0; hasname=0; nm="" }
    { sub(/\r$/, "") }
    !hasname && /^name:/ { v=$0; sub(/^name:[[:space:]]*/, "", v); nm=scalar(v); hasname=1 }
    fin { next }
    /^"?on"?:[[:space:]]*[^[:space:]#]/ {
      v=$0; sub(/^"?on"?:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v)
      if (v ~ /^\{/) {            # a flow map: its keys at depth 1
        d=0; k=""; inkey=1
        for (i=1; i<=length(v); i++) { c=substr(v, i, 1)
          if (c == "{" || c == "[") { d++; if (d == 1) { k=""; inkey=1 }; continue }
          if (c == "}" || c == "]") { if (d == 1 && inkey) key(k); d--; continue }
          if (d == 1 && c == ",") { if (inkey) key(k); k=""; inkey=1; continue }
          if (d == 1 && c == ":") { if (inkey) key(k); inkey=0; continue }
          if (d == 1 && inkey) k=k c }
      } else { gsub(/[][ ]/, "", v); n=split(v, a, ","); for (i=1; i<=n; i++) key(a[i]) }
      fin=1; next }
    /^"?on"?:/ { inon=1; next }
    inon && /^[[:space:]]+[A-Za-z_"'"'"']/ { match($0, /^[[:space:]]+/); if (!ind) ind=RLENGTH; if (RLENGTH == ind) key($0) }
    END { flush() }' "$@"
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

# The repo's pipeline workflow names, as a sorted JSON list.
names=() files=()
shopt -s nullglob
for f in "$top"/.github/workflows/*.yml "$top"/.github/workflows/*.yaml; do
  case "${f##*/}" in pipeline-bug.yml|pipeline-bug.yaml|implement.yml|implement.yaml|board-move.yml|board-move.yaml|implement-issues.yml|implement-issues.yaml) continue ;; esac
  files+=("$f")
done
if [ ${#files[@]} -gt 0 ]; then
  while IFS=$'\t' read -r f reusable n; do
    [ "$reusable" = 1 ] && continue
    [ -n "$n" ] || n=".github/workflows/${f##*/}"
    names+=("$n")
  done < <(scan_workflows "${files[@]}")
fi
if [ ${#names[@]} -gt 0 ]; then list="$(printf '%s\n' "${names[@]}" | jq -R . | jq -sc 'unique')"; else list='[]'; fi

if [ "$mode" = check ]; then
  if [ ! -f "$dest" ]; then
    # No pipeline workflow (a docs repo): nothing to watch.
    if [ "$list" = '[]' ]; then echo none; else echo missing; fi
    exit 0
  fi
  # The watched names, one per line: a flow list `workflows: [...]` (quoted or not, a comment after it), a block
  # list under `workflows:` at any indent, or a single scalar.
  items="$(tr -d '\r' <"$dest" | awk '
    function out(x) { sub(/^[[:space:]]+/, "", x); sub(/[[:space:]]+$/, "", x); if (x != "") print x }
    !w && /^[[:space:]]+workflows:/ {
      w=1; match($0, /^[[:space:]]+/); wind=RLENGTH
      v=$0; sub(/^[[:space:]]+workflows:[[:space:]]*/, "", v)
      if (v ~ /^\[/) {             # a flow list: split on commas outside quotes, up to the closing ]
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
  if [ "$wl" = '[]' ]; then echo "stale unreadable (no workflow_run.workflows names in ${dest#"$top"/})"; exit 0; fi
  gone="$(jq -nc --argjson w "$wl" --argjson c "$list" '$w - $c')"
  new="$(jq -nc --argjson w "$wl" --argjson c "$list" '$c - $w')"
  if [ "$gone" = '[]' ] && [ "$new" = '[]' ] && grep -q 'file-pipeline-bug' "$dest" && ! grep -q "git/ref/tags" "$dest"; then
    echo "stale outdated (no tag-push condition: a failed tag-push pipeline files no Bug; rewrite it)"   # optivem/claude-skills#768
  elif [ "$gone" = '[]' ] && [ "$new" = '[]' ] && grep -q 'file-pipeline-bug' "$dest" && ! grep -q 'HTTP 404' "$dest"; then
    echo "stale outdated (the tag lookup reads any failure as not a tag: only an HTTP 404 should; rewrite it)"   # optivem/claude-skills#841
  elif [ "$gone" = '[]' ] && [ "$new" = '[]' ]; then echo ok; else echo "stale missing=$gone unwatched=$new"; fi
  exit 0
fi

[ -f "$tpl" ] || { echo "optivem: template not found: $tpl" >&2; exit 1; }
if [ "$list" = '[]' ]; then
  list='["CI"]'
  echo "warn workflows: no pipeline workflows in .github/workflows; the \"CI\" placeholder stays (edit workflow_run.workflows)" >&2
else
  echo "workflows: $list" >&2
fi

# The intake inputs.
with="          labels: P0"
echo "intake: labels (P0; the issue's native status starts empty: backlog)" >&2

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
out="$tmp/pipeline-bug.yml"
L="$list" W="$with" awk '
  !w && /^    workflows:/ { print "    workflows: " ENVIRON["L"] " # the names of your pipeline workflows"; w=1; next }
  !i && /^          labels:/ { print ENVIRON["W"]; i=1; next }
  { print }
  END { if (!w || !i) exit 1 }' "$tpl" >"$out" \
  || { echo "optivem: the template has no workflow_run.workflows or labels line" >&2; exit 1; }

# Lint.
if command -v actionlint >/dev/null 2>&1; then
  if res="$(actionlint "$out" 2>&1)"; then echo "lint: actionlint ok" >&2
  else echo "lint: actionlint failed" >&2; sed "s#$out#pipeline-bug.yml#g" <<<"$res" >&2; exit 1; fi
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
