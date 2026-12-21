#!/usr/bin/env bash
# Tests for scripts/sonar-findings-workflow.sh with config.sh stubbed (no network). Run: bash scripts/tests/sonar-findings-workflow.test.sh
# Covers: templates/workflows/sonar-findings.yml
# The scan workflows (reusable and comment-only ones left out), the project keys, the intake (a label alone, no project), the
# severity floor, --write and --check (off, missing, ok, stale) (optivem/claude-skills#619).
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

plugin="$tmp/plugin"; mkdir -p "$plugin/scripts" "$plugin/templates"
cp "$src/scripts/sonar-findings-workflow.sh" "$plugin/scripts/"; cp -r "$src/templates/workflows" "$plugin/templates/"
stub_config() { # <sonar.enabled> <sonar.minSeverity>
  printf '#!/usr/bin/env bash\ncase "$2" in sonar.enabled) echo %s ;; sonar.minSeverity) echo %s ;; esac\n' "$1" "$2" > "$plugin/scripts/config.sh"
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

stub_config true INFO
out="$(bash "$sfw" "$repo" 2>&1)"
check "render: scan workflows only, reusable and comment-only ones left out" 'grep -q "^    workflows: \[\"Build\",\"Web\"\]" <<<"$out" && grep -qx "workflows: \[\"Build\",\"Web\"\]" <<<"$out"'
check "render: the project keys, a variable and other file kinds left out" 'grep -qxF "keys: $keys" <<<"$out" && grep -qx "            o_app-dotnet" <<<"$out" && grep -qx "            o_tests-ts" <<<"$out" && ! grep -q "<organization>" <<<"$out" && ! grep -q "o_ignored" <<<"$out"'
check "render: the P3 label only, no min-severity at INFO" 'grep -q "^          labels: P3$" <<<"$out" && ! grep -q "project:" <<<"$out" && ! grep -q "min-severity" <<<"$out" && grep -q "^intake: labels" <<<"$out"'

stub_config true MAJOR
out="$(bash "$sfw" "$repo" 2>&1)"
check "render: no project input and no board token (optivem/claude-skills#281)" '! grep -qE "project:|project-status:|project-token|PROJECT_TOKEN" <<<"$out" && ! grep -q "^warn intake:" <<<"$out"'
check "render: the severity floor" 'grep -q "^          min-severity: MAJOR$" <<<"$out"'

stub_config false INFO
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

# A `gh optivem sonar -c <config>` step is a scan; its keys come from the config it names (optivem/claude-skills#842).
rm -rf "$repo/app" "$repo/tests" "$repo/sonar-project.properties" "$w"/*
printf 'name: monolith-java-commit-stage\non: push\njobs:\n  b:\n    steps:\n      # gh optivem sonar -c gh-optivem-commented.yaml\n      - run: gh optivem sonar -c gh-optivem-java.yaml --project system/java\n' > "$w/java.yml"
printf 'name: frontend-commit-stage\non: push\njobs:\n  b:\n    steps:\n      - run: gh optivem sonar --config gh-optivem-multi.yaml --project web\n' > "$w/web.yml"
printf 'sonar:\n    organization: o\nsystem:\n    sonar-project: o_app-java\nsystem-test:\n    sonar-project: o_tests-java\n' > "$repo/gh-optivem-java.yaml"
printf 'system:\n    components:\n        sonar-project: o_backend\n        sonar-project: o_frontend # web\n' > "$repo/gh-optivem-multi.yaml"
printf '    sonar-project: o_commented\n' > "$repo/gh-optivem-commented.yaml"
out="$(bash "$sfw" "$repo" 2>&1)"
check "render: gh optivem sonar steps are scans, keys read from their -c / --config files" 'grep -q "^workflows: \[\"frontend-commit-stage\",\"monolith-java-commit-stage\"\]" <<<"$out" && grep -q "^keys: \[\"o_app-java\",\"o_backend\",\"o_frontend\",\"o_tests-java\"\]" <<<"$out"'
bash "$sfw" --write "$repo" 2>/dev/null
out="$(bash "$sfw" --check "$repo" 2>&1)"
check "check: the generated caller is up to date" '[ "$out" = ok ]'

# A step with -c on a continuation line is read; a config that cannot be read is named in a warn line, never skipped silently.
rm -f "$w"/*.yml "$repo"/gh-optivem-*.yaml
printf 'name: cont-stage\non: push\njobs:\n  b:\n    steps:\n      - run: |\n          gh optivem sonar \\\n            -c gh-optivem-cont.yaml \\\n            --project app\n' > "$w/cont.yml"
printf 'name: var-stage\non: push\njobs:\n  b:\n    steps:\n      - run: gh optivem sonar -c gh-optivem-${{ matrix.arch }}.yaml --project app\n' > "$w/var.yml"
printf 'name: gone-stage\non: push\njobs:\n  b:\n    steps:\n      - run: gh optivem sonar -c gh-optivem-gone.yaml --project app\n' > "$w/gone.yml"
printf 'name: nokey-stage\non: push\njobs:\n  b:\n    steps:\n      - run: gh optivem sonar -c gh-optivem-nokey.yaml --project app\n' > "$w/nokey.yml"
printf 'name: noc-stage\non: push\njobs:\n  b:\n    steps:\n      - run: gh optivem sonar --project app\n' > "$w/noc.yml"
printf 'system:\n    sonar-project: o_cont\n' > "$repo/gh-optivem-cont.yaml"
printf 'system:\n    lang: java\n' > "$repo/gh-optivem-nokey.yaml"
out="$(bash "$sfw" "$repo" 2>&1)"
check "render: -c on a continuation line is read" 'grep -q "^keys: \[\"o_cont\"\]" <<<"$out"'
check "warn: a variable config path names the workflow and config" 'grep -q "^warn config: .github/workflows/var.yml passes the config .gh-optivem-\${{" <<<"$out"'
check "warn: a config missing in the clone" 'grep -q "^warn config: .github/workflows/gone.yml names the config .gh-optivem-gone.yaml., which is not in the clone" <<<"$out"'
check "warn: a config with no sonar-project line" 'grep -q "^warn config: .github/workflows/nokey.yml names the config .gh-optivem-nokey.yaml., which has no sonar-project" <<<"$out"'
check "warn: a step with no -c" 'grep -q "^warn config: .github/workflows/noc.yml runs gh optivem sonar without -c" <<<"$out"'

echo "sonar-findings-workflow.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
