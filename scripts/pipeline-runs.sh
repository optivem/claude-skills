#!/usr/bin/env bash
# The latest completed run of each pipeline and watcher workflow of one repo: the one place that decides which pipelines
# are red, shared by the Optivem Flow page (dashboard.sh) and the red trunk gate (pipeline-bugs.sh --red), so a skill's
# status and the page can't disagree (optivem/claude-skills#791).
#
# Usage: pipeline-runs.sh <owner/repo> [<clone dir>] [--calls <file>]
#        pipeline-runs.sh <owner/repo> --enabled [--calls <file>]
#   --enabled      only say whether Actions is on for the repo (repos/<repo>/actions/permissions, needs admin): prints
#                  true or false; exit 3 with the cause on stderr when it can't be read, never read as off
#                  (optivem/claude-skills#890)
#   <clone dir>    the repo's clone: its default branch (origin/HEAD, else main) and its workflow files, whose triggers
#                  say which workflows run on tag pushes. Without it: main, and every workflow is read on main.
#   --calls <file> append one line per GitHub call (time, ok|fail, path), as dashboard.sh's calls.log
# Which workflows: every active workflow (state `active`) except reusable ones (`_*`) and, with a clone, called ones (whose
# file's only triggers are workflow_call, perhaps with workflow_dispatch: the caller's run is read) is a pipeline; pipeline-bug and
# sonar-findings are watchers, read whatever their state. (The old dashboard.readList setting is retired: every pipeline
# is read, so no red pipeline is left out.)
# Which run: the latest completed run, pull requests left out. A watcher, and a workflow its file shows runs on tag pushes
# (`on: push: tags`), are read on any ref (a tag-push run's head branch is the tag); the others on the default branch.
# Prints one JSON object: {"runs": [{role: pipeline|watcher, file, name, enabled, state: pass|fail|none, conclusion, url,
#   at}], "errors": [<what could not be read>]}. fail: failure, timed_out, startup_failure or action_required.
# Calls: 1 for the workflow list, then 1 per pipeline and watcher. Never logs, never older runs.
# Exit codes: 0 every read whole, 3 some reads failed (each an `errors` entry, the object still printed), 2 bad arguments.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
gh_time_limit

usage() { sed -n '6,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

repo="" path="" calls="" enabled=false
while [ $# -gt 0 ]; do
  case "$1" in
    --calls) [ $# -ge 2 ] || usage; calls="$2"; shift 2 ;;
    --enabled) enabled=true; shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) if [ -z "$repo" ]; then repo="$1"; elif [ -z "$path" ]; then path="$1"; else usage; fi; shift ;;
  esac
done
[[ "$repo" == */* ]] || usage

hdr=(-H "X-GitHub-Api-Version: 2026-03-10")
api() { # <path>: one GitHub call (never --paginate), logged to --calls; the body on stdout
  local body rc=0 ef; ef="$(mktemp)"
  body="$(gh_t api "${hdr[@]}" "$1" 2>"$ef")" || rc=$?
  [ "$rc" -ne 124 ] && [ "$rc" -ne 137 ] || echo "gh timed out after ${OPTIVEM_GH_TIMEOUT}s ($repo): gh api $1" >"$ef"
  [ -z "$calls" ] || printf '%s\t%s\t%s\n' "$(date -u +%H:%M:%S)" "$([ "$rc" -eq 0 ] && echo ok || echo fail)" "$1" >>"$calls"
  [ "$rc" -eq 0 ] || { tr -d '\r' <"$ef" | head -n1 >&2; rm -f "$ef"; return 1; }
  rm -f "$ef"; printf '%s' "$body"
}
if $enabled; then
  body="$(api "repos/$repo/actions/permissions")" || exit 3
  v="$(jq -r '.enabled' <<<"$body" 2>/dev/null | tr -d '\r')"
  case "$v" in true|false) echo "$v"; exit 0 ;; esac
  echo "actions/permissions of $repo answered neither true nor false" >&2; exit 3
fi
# trigger_of <workflow file>: called (its only triggers are workflow_call, perhaps with workflow_dispatch: its result is
# part of its caller's run, and its own runs are old manual ones, optivem/claude-skills#792), tag (runs on tag pushes),
# plain, or unparsed (no top-level `on:`).
trigger_of() {
  tr -d '\r' <"$1" | awk '
    function add(t) { gsub(/[^a-z_]/, "", t); if (t == "") return; n++; if (t == "workflow_call") wc = 1; else if (t != "workflow_dispatch") other = 1 }
    { l = $0; sub(/[ \t]+#.*$/, "", l); if (l ~ /^[ \t]*(#|$)/) next; match(l, /^ */); ind = RLENGTH }
    ind == 0 { inon = (l ~ /^("on"|'"'"'on'"'"'|on):/); cind = 0
               if (inon) { seen = 1; if (l ~ /push/ && l ~ /tags/) tag = 1
                 v = l; sub(/^[^:]*:[ \t]*/, "", v); k = split(v, a, /[][, \t]+/); for (i = 1; i <= k; i++) add(a[i]) }
               push = 0; next }
    inon { if (cind == 0) cind = ind
           if (ind == cind) { t = l; sub(/:.*/, "", t); add(t) }
           if (l ~ /^ *push:/) { push = 1; pind = ind; if (l ~ /tags/) tag = 1; next }
           if (push && ind <= pind) push = 0
           if (push && l ~ /^ *tags:/) tag = 1 }
    END { print (!seen ? "unparsed" : (wc && !other ? "called" : (tag ? "tag" : "plain"))) }'
}

br=main
if [ -n "$path" ]; then
  b="$(git -C "$path" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')"; [ -n "$b" ] && br="$b"
fi
errs=() runs='[]' n=0
work="$(mktemp -d)"; trap 'rm -rf "$work" "$errf"' EXIT
if command -v cygpath >/dev/null 2>&1; then work="$(cygpath -m "$work")"; fi  # Git Bash: a C:/ path the native jq can open
if body="$(api "repos/$repo/actions/workflows?per_page=100")"; then
  wfs="$(jq -c '[.workflows[] | {id, name, state, file: (.path | sub("^\\.github/workflows/"; "") | sub("\\.ya?ml$"; ""))}]' <<<"$body")" \
    || { wfs='[]'; errs+=("could not parse the workflows"); }
else wfs='[]'; errs+=("could not list the workflows"); fi

while IFS=$'\t' read -r id f st w; do
  [ -n "$id" ] || continue
  case "$f" in
    pipeline-bug|sonar-findings) role=watcher ;;
    _*) continue ;;
    *) [ "$st" = active ] || continue; role=pipeline ;;
  esac
  q="repos/$repo/actions/workflows/$id/runs?status=completed&per_page=1&exclude_pull_requests=true"
  onbr=1; [ "$role" = watcher ] && onbr=0
  if [ "$onbr" = 1 ] && [ -n "$path" ]; then
    wff=""; for x in yml yaml; do [ -f "$path/.github/workflows/$f.$x" ] && { wff="$path/.github/workflows/$f.$x"; break; }; done
    if [ -n "$wff" ]; then
      case "$(trigger_of "$wff")" in
        called) continue ;;
        tag) onbr=0 ;;
        plain) ;;
        *) errs+=("could not read the triggers of $f"); continue ;;
      esac
    fi
  fi
  [ "$onbr" = 0 ] || q+="&branch=$br"
  n=$((n + 1)); printf '%s\t%s\t%s\t%s\t%s\n' "$role" "$f" "$st" "$w" "$q" >>"$work/plan"
done < <(jq -r '.[] | [.id, .file, .state, .name] | @tsv' <<<"$wfs" | tr -d '\r')

# The runs reads, at most 8 at once (a repo with ~100 pipelines would take minutes one by one); each body in its own file.
i=0
while IFS=$'\t' read -r role f st w q; do
  i=$((i + 1))
  while [ "$(jobs -rp | wc -l)" -ge 8 ]; do wait -n 2>/dev/null || true; done
  { api "$q" >"$work/run.$i" 2>/dev/null || rm -f "$work/run.$i"; } &
done < <([ -f "$work/plan" ] && cat "$work/plan")
wait

i=0
while IFS=$'\t' read -r role f st w q; do
  i=$((i + 1))
  if [ -s "$work/run.$i" ]; then  # the run body as a file: one run with its repository objects is tens of kB (#830)
    runs="$(jq -c --arg role "$role" --arg f "$f" --arg nm "$w" --arg st "$st" --slurpfile b "$work/run.$i" '(($b[0].workflow_runs // [])[0]) as $r
      | . + [{role: $role, file: $f, name: $nm, enabled: ($st == "active"),
        state: (if $r == null then "none"
                elif ($r.conclusion | IN("failure", "timed_out", "startup_failure", "action_required")) then "fail" else "pass" end),
        conclusion: ($r.conclusion // null), url: ($r.html_url // null), at: ($r.updated_at // null)}]' <<<"$runs")" \
      || errs+=("could not parse the last run of $f")
  else errs+=("could not read the last run of $f"); fi
done < <([ -f "$work/plan" ] && cat "$work/plan")

# The runs go to jq on stdin, never as an argument: a repo with ~100 pipelines passes Windows' ~32k command-line limit
# ("Argument list too long", optivem/claude-skills#830).
jq -c --argjson errs "$(printf '%s\n' "${errs[@]+"${errs[@]}"}" | jq -R -s 'split("\n") | map(select(length > 0))')" \
  '{runs: ., errors: $errs}' <<<"$runs"
[ ${#errs[@]} -eq 0 ] || exit 3
