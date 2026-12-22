#!/usr/bin/env bash
# Tests for scripts/pipeline-bugs.sh with `gh` stubbed on PATH (no network). Run: bash scripts/tests/pipeline-bugs.test.sh
# Covers: skills/issues/implement/pipelines.md
# One issue list per repo, only "Pipeline red: " titles, a failed read fails loudly (optivem/claude-skills#525).
# The runs come from pipeline-runs.sh, the reader the Optivem Flow page uses (#791): tag-push pipelines on any ref, the
# watchers failed, disabled, stale and unreadable (#618, #696), the untracked red pipelines (#784).
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

mkdir -p "$tmp/bin"
# gh api [-H h] <path> [--paginate] [--jq <filter>]: logs the path, answers from canned data; repo o/broken fails.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
path=""; jqf="."
while [ $# -gt 0 ]; do case "$1" in api|--paginate) shift ;; -H) shift 2 ;; --jq) jqf="$2"; shift 2 ;; *) path="$1"; shift ;; esac; done
echo "$path" >> "$STUB_DIR/calls.log"
r="$(sed -nE 's#^repos/o/([^/]+)/.*#\1#p' <<<"$path")"
# Is Actions on (optivem/claude-skills#890): off for o/noact, a 403 for o/noperm, else on.
case "$path" in
  repos/o/noact/actions/permissions) echo '{"enabled":false}'; exit 0 ;;
  repos/o/noperm/actions/permissions) echo "HTTP 403: Must have admin rights" >&2; exit 1 ;;
  repos/o/gone/actions/permissions|repos/o/broken/actions/permissions) ;;
  */actions/permissions) echo '{"enabled":true}'; exit 0 ;;
esac
case "$path" in repos/o/broken/*) echo "HTTP 404: Not Found" >&2; exit 1 ;; esac
case "$path" in repos/o/gone/actions/*) echo "HTTP 404: Not Found" >&2; exit 1 ;; esac
# The workflows (pipeline-runs.sh): a reusable one and a disabled one are never read; o/off's watcher is disabled.
case "$path" in */actions/workflows\?*)
  pbs=active; [ "$r" = off ] && pbs=disabled_manually
  jq -r "$jqf" <<JSON
{"workflows":[{"id":1,"name":"commit-stage","state":"active","path":".github/workflows/commit-stage.yml"},
 {"id":2,"name":"QA Stage","state":"active","path":".github/workflows/qa-stage.yml"},
 {"id":3,"name":"lint","state":"active","path":".github/workflows/lint.yml"},
 {"id":4,"name":"Pipeline bug","state":"$pbs","path":".github/workflows/pipeline-bug.yml"},
 {"id":5,"name":"Reusable","state":"active","path":".github/workflows/_reuse.yml"},
 {"id":6,"name":"Off","state":"disabled_manually","path":".github/workflows/off.yml"},
 {"id":7,"name":"meta-release","state":"active","path":".github/workflows/meta-release.yml"},
 {"id":8,"name":"dotnet-release","state":"active","path":".github/workflows/dotnet-release.yml"}]}
JSON
  exit ;;
esac
# The last run of one workflow: commit-stage red (tracked by #3), qa-stage red (untracked), lint green, the watcher green;
# meta-release (a tag-push pipeline) is red on its tag run and green on main, so it is red only when read on any ref.
case "$path" in */actions/workflows/*/runs*)
  id="$(sed -nE 's#.*/workflows/([0-9]+)/runs.*#\1#p' <<<"$path")"
  case "$r/$id" in runsbroken/2) echo "HTTP 500" >&2; exit 1 ;; esac
  run() { printf '{"workflow_runs":[{"conclusion":"%s","html_url":"%s","updated_at":"%s"}]}\n' "$1" "$2" "${3:-2099-01-01T00:00:00Z}"; }
  case "$r/$id" in
    red/4) run failure https://github.com/o/red/actions/runs/9 ;;
    new/4) echo '{"workflow_runs":[]}' ;;
    stale/4) run success https://github.com/o/stale/actions/runs/8 2020-01-01T00:00:00Z ;;
    clean/1|*/1) run failure "u1-$r" ;;
    clean/2|*/2) [ "$r" = clean ] && run success u2 || run failure u2 ;;
    r/8) run failure u8 ;;
    */7) case "$path" in *branch=*) run success u7main ;; *) run failure u7tag ;; esac ;;
    *) run success "u$id" ;;
  esac | jq -r "$jqf"; exit ;;
esac
case "$path" in repos/o/spell/issues*) echo '[{"number":9,"title":"Pipeline red: Commit_Stage.yml"}]' | jq -r "$jqf"; exit ;; esac
case "$path" in repos/o/clean/issues*) echo '[]' | jq -r "$jqf"; exit ;; esac
jq -r "$jqf" <<'JSON'
[{"number":3,"title":"Pipeline red: commit-stage"},
 {"number":4,"title":"Flaky login test"},
 {"number":5,"title":"Pipeline red: acceptance-stage","pull_request":{}},
 {"number":7,"title":"Pipeline red: release"}]
JSON
SH
chmod +x "$tmp/bin/gh"
# scope.sh stubbed (optivem/claude-skills#826): $STUB_SCOPE's text when set, else no scope.json (the current repo only).
cat > "$tmp/bin/stub-scope.sh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB_DIR/scope.log"
if [ -n "${STUB_SCOPE:-}" ]; then printf '%s\n' "$STUB_SCOPE"; else echo "scope current 1"; echo "o/r ."; fi
SH
export PATH="$tmp/bin:$PATH" STUB_DIR="$tmp" OPTIVEM_SCOPE_SH="$tmp/bin/stub-scope.sh"

repo="$tmp/repo"; mkdir -p "$repo/.github/workflows"; git -C "$repo" init -q; git -C "$repo" remote add origin https://github.com/o/r.git
printf 'name: commit-stage\non: push\n' > "$repo/.github/workflows/commit-stage.yml"
printf 'name: dotnet-release\non:\n  workflow_call:\n  workflow_dispatch:\n' > "$repo/.github/workflows/dotnet-release.yml"  # a called workflow (#792)
printf 'name: meta-release\non:\n  push:\n    tags:\n      - "meta-v*"\n' > "$repo/.github/workflows/meta-release.yml"

out="$(bash "$src/scripts/pipeline-bugs.sh" -C "$repo" 2>&1)"; rc=$?
check "lists only open pipeline Bugs, PRs left out" '[ $rc -eq 0 ] && [ "$out" = "$(printf "o/r#3 Pipeline red: commit-stage\no/r#7 Pipeline red: release")" ]'
check "open issues of any label; runs read by pipeline-runs.sh, reusable and disabled workflows never read" 'grep -q "^repos/o/r/issues?state=open&sort=created" "$tmp/calls.log" && grep -q "^repos/o/r/actions/workflows?per_page=100" "$tmp/calls.log" && ! grep -qE "workflows/(5|6)/runs" "$tmp/calls.log"'
check "a plain pipeline on the default branch, a tag-push pipeline and the watcher on any ref" 'grep -q "workflows/1/runs?.*&branch=main" "$tmp/calls.log" && grep "workflows/7/runs" "$tmp/calls.log" | grep -qv "branch=" && grep "workflows/4/runs" "$tmp/calls.log" | grep -qv "branch="'
check "a called workflow (only workflow_call / workflow_dispatch) is never read (#792)" '! grep -q "workflows/8/runs" "$tmp/calls.log"'
check "a passing watcher prints no monitor line" '! grep -q "^monitor" <<<"$out"'

: > "$tmp/calls.log"
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/a --repo o/broken --repo o/b 2>&1)"; rc=$?
check "a repo that can't be read fails loudly, the others still list" '[ $rc -eq 1 ] && grep -q "could not list the open issues of o/broken: HTTP 404" <<<"$out" && grep -q "^o/a#3 " <<<"$out" && grep -q "^o/b#7 " <<<"$out"'
check "no scan: only issue list, workflow list and last-run calls, no log download" '! grep -v "/issues?" "$tmp/calls.log" | grep -qvE "/actions/(permissions$|workflows(\?|/[0-9]+/runs\?))"'

# The watchers (optivem/claude-skills#618, #696), the page's rules: failed, disabled, stale and unreadable are reported.
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/red 2>&1)"; rc=$?
check "failed watcher: a monitor failed line with the run link, Bugs still listed" '[ $rc -eq 0 ] && grep -qx "monitor o/red failed failure https://github.com/o/red/actions/runs/9" <<<"$out" && grep -q "^o/red#3 " <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/off 2>&1)"
check "disabled watcher: a monitor failed disabled line" 'grep -q "^monitor o/off failed disabled " <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/stale 2>&1)"
check "stale watcher (last run over 7 days old): a monitor failed stale line" 'grep -qx "monitor o/stale failed stale https://github.com/o/stale/actions/runs/8" <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/gone 2>&1)"; rc=$?
check "unreadable workflows: exit 1, named, and no watcher counted as passing" '[ $rc -eq 1 ] && grep -q "o/gone: could not list the workflows" <<<"$out" && grep -q "^monitor o/gone unreadable no pipeline-bug.yml workflow" <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/new 2>&1)"; rc=$?
check "no completed watcher run yet: a monitor unreadable line" 'grep -qx "monitor o/new unreadable no completed pipeline-bug.yml run yet" <<<"$out"'

# --red: red pipelines no open Bug names (the red trunk gate, optivem/claude-skills#784), read as the page reads them (#791).
out="$(bash "$src/scripts/pipeline-bugs.sh" -C "$repo" --red 2>&1)"; rc=$?
check "--red: the untracked red pipelines, a failed tag-push run included, tracked and green ones left out" '[ $rc -eq 0 ] && [ "$(grep "^red " <<<"$out" | LC_ALL=C sort)" = "$(printf "red o/r untracked QA Stage\tu2\nred o/r untracked meta-release\tu7tag")" ] && grep -q "^o/r#3 " <<<"$out"'
# A Bug titled in another spelling (case, `-`/`_`/space, `.yml`) still tracks its workflow (optivem/claude-skills#872);
# a different workflow (qa-stage) stays untracked.
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/spell --red 2>&1)"; rc=$?
check "--red: a Bug in another spelling tracks commit-stage; qa-stage stays untracked" '[ $rc -eq 0 ] && ! grep -q "untracked commit-stage" <<<"$out" && grep -q "^red o/spell untracked QA Stage" <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/r 2>&1)"
check "without --red: no red line" '! grep -q "^red " <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/clean --red --empty-note 2>&1)"; rc=$?
check "--red --empty-note: an untracked red pipeline is something to fix" '[ $rc -eq 0 ] && grep -q "^red o/clean untracked commit-stage" <<<"$out" && ! grep -q "^nothing to fix" <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/runsbroken --red --empty-note 2>&1)"; rc=$?
check "--red: an unreadable last run fails loudly, never green" '[ $rc -eq 1 ] && grep -q "o/runsbroken: could not read the last run of qa-stage" <<<"$out" && ! grep -q "nothing to fix" <<<"$out"'

# Actions turned off on purpose (optivem/claude-skills#890): one info line, no runs read, nothing red; an unreadable
# permission is never "off".
: > "$tmp/calls.log"
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/noact --red 2>&1)"; rc=$?
check "Actions off: the info line, no red or monitor line" '[ $rc -eq 0 ] && grep -qx "info o/noact actions-disabled: pipelines not checked" <<<"$out" && ! grep -qE "^(red|monitor) " <<<"$out"'
check "Actions off: no workflow or run is read, the open Bugs still listed" '! grep -q "actions/workflows" "$tmp/calls.log" && grep -q "^o/noact#3 " <<<"$out"'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/noperm --red --empty-note 2>&1)"; rc=$?
check "permission unreadable: exit 1, a monitor unreadable line with the cause, never off" '[ $rc -eq 1 ] && grep -q "^monitor o/noperm unreadable could not read actions/permissions: HTTP 403" <<<"$out" && ! grep -q "actions-disabled" <<<"$out" && ! grep -q "nothing to fix" <<<"$out" && grep -q "^red o/noperm untracked QA Stage" <<<"$out"'

# implement --pipelines --repo <name> (optivem/claude-skills#695): the Bugs oldest first, or one "nothing to fix" line.
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/r --empty-note 2>&1)"; rc=$?
check "--empty-note with Bugs: only the Bugs, oldest first" '[ $rc -eq 0 ] && [ "$out" = "$(printf "o/r#3 Pipeline red: commit-stage\no/r#7 Pipeline red: release")" ]'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/clean --empty-note 2>&1)"; rc=$?
check "--empty-note with none: one nothing-to-fix line, exit 0" '[ $rc -eq 0 ] && [ "$out" = "nothing to fix: no open pipeline Bug in o/clean" ]'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/clean 2>&1)"; rc=$?
check "without --empty-note none prints nothing" '[ $rc -eq 0 ] && [ -z "$out" ]'
out="$(bash "$src/scripts/pipeline-bugs.sh" --repo o/broken --empty-note 2>&1)"; rc=$?
check "--empty-note never says nothing to fix when a repo was not read" '[ $rc -eq 1 ] && ! grep -q "nothing to fix" <<<"$out"'

# The coverage line (optivem/claude-skills#826): a check over fewer repos than scope.json lists says so, never a bare green.
out="$(STUB_SCOPE="$(printf 'scope scope.json 3 /w/home/scope.json\no/clean /w/clean\no/a /w/a\nmissing o/b /w/b')" \
  bash "$src/scripts/pipeline-bugs.sh" --repo o/clean --empty-note 2>&1)"; rc=$?
check "--empty-note over 1 of 3 scope.json repos: nothing to fix, then the coverage line" '[ $rc -eq 0 ] && [ "$out" = "$(printf "nothing to fix: no open pipeline Bug in o/clean\ncoverage checked 1 of 3 scope.json repos; not checked: o/a, o/b")" ]'
out="$(STUB_SCOPE="$(printf 'scope scope.json 1 /w/home/scope.json\no/clean /w/clean')" bash "$src/scripts/pipeline-bugs.sh" --repo o/clean --empty-note 2>&1)"
check "--empty-note over every scope.json repo: no coverage line" '[ "$out" = "nothing to fix: no open pipeline Bug in o/clean" ]'
out="$(STUB_SCOPE="$(printf 'scope scope.json 2 /w/home/scope.json\no/clean /w/clean\no/a /w/a')" bash "$src/scripts/pipeline-bugs.sh" --repo o/clean 2>&1)"
check "without --empty-note: no coverage line" '! grep -q "^coverage" <<<"$out"'

# --scope-default (optivem/claude-skills#826): every scope.json repo plus the given one, read through scope.sh.
: > "$tmp/scope.log"
out="$(STUB_SCOPE="$(printf 'scope scope.json 2 /w/home/scope.json\no/clean /w/clean\no/a /w/a')" \
  bash "$src/scripts/pipeline-bugs.sh" --scope-default -C "$repo" --empty-note 2>&1)"; rc=$?
check "--scope-default, scope.json present: its repos and the current one, scope.sh --scope --missing from the clone" '[ $rc -eq 0 ] && grep -q "^o/r#3 " <<<"$out" && grep -q "^o/a#3 " <<<"$out" && grep -qx -- "-C $repo --scope --missing" "$tmp/scope.log" && ! grep -q "^coverage" <<<"$out"'
out="$(STUB_SCOPE="$(printf 'scope scope.json 2 /w/home/scope.json\no/r /w/r\no/clean /w/clean')" bash "$src/scripts/pipeline-bugs.sh" --scope-default --repo o/r 2>&1)"
check "--scope-default: a repo both given and listed is checked once" '[ "$(grep -c "^o/r#3 " <<<"$out")" -eq 1 ]'
out="$(bash "$src/scripts/pipeline-bugs.sh" --scope-default --repo o/clean --empty-note 2>&1)"; rc=$?
check "--scope-default, no scope.json: only the given repo" '[ $rc -eq 0 ] && [ "$out" = "nothing to fix: no open pipeline Bug in o/clean" ]'
out="$(STUB_SCOPE="$(printf 'scope scope.json 2 /w/home/scope.json\no/clean /w/clean\nmissing o/a /w/my a')" \
  bash "$src/scripts/pipeline-bugs.sh" --scope-default --repo o/clean --empty-note 2>&1)"; rc=$?
check "--scope-default, a missing clone: a missing line, read by name, exit 1, never nothing to fix" '[ $rc -eq 1 ] && grep -qx "missing o/a no clone at /w/my a" <<<"$out" && grep -q "^o/a#3 " <<<"$out" && ! grep -q "nothing to fix" <<<"$out"'
out="$(OPTIVEM_SCOPE_SH=/nonexistent/scope.sh bash "$src/scripts/pipeline-bugs.sh" --scope-default --repo o/clean --empty-note 2>&1)"; rc=$?
check "--scope-default, scope.sh fails: exit 1, named, never nothing to fix" '[ $rc -eq 1 ] && grep -q "could not read the scope.json repos" <<<"$out" && ! grep -q "nothing to fix" <<<"$out"'

out="$(bash "$src/scripts/pipeline-bugs.sh" --bogus 2>&1)"; rc=$?; export rc
check "bad argument exits 2" '[ $rc -eq 2 ]'

# A stalled gh call (optivem/claude-skills#870): a gh that never answers ends at OPTIVEM_GH_TIMEOUT with a message that
# names the repo and the call, never a silent hang and never an empty list.
mkdir -p "$tmp/stall"; printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$tmp/stall/gh"; chmod +x "$tmp/stall/gh"
t0="$(date +%s)"
out="$(PATH="$tmp/stall:$PATH" OPTIVEM_GH_TIMEOUT=2 timeout 25 bash "$src/scripts/pipeline-bugs.sh" --repo o/stuck 2>&1)"; rc=$?
took=$(( $(date +%s) - t0 ))
check "stalled gh: fails within the limit, not after the outer 25 s (rc $rc, ${took}s)" '[ $rc -ne 0 ] && [ "$took" -lt 20 ]'
check "stalled gh: names the repo and the call" 'grep -q "gh timed out after 2s (o/stuck): gh api --paginate repos/o/stuck/issues" <<<"$out"'

echo "pipeline-bugs.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
