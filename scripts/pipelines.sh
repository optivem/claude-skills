#!/usr/bin/env bash
# The pipelines of one repo, read by `gh optivem actions status --json`: the one reader of which pipelines are red, for the
# red trunk gate (pipeline-bugs.sh --red), the setup gate (setup-gate.sh) and status.sh (optivem/claude-skills#901).
#
# Usage: pipelines.sh <owner/repo> [<clone dir>]
#        pipelines.sh <owner/repo> --enabled
#   <clone dir>    the repo's clone, only for its workflow files' triggers. gh-optivem always reads the repo by name: inside a
#                  clone it asks GraphQL which repo that is, which a cloud session blocks. By name it can't see the triggers,
#                  so with a clone a workflow that only others call is left out here (its caller's run counts), and one that
#                  runs on tag pushes gets its last run on any ref (1 REST call each).
#   --enabled      only say whether Actions is on for the repo (repos/<repo>/actions/permissions, needs admin): prints
#                  true or false; exit 3 with the cause on stderr when it can't be read, never read as off
#                  (optivem/claude-skills#890)
# Prints one JSON object: {"runs": [{role: pipeline|watcher, file, name, enabled, state: pass|fail|none, conclusion, url, at,
#   waiting, tracking, trackingError}], "errors": [<what could not be read>], "waitingErrors": [<why the runs that wait for an
#   approval could not be read>]}. state is the last completed run's (a run that
#   waits for an approval is in `waiting`); fail: failure, timed_out, startup_failure or action_required.
# Exit codes: 0 every last run read (waitingErrors don't count: they change no state), 3 some reads failed (each an `errors` entry, the object still printed), 1 nothing could be
#   read (gh-optivem missing, too old or failing: the cause on stderr, nothing on stdout, so
#   never taken for green), 2 bad arguments.
# Time limit: 5 times OPTIVEM_GH_TIMEOUT, since the command makes many GitHub calls.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"
gh_time_limit

usage() { sed -n '5,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

repo="" path="" enabled=false
while [ $# -gt 0 ]; do
  case "$1" in
    --enabled) enabled=true; shift ;;
    -*) usage ;;
    *) if [ -z "$repo" ]; then repo="$1"; elif [ -z "$path" ]; then path="$1"; else usage; fi; shift ;;
  esac
done
[[ "$repo" == */* ]] || usage

work="$(mktemp -d)"; trap 'rm -rf "$work" "$errf"' EXIT
if command -v cygpath >/dev/null 2>&1; then work="$(cygpath -m "$work")"; fi  # Git Bash: a C:/ path the native programs can open
timed_out() { [ "$1" -eq 124 ] || [ "$1" -eq 137 ]; }

if $enabled; then
  rc=0; gh_t api -H "X-GitHub-Api-Version: 2026-03-10" "repos/$repo/actions/permissions" >"$work/out" 2>"$work/err" || rc=$?
  if timed_out "$rc"; then echo "gh timed out after ${OPTIVEM_GH_TIMEOUT}s ($repo): gh api repos/$repo/actions/permissions" >&2; exit 3; fi
  [ "$rc" -eq 0 ] || { echo "$(tr -d '\r' <"$work/err" | head -n1 | grep . || echo "gh api failed (exit $rc)")" >&2; exit 3; }
  v="$(jq -r '.enabled' "$work/out" 2>/dev/null | tr -d '\r')"
  case "$v" in true|false) echo "$v"; exit 0 ;; esac
  echo "actions/permissions of $repo answered neither true nor false" >&2; exit 3
fi

fail() { echo "optivem: $repo: $*" >&2; exit 1; }
[[ "$OPTIVEM_GH_TIMEOUT" =~ ^[0-9]+$ ]] || fail "OPTIVEM_GH_TIMEOUT '$OPTIVEM_GH_TIMEOUT' is not a whole number of seconds"
t="$OPTIVEM_GH_TIMEOUT"
limited() { if [ "$t" -gt 0 ] && command -v timeout >/dev/null 2>&1; then timeout -k 5 "$@"; else shift; "$@"; fi; }

rc=0; limited "$t" bash "$here/gh-optivem.sh" check >"$work/out" 2>"$work/err" </dev/null || rc=$?
! timed_out "$rc" || fail "gh optivem --version timed out after ${t}s"
[ "$rc" -eq 0 ] || fail "$(head -n1 "$work/err" | sed 's/^optivem: //')"

[ -z "$path" ] || [ -d "$path" ] || fail "no clone at $path"
# --repo is looked up in a workspace first, and fails outside one: this one has no repo of that name (a space is in no
# GitHub name), so the repo is always read by name.
mkdir -p "$work/ws/no clone/.git" && echo '{"folders": [{"path": "no clone"}]}' >"$work/ws/none.code-workspace" || fail "could not write to $work"
# Output to files, never a pipe: a call that is stopped must not leave this waiting for its child.
rc=0; OPTIVEM_GH_TIMEOUT="$((t * 5))" GH_OPTIVEM_WORKSPACE="$work/ws" gh_t optivem actions status --json --repo "$repo" >"$work/out" 2>"$work/err" </dev/null || rc=$?
! timed_out "$rc" || fail "gh optivem actions status timed out after $((t * 5))s; retry, or raise OPTIVEM_GH_TIMEOUT"
why="$(tr -d '\r' <"$work/err" | grep . | head -n1)"
jq -e '(.repos | length) == 1 and (.repos[0]
    | (.errors | type) == "array" and (.workflows | type) == "array"
      and all(.workflows[]; (.role | IN("pipeline", "watcher")) and (.state | IN("pass", "fail", "waiting", "none"))))' "$work/out" >/dev/null 2>&1 \
  || fail "gh optivem actions status gave no answer that can be read (exit $rc${why:+: $why})"
[ "$rc" -eq 0 ] || [ "$(jqr '.repos[0].errors | length' "$work/out")" -gt 0 ] || fail "gh optivem actions status failed (exit $rc${why:+: $why})"
# The two texts below are gh-optivem's for a failed read of the waiting runs; any other text stays an error.
jq -c '.repos[0] | (.errors | map(select(test("^could not (list the runs waiting for approval|read the environment run [0-9]+ waits for): ")))) as $w
  | {errors: (.errors - $w), waitingErrors: $w, runs: [.workflows[]
      | if .state == "waiting" then .state = (if .at == null then "none" else "pass" end) else . end]}' "$work/out" >"$work/runs"

# `<called|tag|plain|unparsed> <file name>` per workflow file of the clone. called: its only triggers are workflow_call,
# perhaps with workflow_dispatch (its own runs are old manual ones, optivem/claude-skills#792); unparsed: no top-level `on:`.
triggers() {
  awk '
    function add(t) { gsub(/[^a-z_]/, "", t); if (t == "") return; if (t == "workflow_call") wc = 1; else if (t != "workflow_dispatch") other = 1 }
    function flush() { if (name != "") print (!seen ? "unparsed" : (wc && !other ? "called" : (tag ? "tag" : "plain"))) " " name
      name = FILENAME; sub(/.*\//, "", name); wc = other = tag = seen = inon = cind = push = 0 }
    FNR == 1 { flush() }
    { sub(/\r$/, ""); l = $0; sub(/[ \t]+#.*$/, "", l); if (l ~ /^[ \t]*(#|$)/) next; match(l, /^ */); ind = RLENGTH }
    ind == 0 { inon = (l ~ /^("on"|'"'"'on'"'"'|on):/); cind = 0
               if (inon) { seen = 1; if (l ~ /push/ && l ~ /tags/) tag = 1
                 v = l; sub(/^[^:]*:[ \t]*/, "", v); k = split(v, a, /[][, \t]+/); for (i = 1; i <= k; i++) add(a[i]) }
               push = 0; next }
    inon { if (cind == 0) cind = ind
           if (ind == cind) { t = l; sub(/:.*/, "", t); add(t) }
           if (l ~ /^ *push:/) { push = 1; pind = ind; if (l ~ /tags/) tag = 1; next }
           if (push && ind <= pind) push = 0
           if (push && l ~ /^ *tags:/) tag = 1 }
    END { flush() }' "$@"
}
edit() { jq -c "$@" "$work/runs" >"$work/next" && mv "$work/next" "$work/runs" || fail "could not work out the runs"; }
if [ -n "$path" ]; then
  shopt -s nullglob; files=("$path"/.github/workflows/*.yml "$path"/.github/workflows/*.yaml)
  [ ${#files[@]} -eq 0 ] || triggers "${files[@]}" >"$work/triggers" || fail "could not read the workflow files of $path"
  while read -r kind w; do
    n="${w%.*}"; case "$kind $n" in plain\ *|*\ _*|*\ pipeline-bug|*\ sonar-findings) continue ;; esac
    jq -e --arg f "$n" 'any(.runs[]; .file == $f) or any(.errors[]; startswith("could not read the last run of \($f): "))' "$work/runs" >/dev/null || continue
    case "$kind" in
      called) edit --arg f "$n" '.runs |= map(select(.file != $f)) | .errors |= map(select(startswith("could not read the last run of \($f): ") | not))' ;;
      unparsed) edit --arg f "$n" '.runs |= map(select(.file != $f)) | .errors += ["could not read the triggers of \($f)"]' ;;
      tag)
        rc=0; gh_t api -H "X-GitHub-Api-Version: 2026-03-10" "repos/$repo/actions/workflows/$w/runs?status=completed&per_page=30&exclude_pull_requests=true" >"$work/tag" 2>"$work/err" </dev/null || rc=$?
        cause="$(tr -d '\r' <"$work/err" | grep . | head -n1)"; ! timed_out "$rc" || cause="gh timed out after ${t}s"
        if [ "$rc" -ne 0 ] || ! jq -e '(.workflow_runs | type) == "array"' "$work/tag" >/dev/null 2>&1; then
          edit --arg f "$n" --arg c "${cause:-no answer that can be read}" '.runs |= map(select(.file != $f)) | .errors += ["could not read the last run of \($f): \($c)"]'
        else  # a full page of only pull request runs says nothing about the pipeline
          edit --arg f "$n" --slurpfile b "$work/tag" '($b[0].workflow_runs) as $all
            | ([$all[] | select((.event // "") | startswith("pull_request") | not)][0]) as $r
            | if $r == null and ($all | length) >= 30 then .runs |= map(select(.file != $f)) | .errors += ["could not read the last run of \($f): its last 30 runs are all pull request runs"]
              else .runs |= map(if .file != $f or (.url == ($r.html_url // null) and .conclusion == ($r.conclusion // null)) then . else
                del(.tracking, .trackingError) + {conclusion: ($r.conclusion // null), url: ($r.html_url // null), at: ($r.updated_at // null),
                  state: (if $r == null then "none" elif ($r.conclusion | IN("failure", "timed_out", "startup_failure", "action_required")) then "fail" else "pass" end)}
                | if .state == "fail" then .trackingError = "not searched for a tag run" else . end end) end'
        fi ;;
    esac
  done < <([ ! -f "$work/triggers" ] || cat "$work/triggers")
fi
tr -d '\r' <"$work/runs"
jq -e '.errors == []' "$work/runs" >/dev/null || exit 3
