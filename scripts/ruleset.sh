#!/usr/bin/env bash
# Branch ruleset for a public trunk-based repo (optivem/claude-skills#277): every branch except the default one gets
# "Restrict creations" with an empty bypass list, so a session or a person can't open a branch (the guard-branch.sh hook
# is the client-side half). Idempotent: a ruleset of the same name is updated in place, never duplicated.
#
# Usage: ruleset.sh [--check] [clone-dir...]   (default: the current directory's repo)
#   (default)  create or update the ruleset (POST/PUT repos/<owner>/<repo>/rulesets)
#   --check    read-only: report whether the ruleset is there (in any position; any other flag: exit 2, nothing runs)
# One line per repo: `ok ruleset <slug>: ...`, `info ruleset <slug>: ...` (nothing to do or not possible here: report
# it once, ask nothing) or `warn ruleset <slug>: ...` (--check: missing). Exit 1 when a gh call fails (the message names it).
# Setting `allowedBranches` (globs, e.g. ["rehearsal/*"]) is written into the ruleset's exclude list next to ~DEFAULT_BRANCH.
# Skipped with an `info` line: a repo whose branchingStrategy is not trunk-based, and a private repo (on the GitHub free
# plan, rulesets work on public repos only).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"
name="optivem: trunk only (no branches besides the default)"
check=false dirs=()
# Every argument is read before anything runs, so a flag after the clone can't turn a read into a write (#936).
for a in "$@"; do
  case "$a" in
    --check) check=true ;;
    -*) echo "optivem: ruleset.sh: unknown option $a; usage: ruleset.sh [--check] [clone-dir...]" >&2; exit 2 ;;
    *) dirs+=("$a") ;;
  esac
done
set -- ${dirs[@]+"${dirs[@]}"}
[ "$#" -gt 0 ] || set -- "."

# The body is built per repo: its `allowedBranches` patterns (optivem/claude-skills#426) join ~DEFAULT_BRANCH in the exclude
# list as refs/heads/<pattern>, so those branches may be created; a re-run writes the same list again.
make_body() { # $1 JSON array of allowedBranches patterns
  jq -n --arg n "$name" --argjson a "$1" '{name:$n, target:"branch", enforcement:"active", bypass_actors:[],
    conditions:{ref_name:{include:["~ALL"], exclude:(["~DEFAULT_BRANCH"] + ($a | map("refs/heads/" + .)))}}, rules:[{type:"creation"}]}'
}

rc=0
for d in "$@"; do
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: $d is not a git clone" >&2; rc=1; continue; }
  url="$(git -C "$top" remote get-url origin 2>/dev/null || true)"
  slug="$(sed -nE 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\2#p' <<<"${url%.git}")"
  [ -n "$slug" ] || { echo "optivem: $top has no github.com origin" >&2; rc=1; continue; }
  strategy="$(bash "$here/config.sh" --get branchingStrategy "$top" | tr -d '\r')"
  if [ "${strategy:-trunk-based}" != trunk-based ]; then
    echo "info ruleset $slug: branchingStrategy is $strategy, so branches are expected; no ruleset"; continue
  fi
  allowed="$(bash "$here/config.sh" --get allowedBranches "$top" 2>/dev/null | tr -d '\r' || true)"
  jq -e 'type == "array" and all(.[]; type == "string")' <<<"${allowed:-[]}" >/dev/null 2>&1 || { echo "optivem: allowedBranches in $top is not a list of strings" >&2; rc=1; continue; }
  body="$(make_body "${allowed:-[]}")"
  private="$(gh_t api "repos/$slug" --jq .private | tr -d '\r')" || { echo "optivem: gh api repos/$slug failed; check gh auth and access" >&2; rc=1; continue; }
  if [ "$private" = true ]; then
    echo "info ruleset $slug: private repo, skipped (on the GitHub free plan, rulesets work on public repos only; the guard-branch.sh hook still applies)"; continue
  fi
  ids="$(gh_t api "repos/$slug/rulesets" --jq ".[] | select(.name == \"$name\") | .id" | tr -d '\r')" || { echo "optivem: gh api repos/$slug/rulesets failed; the token needs admin rights on the repo" >&2; rc=1; continue; }
  id="$(head -n1 <<<"$ids")"
  if $check; then
    if [ -n "$id" ]; then echo "ok ruleset $slug: present (id $id)"
    else echo "warn ruleset $slug: no branch ruleset; fix: bash scripts/ruleset.sh <clone> (or /optivem:setup ruleset)"; fi
    continue
  fi
  if [ -n "$id" ]; then
    printf '%s' "$body" | gh_t api -X PUT "repos/$slug/rulesets/$id" --input - >/dev/null || { echo "optivem: updating the ruleset on $slug failed (needs admin rights)" >&2; rc=1; continue; }
    echo "ok ruleset $slug: updated (id $id)"
  else
    printf '%s' "$body" | gh_t api -X POST "repos/$slug/rulesets" --input - >/dev/null || { echo "optivem: creating the ruleset on $slug failed (needs admin rights)" >&2; rc=1; continue; }
    echo "ok ruleset $slug: created"
  fi
done
exit "$rc"
