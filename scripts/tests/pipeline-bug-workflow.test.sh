#!/usr/bin/env bash
# Tests for scripts/pipeline-bug-workflow.sh with board.sh and config.sh stubbed (no network). Run: bash scripts/tests/pipeline-bug-workflow.test.sh
# Covers: templates/workflows/pipeline-bug.yml
# The watched names (optivem and reusable workflows left out), the intake (board or labels), --write and --check (optivem/claude-skills#527).
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

plugin="$tmp/plugin"; mkdir -p "$plugin/scripts" "$plugin/templates"
cp "$src/scripts/pipeline-bug-workflow.sh" "$plugin/scripts/"; cp -r "$src/templates/workflows" "$plugin/templates/"
stub_board() { # <source> <find exit>
  printf '#!/usr/bin/env bash\ncase "$*" in *" source") echo %s ;; *" find") [ %s = 0 ] && printf "number=7\ntitle=b\nowner=o\n"; exit %s ;; esac\n' "$1" "$2" "$2" > "$plugin/scripts/board.sh"
}
printf '#!/usr/bin/env bash\necho Backlog\n' > "$plugin/scripts/config.sh"
pbw="$plugin/scripts/pipeline-bug-workflow.sh"

repo="$tmp/repo"; mkdir -p "$repo/.github/workflows"; git -C "$repo" init -q
w="$repo/.github/workflows"
printf 'name: Build\non: push\n' > "$w/ci.yml"
printf 'name: "Deploy"\non:\n  workflow_dispatch:\n  workflow_call:\n' > "$w/deploy.yml"
printf 'name: _shared\non:\n  workflow_call:\n    inputs: {}\n' > "$w/_shared.yml"
printf 'name: lib\non: workflow_call\n' > "$w/lib.yml"
printf 'name: Implement issues\non: workflow_dispatch\n' > "$w/implement.yml"

stub_board labels 4
out="$(bash "$pbw" "$repo" 2>&1)"
check "render: pipeline names only, reusable and optivem ones left out" 'grep -q "^    workflows: \[\"Build\",\"Deploy\"\]" <<<"$out" && grep -qx "workflows: \[\"Build\",\"Deploy\"\]" <<<"$out"'
check "render: label mode gets P0 only" 'grep -q "^          labels: P0$" <<<"$out" && ! grep -q "project:" <<<"$out" && grep -q "^intake: labels" <<<"$out"'

stub_board board 0
out="$(bash "$pbw" "$repo" 2>&1)"
check "render: a board gets project, status and token" 'grep -q "^          project: o/7$" <<<"$out" && grep -q "^          project-status: \"Backlog\"$" <<<"$out" && grep -q "secrets.OPTIVEM_PROJECT_TOKEN" <<<"$out"'
stub_board board 5
out="$(bash "$pbw" "$repo" 2>&1)"
check "render: an unreadable board warns, labels only" 'grep -q "^warn intake:" <<<"$out" && ! grep -q "project:" <<<"$out"'

stub_board labels 4
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: missing" '[ "$out" = missing ]'
bash "$pbw" --write "$repo" 2>/dev/null
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: ok after --write" '[ "$out" = ok ]'
printf 'name: Build and test\non: push\n' > "$w/ci.yml"
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: a rename is stale" '[ "$out" = "stale missing=[\"Build\"] unwatched=[\"Build and test\"]" ]'
bash "$pbw" --write "$repo" 2>/dev/null
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: --write refreshes a stale caller" '[ "$out" = ok ]'
printf 'name: pipeline-bug\non:\n  workflow_run:\n    workflows:\n      - Build and test\n      - "Deploy"\n    types: [completed]\njobs: {}\n' > "$w/pipeline-bug.yml"
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: a hand-written block list is read" '[ "$out" = ok ]'

# Review cases: quoted names with " #", flow-map and 4-space on: blocks, other caller shapes, .yaml callers, no workflows.
rm -f "$w"/*.yml
printf 'name: "Build #1" # a comment\non: push\n' > "$w/ci.yml"
printf "name: 'Nightly'\non:\n    schedule:\n      - cron: '0 1 * * *'\n" > "$w/nightly.yml"
printf 'name: Dep\non: {workflow_call: {inputs: {a: {type: string}}}}\n' > "$w/dep.yml"
printf 'name: X\non:\n    workflow_call:\n' > "$w/x.yml"
printf 'name: Mixed\non: {push: {branches: [main]}, workflow_call: {}}\n' > "$w/mixed.yml"
out="$(bash "$pbw" "$repo" 2>&1)"
check "render: quoted name with #, 4-space and flow-map on: blocks" 'grep -qx "workflows: \[\"Build #1\",\"Mixed\",\"Nightly\"\]" <<<"$out"'
printf 'on:\n  workflow_run:\n    workflows: ['"'"'Build #1'"'"', Mixed, "Nightly"] # see [docs]\n' > "$w/pipeline-bug.yml"
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: single quotes, bare names and a comment with ]" '[ "$out" = ok ]'
printf 'on:\n  workflow_run:\n    workflows:\n    - "Build #1"\n    - Mixed\n    - Nightly\n    types: [completed]\n' > "$w/pipeline-bug.yml"
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: a block list at the key indent" '[ "$out" = ok ]'
printf 'on:\n  workflow_run:\n    workflows: Mixed\n' > "$w/pipeline-bug.yml"
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: a scalar is one name" '[ "$out" = "stale missing=[] unwatched=[\"Build #1\",\"Nightly\"]" ]'
printf 'on:\n  workflow_run:\n    types: [completed]\n' > "$w/pipeline-bug.yml"
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: no names is stale unreadable" 'grep -q "^stale unreadable" <<<"$out"'
mv "$w/pipeline-bug.yml" "$w/pipeline-bug.yaml"; bash "$pbw" --write "$repo" 2>/dev/null
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: a .yaml caller counts and --write rewrites it" '[ "$out" = ok ] && [ ! -f "$w/pipeline-bug.yml" ]'
rm -f "$w"/*
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: no pipeline workflow is none" '[ "$out" = none ]'
printf '#!/usr/bin/env bash\necho "To do: #1"\n' > "$plugin/scripts/config.sh"; stub_board board 0
printf 'name: Build\non: push\n' > "$w/ci.yml"
out="$(bash "$pbw" "$repo" 2>/dev/null)"
check "render: a status with : and # is quoted" 'grep -q "^          project-status: \"To do: #1\"$" <<<"$out"'

echo "pipeline-bug-workflow.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
