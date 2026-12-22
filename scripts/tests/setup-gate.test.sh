#!/usr/bin/env bash
# Tests for scripts/setup-gate.sh (optivem/claude-skills#881): implement's setup gate passes exactly when the page's Setup
# check (dashboard.sh) is green for the same repos, for every way a repo can need setup. `gh` is a stub on PATH that
# answers from fixture files. No network. OPTIVEM_SETUP_GATE_SH runs the same agreement against another gate command.
# Run: bash scripts/tests/setup-gate.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
gate_sh="${OPTIVEM_SETUP_GATE_SH:-$scripts/setup-gate.sh}"
tmp="$(mktemp -d)"; if command -v cygpath >/dev/null 2>&1; then tmp="$(cygpath -m "$tmp")"; fi  # one C:/ path for bash and the native jq
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$1" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $2"; fi; }
has() { grep -qF -- "$2" "$1"; ok $? "expected in $(basename "$1"): $2 (got: $(head -c 400 "$1"))"; }

export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export STUB="$tmp/stub"; mkdir -p "$STUB" "$tmp/bin"
export PATH="$(if command -v cygpath >/dev/null 2>&1; then cygpath -u "$tmp/bin"; else echo "$tmp/bin"; fi):$PATH"

cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
path="" filter=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; -H|-X|-f) shift 2 ;; api|--paginate) shift ;; *) [ -n "$path" ] || path="$1"; shift ;; esac
done
r="$(sed -nE 's#^repos/o/([^/]+)/.*#\1#p' <<<"$path")"
echo "$path" >>"$STUB/calls.log"
case "$path" in
  rate_limit) echo ""; exit 0 ;;
  repos/o/*/actions/permissions) cat "$STUB/$r.permissions.json" 2>/dev/null || echo '{"enabled":true}'; exit 0 ;;
  repos/o/*/issues*) [ -n "$filter" ] || echo '[]'; exit 0 ;;
  repos/o/*/labels*\&page=2) f="$STUB/$r.labels.2.json" ;;
  repos/o/*/labels*) f="$STUB/$r.labels.json" ;;
  repos/o/*/actions/workflows\?*) f="$STUB/$r.workflows.json" ;;
  repos/o/*/actions/workflows/*/runs*) f="$STUB/$r.run.$(sed -nE 's#.*/workflows/([0-9]+)/runs.*#\1#p' <<<"$path").json" ;;
  *) echo "gh stub: unexpected path $path" >&2; exit 1 ;;
esac
[ -f "$f" ] || { echo "gh: HTTP 500" >&2; exit 1; }
cat "$f"
EOF
chmod +x "$tmp/bin/gh"

# Times around the real clock, so a gate that takes no --now judges the same fixtures.
ago() { jq -rn --argjson h "$1" 'now - $h * 3600 | floor | todate' | tr -d '\r'; }
now="$(ago 0)" fresh="$(ago 3)" old="$(ago 480)"
labels='["P0","P1","P2","P3","decision","spike","human","deferred","live-check","setup","stuck","run"]'
run() { printf '{"workflow_runs":[{"conclusion":"%s","html_url":"https://x/%s","updated_at":"%s"}]}\n' "$2" "$1" "${3:-$fresh}" >"$STUB/$1.json"; }
wf() { # <id> <name> <file> [state]
  printf '{"id":%s,"name":"%s","state":"%s","path":".github/workflows/%s"}' "$1" "$2" "${4:-active}" "$3"; }
mk() { # <repo>: a clean repo: one pipeline, watched, its watcher green, every label
  local d="$tmp/ws/$1"
  git init -q "$d"; git -C "$d" remote add origin "https://github.com/o/$1"; mkdir -p "$d/.github/workflows" "$d/.claude"
  printf 'name: CI\non: push\n' >"$d/.github/workflows/ci.yml"
  printf 'name: pipeline-bug\non:\n  workflow_run:\n    workflows: ["CI"]\n    types: [completed]\n' >"$d/.github/workflows/pipeline-bug.yml"
  echo "{\"workflows\":[$(wf 1 CI ci.yml),$(wf 2 pipeline-bug pipeline-bug.yml)]}" >"$STUB/$1.workflows.json"
  run "$1.run.1" success; run "$1.run.2" success
  jq -c 'map({name: .})' <<<"$labels" >"$STUB/$1.labels.json"
}

mk clean
mk stale; printf 'name: Dry run\non: push\n' >"$tmp/ws/stale/.github/workflows/dry.yml"
echo "{\"workflows\":[$(wf 1 CI ci.yml),$(wf 2 pipeline-bug pipeline-bug.yml),$(wf 3 'Dry run' dry.yml)]}" >"$STUB/stale.workflows.json"; run stale.run.3 success
mk nowatcher; rm "$tmp/ws/nowatcher/.github/workflows/pipeline-bug.yml"; echo "{\"workflows\":[$(wf 1 CI ci.yml)]}" >"$STUB/nowatcher.workflows.json"
mk nosonar; echo '{"sonar":{"enabled":true}}' >"$tmp/ws/nosonar/.claude/optivem.json"
mk nolabels; jq -c 'map(select(IN("stuck", "run") | not) | {name: .})' <<<"$labels" >"$STUB/nolabels.labels.json"
mk failed; run failed.run.2 failure
mk silent; run silent.run.2 success "$old"
mk disabled; echo "{\"workflows\":[$(wf 1 CI ci.yml),$(wf 2 pipeline-bug pipeline-bug.yml disabled_manually)]}" >"$STUB/disabled.workflows.json"
mk unread; rm "$STUB/unread.labels.json"
mk red; run red.run.1 failure
# Actions turned off (optivem/claude-skills#890): no watcher to set up; an unreadable permission is unread.
mk noact; rm "$tmp/ws/noact/.github/workflows/pipeline-bug.yml"; echo '{"enabled":false}' >"$STUB/noact.permissions.json"
mk noperm; echo '{"message":"HTTP 403"}' >"$STUB/noperm.permissions.json"
# More than 100 labels: the needed ones are on page 2, so the first page alone would call them missing.
mk manylabels; mv "$STUB/manylabels.labels.json" "$STUB/manylabels.labels.2.json"; jq -nc '[range(100) | {name: "l\(.)"}]' >"$STUB/manylabels.labels.json"

# agree <name> <green|red> <repo>...: the page's Setup check and the gate both say so. Run side by side (each builds a
# page), so each one writes its verdict to a file, counted below.
agree() {
  local name="$1" want="$2" d=() s=() page gate g="$tmp/gate.$1" site="$tmp/site.$1/index.html"; shift 2
  for r in "$@"; do d+=("$tmp/ws/$r"); s+=(--repo "$tmp/ws/$r"); done
  bash "$scripts/dashboard.sh" -C "$tmp/ws/clean" "${s[@]}" -o "$site" --now "$now" --generated t >/dev/null 2>&1
  page="$(jq -r '.Setup.s' "${site%/*}/checks.json" | tr -d '\r')"
  bash "$gate_sh" --now "$now" "${d[@]}" >"$g" 2>&1; case $? in 0) gate=green ;; 3) gate=red ;; *) gate="error" ;; esac
  if [ "$page" = "$want" ] && [ "$gate" = "$want" ]; then echo 0; else echo "1 $name: want $want, the page's Setup check is $page, implement's gate is $gate"; fi >"$tmp/verdict.$name"
}
{ agree clean green clean & agree red green red & agree manylabels green manylabels &   # red: a red pipeline is the trunk gate's
  agree two green clean red & wait; }
{ for r in stale nowatcher nosonar nolabels; do agree "$r" red "$r" & done; wait; }
{ for r in failed silent disabled unread; do agree "$r" red "$r" & done; agree several red clean stale nolabels & wait; }
for n in clean red manylabels two stale nowatcher nosonar nolabels failed silent disabled unread several; do
  read -r v why <"$tmp/verdict.$n"; ok "${v:-1}" "${why:-$n: no verdict}"
done

if [ -z "${OPTIVEM_SETUP_GATE_SH:-}" ]; then
  has "$tmp/gate.stale" 'setup o/stale pipeline-bug.yml does not watch Dry run'
  has "$tmp/gate.stale" 'fix: /optivem:setup --repo stale'
  has "$tmp/gate.nowatcher" 'setup o/nowatcher no pipeline-bug.yml watcher'
  has "$tmp/gate.nosonar" 'setup o/nosonar no sonar-findings.yml watcher'
  has "$tmp/gate.nolabels" 'setup o/nolabels missing labels stuck, run'
  has "$tmp/gate.failed" 'watcher pipeline-bug.yml failed its last run (https://x/failed.run.2)'
  has "$tmp/gate.silent" 'watcher pipeline-bug.yml completed no run for 7 days'
  has "$tmp/gate.disabled" 'watcher pipeline-bug.yml is disabled'
  # Setup can't repair a watcher that is there: each problem names its own fix, and no /optivem:setup.
  has "$tmp/gate.disabled" 'fix: gh workflow enable pipeline-bug.yml -R o/disabled'
  has "$tmp/gate.failed" 'fix: repair what failed in that run, then re-run it'
  has "$tmp/gate.silent" 'fix: run any pipeline it watches (gh workflow run <pipeline>.yml -R o/silent)'
  ! grep -q 'optivem:setup' "$tmp/gate.disabled" "$tmp/gate.failed" "$tmp/gate.silent"; ok $? "a broken watcher names no /optivem:setup"
  has "$tmp/gate.unread" 'unread o/unread could not list the labels'
  ! grep -q '^fix:' "$tmp/gate.unread"; ok $? "a failed read names no setup fix"
  bash "$gate_sh" --now "$now" "$tmp/ws/noact" >"$tmp/gate.noact" 2>&1; ok $? "Actions off: the gate passes ($(cat "$tmp/gate.noact"))"
  has "$tmp/gate.noact" 'info o/noact actions-disabled: pipelines not checked'
  bash "$gate_sh" --now "$now" "$tmp/ws/noperm" >"$tmp/gate.noperm" 2>&1; [ $? -eq 3 ]; ok $? "permission unreadable: exit 3"
  has "$tmp/gate.noperm" 'unread o/noperm could not read actions/permissions'
  # Several repos need setup: one /optivem:setup for all.
  has "$tmp/gate.several" 'setup o/stale'; has "$tmp/gate.several" 'setup o/nolabels'
  [ "$(grep '^fix:' "$tmp/gate.several")" = 'fix: /optivem:setup' ]; ok $? "several repos: plain /optivem:setup"
  # The page shows a broken watcher on the Setup row too.
  has "$tmp/site.failed/checks.json" '1 of 1 repos need setup'
  has "$tmp/site.failed/index.html" '<b class="bad">failed its last run</b>'
  # No clone given: the scope of the current directory, a listed repo with no clone never passes.
  echo '{"repos":["clean","gone"]}' >"$tmp/ws/clean/scope.json"
  (cd "$tmp/ws/clean" && bash "$gate_sh" --now "$now") >"$tmp/scope.out" 2>&1; [ $? -eq 3 ]; ok $? "scope: a missing clone exits 3 ($(cat "$tmp/scope.out"))"
  has "$tmp/scope.out" 'missing o/gone no clone at'
  bash "$gate_sh" "$tmp" >/dev/null 2>&1; [ $? -eq 1 ]; ok $? "not a clone: exit 1"
  bash "$gate_sh" --nope >/dev/null 2>&1; [ $? -eq 2 ]; ok $? "bad argument: exit 2"
fi

# One start-up reads each repo's pipeline runs once (optivem/claude-skills#903): prework.sh --start saves them, the red
# listing and the gate both read that. A failed read saved there is unread in both.
if [ -z "${OPTIVEM_SETUP_GATE_SH:-}" ]; then
  mk once; mk lost; rm "$STUB/lost.run.1.json"
  echo 'exit 0' >"$tmp/bin/quiet.sh"
  res="$tmp/start.jsonl"; : >"$STUB/calls.log"
  OPTIVEM_SYNC_SH="$tmp/bin/quiet.sh" OPTIVEM_BOARD_SH="$tmp/bin/quiet.sh" OPTIVEM_VERSION_SH="$tmp/bin/quiet.sh" \
    bash "$scripts/prework.sh" --start "$res" "$tmp/ws/once" "$tmp/ws/lost" >/dev/null 2>&1
  bash "$gate_sh" --now "$now" --runs-dir "$res.runs" "$tmp/ws/once" "$tmp/ws/lost" >"$tmp/gate.once" 2>&1; rc=$?
  for r in once lost; do
    for p in 'workflows?' 'workflows/1/runs' 'workflows/2/runs'; do
      n="$(grep -cF "repos/o/$r/actions/$p" "$STUB/calls.log")"; [ "$n" -eq 1 ]; ok $? "$r $p: read once (got $n)"
    done
  done
  [ "$rc" -eq 3 ]; ok $? "a failed saved read: the gate exits 3 (got $rc: $(cat "$tmp/gate.once"))"
  has "$tmp/gate.once" 'unread o/lost could not read the last run of ci'
  ! grep -q 'o/once' "$tmp/gate.once"; ok $? "the whole read passes from the saved file"
  jq -r 'select(.step == "pipelines") | .out' "$res" >"$tmp/list.once"
  has "$tmp/list.once" 'optivem: o/lost: could not read the last run of ci'
  [ "$(jq -r 'select(.step == "pipelines") | .rc' "$res" | tr -d '\r')" = 1 ]; ok $? "a failed read: the red listing fails"
  : >"$res.runs/o@once.json"
  bash "$gate_sh" --now "$now" --runs-dir "$res.runs" "$tmp/ws/once" >"$tmp/gate.empty" 2>&1; [ $? -eq 3 ]; ok $? "an empty saved file: exit 3"
  has "$tmp/gate.empty" 'unread o/once could not read the pipeline runs'
  # A new start-up drops the earlier saved runs.
  OPTIVEM_SYNC_SH="$tmp/bin/quiet.sh" OPTIVEM_VERSION_SH="$tmp/bin/quiet.sh" bash "$scripts/prework.sh" --start "$res" --no-lists "$tmp/ws/once" >/dev/null 2>&1
  [ ! -f "$res.runs/o@once.json" ]; ok $? "--start removes the earlier saved runs"
fi

echo "setup-gate: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
