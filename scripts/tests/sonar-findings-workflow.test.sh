#!/usr/bin/env bash
# Tests for scripts/sonar-findings-workflow.sh with board.sh and config.sh stubbed (no network). Run: bash scripts/tests/sonar-findings-workflow.test.sh
# Covers: templates/workflows/sonar-findings.yml
# The scan workflows (reusable and comment-only ones left out), the project keys, the intake (board or labels), the
# severity floor, --write and --check (off, missing, ok, stale) (optivem/claude-skills#619).
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

plugin="$tmp/plugin"; mkdir -p "$plugin/scripts" "$plugin/templates"
cp "$src/scripts/sonar-findings-workflow.sh" "$plugin/scripts/"; cp -r "$src/templates/workflows" "$plugin/templates/"
stub_board() { # <source> <find exit>
  printf '#!/usr/bin/env bash\ncase "$*" in *" source") echo %s ;; *" find") [ %s = 0 ] && printf "number=7\ntitle=b\nowner=o\n"; exit %s ;; esac\n' "$1" "$2" "$2" > "$plugin/scripts/board.sh"
}
stub_config() { # <sonar.enabled> <sonar.minSeverity>
  printf '#!/usr/bin/env bash\ncase "$2" in sonar.enabled) echo %s ;; sonar.minSeverity) echo %s ;; statuses.backlog) echo Backlog ;; esac\n' "$1" "$2" > "$plugin/scripts/config.sh"
}
sfw="$plugin/scripts/sonar-findings-workflow.sh"

repo="$tmp/repo"; mkdir -p "$repo/.github/workflows" "$repo/app" "$repo/tests"; git -C "$repo" init -q
w="$repo/.github/workflows"
printf 'name: Build\non: push\njobs:\n  b:\n    steps:\n      - run: ./gradlew build sonar --info\n' > "$w/ci.yml"
printf 'name: "Web"\non:\n  push:\njobs:\n  b:\n    steps:\n      - uses: SonarSource/sonarqube-scan-action@v7\n' > "$w/web.yml"
printf 'name: Docs\non: push\njobs:\n  b:\n    steps:\n      # no sonar-scan here\n      - run: echo hi\n' > "$w/docs.yml"
printf 'name: _scan\non:\n  workflow_call:\njobs:\n  b:\n    steps:\n      - uses: ./.github/actions/sonar-scan\n' > "$w/_scan.yml"
printf "sonar {\n  properties {\n    property 'sonar.projectKey', 'o_app-java'\n  }\n}\n" > "$repo/app/build.gradle"
printf 'dotnet sonarscanner begin /k:"o_app-dotnet" /o:"o"\nnpx sonar-scanner "-Dsonar.projectKey=o_tests-ts" -Dsonar.projectKey=${KEY}\n' > "$repo/tests/run-sonar.sh"
printf 'sonar.projectKey=o_props\n' > "$repo/sonar-project.properties"
printf 'sonar.projectKey=o_ignored\n' > "$repo/notes.txt"
keys='["o_app-dotnet","o_app-java","o_props","o_tests-ts"]'

stub_board labels 4; stub_config true INFO
out="$(bash "$sfw" "$repo" 2>&1)"
check "render: scan workflows only, reusable and comment-only ones left out" 'grep -q "^    workflows: \[\"Build\",\"Web\"\]" <<<"$out" && grep -qx "workflows: \[\"Build\",\"Web\"\]" <<<"$out"'
check "render: the project keys, a variable and other file kinds left out" 'grep -qxF "keys: $keys" <<<"$out" && grep -qx "            o_app-dotnet" <<<"$out" && grep -qx "            o_tests-ts" <<<"$out" && ! grep -q "<organization>" <<<"$out" && ! grep -q "o_ignored" <<<"$out"'
check "render: label mode gets P3 only, no min-severity at INFO" 'grep -q "^          labels: P3$" <<<"$out" && ! grep -q "project:" <<<"$out" && ! grep -q "min-severity" <<<"$out" && grep -q "^intake: labels" <<<"$out"'

stub_board board 0; stub_config true MAJOR
out="$(bash "$sfw" "$repo" 2>&1)"
check "render: a board gets project, status and token" 'grep -q "^          project: o/7$" <<<"$out" && grep -q "^          project-status: \"Backlog\"$" <<<"$out" && grep -q "secrets.OPTIVEM_PROJECT_TOKEN" <<<"$out"'
check "render: the severity floor" 'grep -q "^          min-severity: MAJOR$" <<<"$out"'
stub_board board 5
out="$(bash "$sfw" "$repo" 2>&1)"
check "render: an unreadable board warns, labels only" 'grep -q "^warn intake:" <<<"$out" && ! grep -q "project:" <<<"$out"'

stub_board labels 4; stub_config false INFO
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: off when sonar.enabled is not true" '[ "$out" = off ]'
stub_config true INFO
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: missing" '[ "$out" = missing ]'
bash "$sfw" --write "$repo" 2>/dev/null
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: ok after --write" '[ "$out" = ok ]'
printf 'name: Build and test\non: push\njobs:\n  b:\n    steps:\n      - run: ./gradlew build sonar\n' > "$w/ci.yml"
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: a rename is stale" '[ "$out" = "stale missing=[\"Build\"] unwatched=[\"Build and test\"] unlisted=[]" ]'
bash "$sfw" --write "$repo" 2>/dev/null
printf 'sonar.projectKey=o_new\n' > "$repo/sonar-project.properties"
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: a new key is stale" '[ "$out" = "stale missing=[] unwatched=[] unlisted=[\"o_new\"]" ]'
bash "$sfw" --write "$repo" 2>/dev/null
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: --write refreshes a stale caller" '[ "$out" = ok ]'
printf 'on:\n  workflow_run:\n    workflows:\n      - Build and test\n      - "Web"\njobs:\n  f:\n    steps:\n      - with:\n          project-keys: o_app-dotnet, o_app-java,o_new , o_tests-ts\n' > "$w/sonar-findings.yml"
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: a hand-written block list and inline keys are read" '[ "$out" = ok ]'
printf 'on:\n  workflow_run:\n    workflows: [Web]\njobs:\n  f:\n    steps:\n      - with:\n          sonar-token: x\n' > "$w/sonar-findings.yml"
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: no keys is stale unreadable" 'grep -q "^stale unreadable (no project-keys" <<<"$out"'
mv "$w/sonar-findings.yml" "$w/sonar-findings.yaml"; bash "$sfw" --write "$repo" 2>/dev/null
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: a .yaml caller counts and --write rewrites it" '[ "$out" = ok ] && [ ! -f "$w/sonar-findings.yml" ]'

rm -rf "$repo/app" "$repo/tests" "$repo/sonar-project.properties" "$w"/*
out="$(bash "$sfw" "$repo" 2>&1)"
check "render: no scan workflow and no key keep the placeholders, with warns" 'grep -q "^warn workflows:" <<<"$out" && grep -q "^warn keys:" <<<"$out" && grep -q "commit-stage" <<<"$out" && grep -qx "            <organization>_<project>" <<<"$out"'

echo "sonar-findings-workflow.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
