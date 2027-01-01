#!/usr/bin/env bash
# Tests for scripts/pipeline-bug-workflow.sh (no network). Run: bash scripts/tests/pipeline-bug-workflow.test.sh
# Covers: templates/workflows/pipeline-bug.yml .github/workflows/pipeline-bug.yml
# The watched names (optivem and reusable workflows left out), the intake (a label alone, no project), --write and --check (optivem/claude-skills#527).
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

plugin="$tmp/plugin"; mkdir -p "$plugin/scripts" "$plugin/templates"
cp "$src/scripts/pipeline-bug-workflow.sh" "$plugin/scripts/"; cp -r "$src/templates/workflows" "$plugin/templates/"
pbw="$plugin/scripts/pipeline-bug-workflow.sh"

repo="$tmp/repo"; mkdir -p "$repo/.github/workflows"; git -C "$repo" init -q
w="$repo/.github/workflows"
printf 'name: Build\non: push\n' > "$w/ci.yml"
printf 'name: "Deploy"\non:\n  workflow_dispatch:\n  workflow_call:\n' > "$w/deploy.yml"
printf 'name: _shared\non:\n  workflow_call:\n    inputs: {}\n' > "$w/_shared.yml"
printf 'name: lib\non: workflow_call\n' > "$w/lib.yml"
printf 'name: Implement issues\non: workflow_dispatch\n' > "$w/implement.yml"

out="$(bash "$pbw" "$repo" 2>&1)"
check "render: pipeline names only, reusable and optivem ones left out" 'grep -q "^    workflows: \[\"Build\",\"Deploy\"\]" <<<"$out" && grep -qx "workflows: \[\"Build\",\"Deploy\"\]" <<<"$out"'
check "render: the P0 label only" 'grep -q "^          labels: P0$" <<<"$out" && ! grep -q "project:" <<<"$out" && grep -q "^intake: labels" <<<"$out"'
check "render: closes on the first green run (on-green: close-flaky)" 'grep -q "^          on-green: close-flaky" <<<"$out"'

out="$(bash "$pbw" "$repo" 2>&1)"
check "render: no project input and no board token (optivem/claude-skills#281)" '! grep -qE "project:|project-status:|project-token|PROJECT_TOKEN" <<<"$out" && ! grep -q "^warn intake:" <<<"$out"'

check "render: a tag-push run files a Bug, a feature-branch push does not (optivem/claude-skills#768)" 'grep -q "workflow_run.event == .push." <<<"$out" && grep -q "git/ref/tags/\$HEAD" <<<"$out" && grep -q "if: steps.scope.outputs.file == .true." <<<"$out" && grep -q "head_branch == github.event.repository.default_branch" <<<"$out"'
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: missing" '[ "$out" = missing ]'
bash "$pbw" --write "$repo" 2>/dev/null
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: ok after --write" '[ "$out" = ok ]'
grep -v 'git/ref/tags' "$w/pipeline-bug.yml" > "$tmp/old.yml" && cp "$tmp/old.yml" "$w/pipeline-bug.yml"
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: a caller with no tag-push condition is stale outdated (#768)" 'grep -q "^stale outdated" <<<"$out"'
bash "$pbw" --write "$repo" 2>/dev/null
check "render: only an HTTP 404 is not a tag; any other lookup failure fails the job naming repo and ref (optivem/claude-skills#841)" 'grep -q "HTTP 404" <<<"$(cat "$w/pipeline-bug.yml")" && grep -q "::error::could not tell whether \$HEAD is a tag in \$REPO" "$w/pipeline-bug.yml" && ! grep -q -- "--silent 2>/dev/null" "$w/pipeline-bug.yml"'
sed 's#^          if err=.*#          if gh api "repos/$REPO/git/ref/tags/$HEAD" --silent 2>/dev/null; then echo "file=true" >> "$GITHUB_OUTPUT"; fi#; /HTTP 404/d; /::error::/d' "$w/pipeline-bug.yml" > "$tmp/old.yml" && cp "$tmp/old.yml" "$w/pipeline-bug.yml"
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: a caller that reads any tag-lookup failure as not a tag is stale outdated (#841)" 'grep -q "^stale outdated" <<<"$out" && grep -q "HTTP 404" <<<"$out"'
bash "$pbw" --write "$repo" 2>/dev/null
out="$(bash "$pbw" --check "$repo" 2>&1)"
check "check: --write rewrites it, ok again (#841)" '[ "$out" = ok ]'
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


# What a finished run files, in both caller files (optivem/claude-skills#1034): the scope step is run as written, against a
# stubbed gh; the action then reports only the branches it is told to watch (none given: the default branch alone).
mkdir -p "$tmp/bin"
printf '#!/usr/bin/env bash\ncase "$2" in */tags/v1.2.0-rc.1) exit 0 ;; *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;; esac\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
files_bug() { # <workflow> <head branch>: 0 when a Bug is filed for a failed run on it
  local scope branches
  scope="$(tr -d '\r' < "$1" | awk '/^        run: \|/ { r=1; next } r && /^      - / { exit } r { sub(/^          /, ""); print }')"
  : > "$tmp/scope.out"
  PATH="$tmp/bin:$PATH" HEAD="$2" DEFAULT=main REPO=o/r GITHUB_OUTPUT="$tmp/scope.out" bash -c "$scope" >/dev/null 2>&1 || return 1
  grep -qx 'file=true' "$tmp/scope.out" || return 1
  branches="$(tr -d '\r' < "$1" | sed -n 's/^          branches: *//p' | sed 's/ *#.*//')"
  case "$branches" in
    '') branches=main ;;
    '${{ github.event.workflow_run.head_branch }}') branches="$2" ;;
  esac
  [ "$branches" = "$2" ]
}
for yml in templates/workflows/pipeline-bug.yml .github/workflows/pipeline-bug.yml; do
  out="$yml"
  check "a failed run on a pushed tag files a Bug for that tag (#1034): $yml" 'files_bug "$src/$yml" v1.2.0-rc.1'
  check "a failed run on the default branch still files a Bug: $yml" 'files_bug "$src/$yml" main'
  check "a failed run on another branch is ignored: $yml" '! files_bug "$src/$yml" feature/x'
  check "the action runs only when the scope step says so: $yml" 'grep -q "if: steps.scope.outputs.file == .true." "$src/$yml"'
done

echo "pipeline-bug-workflow.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
