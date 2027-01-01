#!/usr/bin/env bash
# Is each repo set up, so that its red pipelines and findings reach a ticket? Implement's setup gate
# (optivem/claude-skills#881).
#
# Usage: setup-gate.sh [--now <iso>] [--runs-dir <dir>] [<clone dir>...]
#   <clone dir>  the gate for these clones; none: the current directory's scope (scope.sh --missing). Prints per repo that is
#                not set up `setup <owner/repo> <problem>; <problem>...`, `watcher <owner/repo> <problem>; fix: <its own fix>` (setup
#                can't repair a watcher that is there), `unread <owner/repo> <what>` (a read failed) or `missing <owner/repo> no clone
#                at <path>`, then one `fix: /optivem:setup ...` line for the `setup` lines (`--repo <name>` for one repo); every repo
#                set up: one line `setup ok: <N> repos`.
#   --runs-dir <dir>  the pipelines.sh outputs the start-up saved (pipeline-bugs.sh --save-runs): a repo's file is
#                read instead of its runs (a failed read saved there stays `unread`); a repo without one is read here
#                (optivem/claude-skills#903)
#   --now <iso>  the time a watcher's silence is counted from (tests; default: now)
# A repo needs setup when: its pipeline-bug caller is missing, can't be read or leaves an active pipeline unwatched; it has
# `sonar.enabled` and no sonar-findings workflow; it lacks a label the skills use; or a watcher (pipeline-bug,
# sonar-findings) is disabled, failed its last run or completed none for 7 days, so a red pipeline may have filed nothing.
# Calls per repo: those of `gh optivem actions status` (pipelines.sh) plus the labels (1 per 100). Read only.
#
# Exit codes: 0 every repo is set up, 1 the scope or a clone could not be resolved, 2 bad arguments, 3 a repo needs setup,
#   could not be read whole or has no clone.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"
gh_time_limit

usage() { sed -n '5,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

# The verdict, over one repo's facts.
rules='
def watcher_problem($now):
  if (.enabled | not) then "disabled" elif .state == "fail" then "failed"
  elif .at != null and (($now | fromdateiso8601) - (.at | fromdateiso8601)) > 168 * 3600 then "silent" else null end;
def watcher_text($p): "watcher \(.file).yml " + {disabled: "is disabled", failed: "failed its last run", silent: "completed no run for 7 days"}[$p]
  + (if .url then " (\(.url))" else "" end);
def watcher_fix($p; $repo):
  if $p == "disabled" then "gh workflow enable \(.file).yml -R \($repo)"
  elif $p == "failed" then "repair what failed in that run, then re-run it"
  elif .file == "sonar-findings" then "gh workflow run sonar-findings.yml -R \($repo)"
  else "run any pipeline it watches (gh workflow run <pipeline>.yml -R \($repo)); the watcher runs when that completes" end;
def config_problems: [
  (if .setup.watcher == "bad" then "no pipeline-bug.yml watcher" elif .setup.watcher == "unreadable" then "its pipeline-bug.yml watcher can not be read" else empty end),
  (if ((.setup.unwatched // []) | length) > 0 then "pipeline-bug.yml does not watch \(.setup.unwatched | join(", "))" else empty end),
  (if .setup.sonar == "bad" then "no sonar-findings.yml watcher" else empty end),
  (if ((.setup.missingLabels // []) | length) > 0 then "missing labels \(.setup.missingLabels | join(", "))" else empty end) ];'

now="" runs_dir="" args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --now) [ $# -ge 2 ] || usage; now="$2"; shift 2 ;;
    --runs-dir) [ $# -ge 2 ] || usage; runs_dir="$2"; shift 2 ;;
    -*) usage ;;
    *) args+=("$1"); shift ;;
  esac
done
[ -n "$now" ] || now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

work="$(mktemp -d)"; trap 'rm -rf "$work" "$errf"' EXIT
if command -v cygpath >/dev/null 2>&1; then work="$(cygpath -m "$work")"; fi  # Git Bash: a C:/ path the native jq can open

labels_of() { # <owner/repo> <work prefix>: its label names, lowercase, as a JSON list; every page, so a full page never hides one
  local page=1 url body rc have='[]'
  while :; do
    url="repos/$1/labels?per_page=100"; [ "$page" -eq 1 ] || url+="&page=$page"
    rc=0; body="$(gh_t api -H "X-GitHub-Api-Version: 2026-03-10" "$url" 2>/dev/null)" || rc=$?
    [ "$rc" -eq 0 ] || return 1
    printf '%s' "$body" >"$2.labels"
    have="$(jq -c --slurpfile b "$2.labels" '. + [$b[0][].name | ascii_downcase]' <<<"$have")" || return 1
    [ "$(jq length "$2.labels" | tr -d '\r')" -eq 100 ] || break
    page=$((page + 1))
  done
  printf '%s' "$have"
}

collect() { # <owner/repo> <clone dir> <work prefix> [<runs file>]
  local repo="$1" path="$2" tag="$3" runs="${4:-}" errs=() labels check sonar off=false on why
  # The gate skips the watcher checks of a repo with Actions turned off (optivem/claude-skills#890); labels still count.
  if on="$(bash "$here/pipelines.sh" "$repo" --enabled 2>"$tag.en")"; then
    [ "$on" != false ] || { off=true; : >"$tag.off"; runs="$tag.none"; echo '{"runs":[],"errors":[]}' >"$runs"; }
  else
    errs+=("could not read actions/permissions: $(head -n1 "$tag.en")")
  fi
  if [ -z "$runs" ]; then
    runs="$tag.pr"; bash "$here/pipelines.sh" "$repo" "$path" >"$runs" 2>"$tag.pe"
  fi
  if ! { [ -s "$runs" ] && jq -e '(.runs | type) == "array"' "$runs" >/dev/null 2>&1; }; then
    why=""; [ ! -s "$tag.pe" ] || why=": $(head -n1 "$tag.pe" | sed "s#^optivem: $repo: ##")"
    runs="$tag.none"; jq -nc --arg w "$why" '{runs: [], errors: ["could not read the pipeline runs\($w)"]}' >"$runs"
  fi
  labels="$(labels_of "$repo" "$tag")" || { errs+=("could not list the labels"); labels=null; }
  check="$(bash "$here/pipeline-bug-workflow.sh" --check "$path" 2>/dev/null | tr -d '\r' | head -n1)"
  sonar="$(bash "$here/config.sh" --get sonar.enabled "$path" 2>/dev/null | tr -d '\r')" || errs+=("could not read the settings")
  ! $off || { check=none; sonar=false; }
  # The runs grow with the repo: a file, never an argument (Windows' ~32k command-line limit, optivem/claude-skills#830).
  jq -n -c --arg repo "$repo" --slurpfile prf "$runs" --argjson labels "$labels" --arg check "$check" --arg sonar "$sonar" \
    --argjson errs "$(printf '%s\n' "${errs[@]+"${errs[@]}"}" | jq -R -s 'split("\n") | map(select(length > 0))')" '
    ($prf[0].runs) as $runs
    | ["p0","p1","p2","p3","decision","spike","human","deferred","live-check","setup","stuck","run","pending-verification"] as $need
    | ($runs | map(select(.role == "pipeline"))) as $pl
    | ([$check | capture("unwatched=(?<u>\\[[^]]*\\])").u | (try fromjson catch [])] | first // []) as $unw
    | { repo: $repo, errors: (($prf[0].errors // []) + $errs), watchers: ($runs | map(select(.role == "watcher"))),
        setup: {
          watcher: (if ($check | startswith("missing")) then "bad" elif ($check | startswith("none")) or ($pl | length) == 0 then "na"
                    elif $check == "" or ($check | startswith("stale unreadable")) then "unreadable" else "ok" end),
          unwatched: [$pl[] | select(.name as $n | $unw | index([$n])) | .name],
          # missing only when every read error is about another workflow: any other one could hide the watcher,
          # which `unread` then says (optivem/claude-skills#1041)
          sonar: (if $sonar != "true" then "na" elif any($runs[]; .file == "sonar-findings") then "ok"
                  elif all($prf[0].errors // [] | .[]; test("^could not read (the last run of (?!sonar-findings: )|the triggers of )")) then "bad"
                  else "unreadable" end),
          missingLabels: (if $labels == null then null else [$need[] | select(. as $x | $labels | index([$x]) | not)] end) } }'
}

repos=() paths=() bad=0
if [ ${#args[@]} -gt 0 ]; then
  for d in "${args[@]}"; do
    s="$(git -C "$d" remote get-url origin 2>/dev/null | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')"
    [ -n "$s" ] || { echo "optivem: $d has no github origin" >&2; exit 1; }
    repos+=("$s"); paths+=("$d")
  done
else
  sc="$(bash "$here/scope.sh" --missing | tr -d '\r')" || { echo "optivem: could not resolve the scope of the current directory (scope.sh failed)" >&2; exit 1; }
  while read -r r p; do
    [ -n "${r:-}" ] || continue
    if [ "$r" = missing ]; then echo "missing ${p%% *} no clone at ${p#* }"; bad=1; else repos+=("$r"); paths+=("$p"); fi
  done < <(tail -n +2 <<<"$sc")
  [ ${#repos[@]} -gt 0 ] || [ "$bad" -eq 1 ] || { echo "optivem: no repo in scope" >&2; exit 1; }
fi
for i in "${!repos[@]}"; do
  saved=""; [ -z "$runs_dir" ] || [ ! -f "$runs_dir/${repos[$i]/\//@}.json" ] || saved="$runs_dir/${repos[$i]/\//@}.json"
  collect "${repos[$i]}" "${paths[$i]}" "$work/$i" "$saved" >"$work/$i.json" &
done
wait
need=()
for i in "${!repos[@]}"; do
  r="${repos[$i]}"
  [ ! -f "$work/$i.off" ] || echo "info $r actions-disabled: pipelines not checked"
  if ! lines="$(jq -r --arg now "$now" "$rules"'
      (config_problems | if length > 0 then "setup \(join("; "))" else empty end),
      (.repo as $r | .watchers[] | watcher_problem($now) as $p | select($p != null) | "watcher \(watcher_text($p)); fix: \(watcher_fix($p; $r))"),
      (.errors[] | "unread \(.)")' "$work/$i.json" 2>/dev/null | tr -d '\r')" \
    || [ ! -s "$work/$i.json" ]; then lines="unread its setup could not be checked"; fi
  [ -n "$lines" ] || continue
  bad=1
  while read -r kind text; do
    [ "$kind" != setup ] || need+=("$r")
    printf '%s %s %s\n' "$kind" "$r" "$text"
  done <<<"$lines"
done
case ${#need[@]} in 0) ;; 1) echo "fix: /optivem:setup --repo ${need[0]#*/}" ;; *) echo "fix: /optivem:setup" ;; esac
[ "$bad" -eq 0 ] || exit 3
echo "setup ok: ${#repos[@]} repos"
