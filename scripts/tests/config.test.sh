#!/usr/bin/env bash
# Tests for scripts/config.sh --validate: a valid file passes, an unknown key fails, and a removed key
# (statuses.selected, removed in 2.7.0) fails with its own "removed ... delete it" line, not "unknown key".
# No network. Run: bash scripts/tests/config.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0

ok() {  # $1 description, $2 condition result
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi
}
run() { printf '%s\n' "$1" > "$tmp/s.json"; err="$(bash "$scripts/config.sh" --validate "$tmp/s.json" 2>&1)"; rc=$?; }

case=valid
run '{"sonar":{"enabled":true},"refineLimit":10,"queueLimit":null}'
ok "exit 0" "$([ "$rc" -eq 0 ]; echo $?)"

case=defaults
bash "$scripts/config.sh" --validate "$scripts/../config/defaults.json" >/dev/null 2>&1
ok "defaults.json is valid" "$?"

case=unknown-key
run '{"nope":1}'
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"
ok "names the unknown key" "$(grep -q 'unknown key "nope"' <<<"$err"; echo $?)"

case=removed-statuses
run '{"statuses":{"inReview":"In Review"},"statusSource":"labels"}'
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"
ok "statuses: says removed, names /optivem:migrate (optivem/claude-skills#259)" "$(grep -q '^\$\.statuses: removed.*native.*/optivem:migrate' <<<"$err"; echo $?)"
ok "statusSource: says removed, names /optivem:migrate" "$(grep -q '^\$\.statusSource: removed.*native.*/optivem:migrate' <<<"$err"; echo $?)"
ok "not reported as unknown" "$(grep -q 'unknown key' <<<"$err"; [ $? -ne 0 ]; echo $?)"

case=removed-boards
run '{"repoBoard":"none","dependencyBoard":29}'
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"
ok "repoBoard: says removed (optivem/claude-skills#281)" "$(grep -q '^\$\.repoBoard: removed.*no GitHub project.*/optivem:migrate' <<<"$err"; echo $?)"
ok "dependencyBoard: says removed" "$(grep -q '^\$\.dependencyBoard: removed.*no GitHub project.*/optivem:migrate' <<<"$err"; echo $?)"
ok "not reported as unknown" "$(grep -q 'unknown key' <<<"$err"; [ $? -ne 0 ]; echo $?)"

case=removed-strategyRepo
run '{"strategyRepo":"o/hq","homeRepo":"o/home"}'
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"
ok "says removed, names homeRepo (optivem/claude-skills#434)" "$(grep -q '^\$\.strategyRepo: removed in 2\.26\.0.*homeRepo.*delete it' <<<"$err"; echo $?)"
ok "not reported as unknown" "$(grep -q 'unknown key' <<<"$err"; [ $? -ne 0 ]; echo $?)"

case=improvementFiling-default
mkdir -p "$tmp/home/.claude" "$tmp/repo"; git -C "$tmp/repo" init -q
v="$(HOME="$tmp/home" bash "$scripts/config.sh" --get homeRepo "$tmp/repo" | tr -d '[:space:]')"
ok "homeRepo defaults to null (optivem/claude-skills#434)" "$([ "$v" = null ] || [ -z "$v" ]; echo $?)"
v="$(HOME="$tmp/home" bash "$scripts/config.sh" --get improvementFiling "$tmp/repo" | tr -d '[:space:]')"
ok "improvementFiling defaults to auto (optivem/claude-skills#532)" "$([ "$v" = auto ]; echo $?)"

case=triggerWorkflows-default
v="$(HOME="$tmp/home" bash "$scripts/config.sh" --get triggerWorkflows "$tmp/repo" | tr -d '[:space:]')"
ok "triggerWorkflows defaults to true (optivem/claude-skills#607)" "$([ "$v" = true ]; echo $?)"
run '{"triggerWorkflows":"yes"}'
ok "triggerWorkflows must be a boolean" "$([ "$rc" -eq 1 ]; echo $?)"

case=refineLimit-min
run '{"refineLimit":0}'
ok "below minimum fails" "$([ "$rc" -eq 1 ]; echo $?)"

printf 'config.test.sh: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
