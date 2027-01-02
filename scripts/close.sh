#!/usr/bin/env bash
# Comment on an issue, then close it (REST). One script call, so a single allow rule covers it: auto mode has
# denied a raw `gh api -X PATCH ... state=closed` in unattended runs (optivem/claude-skills#122).
#
# Usage: close.sh <owner/repo#N> <comment-file> [--reason completed|not_planned|duplicate] [--commented] [--ready-dependents [--scope <repos>]]
#   <owner/repo#N>   the issue (#N or N: the current directory's repo)
#   <comment-file>   the closing comment's body (e.g. "Done in <sha>."); posted first
#   --reason         the close reason (default completed; /optivem:triage uses not_planned for obsolete and duplicates)
#   --commented      the comment is already on the issue (a close cut off after it, apply-plan.sh): don't post it again
#   --ready-dependents  free the tickets it blocked (below); --scope: the run's repos, comma-separated
# A comment for a public repo that names a private repo of the account is refused and the issue stays open
# (public-text.sh, optivem/claude-skills#973), exit 1.
# An issue already closed is left as it is (no comment); prints `closed <ref>` or `already closed <ref>`.
# An open issue is not closed as completed while it has the `stuck` label or an unticked `- [ ]` under `Open questions`
# (optivem/claude-skills#904): nothing is written, the message names which, exit 3. --reason not_planned and duplicate close it.
# Its native status is then set to Done (optivem/claude-skills#259), or to Not planned or Duplicate for those reasons, since
# GitHub ties the two and Done would turn the reason into completed; the reason is read back, and another one is an error
# (optivem/claude-skills#1089). Also for an issue already closed (a retry after a failed move), which keeps its reason:
# closing does not move the status itself. A story (a `status:` label) keeps its status, which only the story
# flow moves (`gh optivem tickets move` refuses it): prints `left the status of <ref> - ...`, and the rest still runs.
# A parent follows its children (optivem/claude-skills#708): when the closed issue is a sub-issue and its open parent then
# has no open sub-issue left, the parent is closed as completed too (this script, so up the chain), with a comment listing
# the closed sub-issues; prints `closed parent <ref>`. Also checked for an issue already closed (a retry). A parent that is
# stuck or has an open question stays open: `left parent <ref> - <why>`, exit 0. On a parent that isn't private, the
# sub-issues of a repo that isn't public (or can't be read) and isn't in namedPrivateRepos or homeRepo are left out of
# that comment, ref and title, and only counted: "and 1 in a private repo" (optivem/claude-skills#1068).
#
# --ready-dependents (optivem/claude-skills#737; /optivem:implement passes it): each open ticket the closed one blocked
# (native blocked-by links) that is in Backlog (or has no status), refined (a `Done when` section, no unticked `- [ ]`
# under `Open questions`), with no draft `## Design` or `## Mockup` section (optivem/claude-skills#1094), not itself
# labelled `stuck`, `deferred` (or `parked`), `human` or `decision` (`left <ref> - labelled <label>`), not assigned to
# another person (`left <ref> - assigned to <logins>`; optivem/claude-skills#1103), and whose open
# blockers none block by the shared blocker-kind rule (blocker-kind.sh,
# optivem/claude-skills#733, #812: a queue wait in a repo of the run, the closed ticket's repo, the dependent's repo and
# --scope, or a live check), moves to Ready: `ready <ref>`. Every other one prints `left <ref> - <why>`. A ticket whose
# body has a `Not before: [<owner/repo>] <version>` line waits until that version is out (not-before.sh,
# optivem/claude-skills#920): `left <ref> - waiting on release <version> of <repo>`; an unreadable wait is left too. One
# with a `Not for implement:` line (optivem/claude-skills#1077) stays: `left <ref> - not for implement: <what>`.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 not closed (stuck or an open question), 5 the repo isn't attached to
# this session (cloud session).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bk_defs="$(bash "$here/blocker-kind.sh" jq)"  # the shared blocker-kind rule (optivem/claude-skills#812)

# The unticked `- [ ]` lines under `Open questions` of the body on stdin, one per line.
open_questions() {
  tr -d '\r' | awk '
    /^[[:space:]]*(#+[[:space:]]*|\*\*)Open questions/ { oq = 1; next }
    oq && /^[[:space:]]*(#+[[:space:]]|\*\*[A-Z])/ { oq = 0 }
    oq && /^[[:space:]]*- \[ \] / { sub(/^[[:space:]]*- \[ \] /, ""); print }'
}

usage() { sed -n '5,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
. "$here/public-text.sh"
gh_time_limit

ref="" file="" reason=completed ready_deps="" scope="" commented=""
while [ $# -gt 0 ]; do
  case "$1" in
    --ready-dependents) ready_deps=1; shift ;;
    --commented) commented=1; shift ;;
    --scope) [ -n "${2:-}" ] || usage; scope="$2"; shift 2 ;;
    --reason) [ -n "${2:-}" ] || usage; reason="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) if [ -z "$ref" ]; then ref="$1"; elif [ -z "$file" ]; then file="$1"; else usage; fi; shift ;;
  esac
done
[ -n "$ref" ] && [ -n "$file" ] || usage
case "$reason" in completed|not_planned|duplicate) ;; *) echo "optivem: --reason must be completed, not_planned or duplicate" >&2; exit 2 ;; esac
[ -s "$file" ] || { echo "optivem: comment file '$file' is missing or empty" >&2; exit 2; }

ref="${ref%$'\r'}"  # a ref from jq -r on Windows ends in CR (optivem/claude-skills#882)
case "$ref" in
  */*#*) repo="${ref%%#*}"; num="${ref#*#}" ;;
  \#*|[0-9]*) repo="$(repo_of)" || die "could not resolve the current repo for '$ref'; write it as owner/repo#N"
              num="${ref#\#}" ;;
  *) echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2 ;;
esac
[[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$ref' is not an issue ref (owner/repo#N or #N)" >&2; exit 2; }

issue="$(ghs api "repos/$repo/issues/$num")" || die "could not read $repo#$num"
state="$(jq -r .state <<<"$issue" | tr -d '\r')"
if [ "$state" = closed ]; then
  reason="$(jqr '.state_reason // "completed"' <<<"$issue")" || die "could not read the close reason of $repo#$num"  # it stays as it is
  echo "already closed $repo#$num"   # still falls through to the label swap, so a retry after a failed move fixes it
else
  if [ "$reason" = completed ]; then
    # A closed ticket is in nobody's queue, so its open question would be lost (optivem/claude-skills#904).
    why=""
    [ -z "$(jq -r '.labels[]?.name | ascii_downcase | select(. == "stuck")' <<<"$issue")" ] || why="the stuck label"
    q="$(jq -r '.body // ""' <<<"$issue" | open_questions)"
    [ -z "$q" ] || why="${why:+$why and }an unticked open question: $(head -n1 <<<"$q")"
    if [ -n "$why" ]; then
      echo "optivem: $repo#$num not closed as completed, it has $why (answer it, or close with --reason not_planned)" >&2
      exit 3
    fi
  fi
  if [ -z "$commented" ]; then
    check_public_text "$repo" . comment "$(cat "$file")" || exit 1
    ghs api "repos/$repo/issues/$num/comments" -F "body=@$file" --jq .html_url >/dev/null \
      || die "could not comment on $repo#$num"
  fi
  ghs api -X PATCH "repos/$repo/issues/$num" -f state=closed -f "state_reason=$reason" --jq .state >/dev/null \
    || die "commented, but could not close $repo#$num"
  echo "closed $repo#$num"
fi
bash "${OPTIVEM_TICKET_LOCK_SH:-$here/ticket-lock.sh}" release "$repo#$num" --any >/dev/null || die "closed $repo#$num, but could not release its lock (run close.sh again to retry)"  # optivem/claude-skills#1084

# GitHub ties the closing status to the reason (optivem/claude-skills#1089): Done makes any ticket `completed`.
case "$reason" in not_planned) end="Not planned" ;; duplicate) end=Duplicate ;; *) end=Done ;; esac
# Set the native status to Done, or the closed ticket keeps In progress (optivem/claude-skills#355, #259). Idempotent.
st="$(bash "$here/gh-optivem.sh" tickets -R "$repo" status "$repo#$num")" \
  || die "closed $repo#$num, but could not read its status, so it was not moved to $end (run close.sh again to retry)"
story="$(jqr '[.labels[]?.name | select(startswith("status:"))] | first // ""' <<<"$issue")" || die "closed $repo#$num, but could not read its labels"
if [ "$st" != "$end" ] && [ -n "$story" ]; then
  echo "left the status of $repo#$num - ${st:-none}: it is a story (label $story), which only the story flow moves"
elif [ "$st" != "$end" ]; then
  case "$end" in
    Done) bash "$here/gh-optivem.sh" tickets -R "$repo" move "$repo#$num" done >/dev/null ;;
    Duplicate) ghs api -X PATCH "repos/$repo/issues/$num" -f state=closed -f state_reason=duplicate --jq .state >/dev/null ;;  # the status alone is refused
    *) ghs api "${status_api[@]}" -X PATCH "repos/$repo/issues/$num" -f "status=$end" >/dev/null ;;
  esac || die "closed $repo#$num, but could not move it to $end (run close.sh again to retry)"
  echo "moved $repo#$num to $end"
fi
if [ "$end" != Done ]; then
  now="$(ghs api "${status_api[@]}" "repos/$repo/issues/$num" --jq '"\(.state_reason // "none") \(.status.name // "none")"')" \
    || die "closed $repo#$num, but could not read its close reason back"
  [ "${now%% *}" = "$reason" ] || die "closed $repo#$num as $reason, but GitHub now says ${now%% *} (status ${now#* }): set it on the ticket's page (Close as ...)"
  [ "${now#* }" = "$end" ] || [ -n "$story" ] || die "closed $repo#$num as $reason, but its status is ${now#* }, not $end"
fi

# A parent follows its children (optivem/claude-skills#708): the last sub-issue closed closes its parent.
par="$(bash "$here/gh-optivem.sh" tickets links "$repo#$num" --json | jqr '.parent // empty | "\(.ref) \(.state)"')" \
  || die "closed $repo#$num, but could not read its parent (run close.sh again to retry)"
read -r pref pstate <<<"$par"
if [ -n "${pref:-}" ] && [ "$pstate" = open ]; then
  subs="$(bash "$here/gh-optivem.sh" tickets links "$pref" --json | jqr '.sub_issues[] | [.ref, .state, (.state_reason // "-"), .title] | @tsv')" \
    || die "closed $repo#$num, but could not read the sub-issues of its parent $pref (run close.sh again to retry)"
  if [ -n "$subs" ] && ! awk -F'\t' '$2 == "open" { found = 1 } END { exit !found }' <<<"$subs"; then
    pfile="$(mktemp)"; perr="$(mktemp)"; trap 'rm -f "$errf" "$pfile" "$perr"' EXIT
    # Leave out what the parent's readers may not see (optivem/claude-skills#1068); an unread visibility is private.
    hidden=" " allow=""
    pvis="$(ghs api "repos/${pref%%#*}" --jq .visibility | tr -d '\r')" || pvis=""
    if [ "$pvis" != private ]; then
      for r in $(awk -F'\t' '{ sub(/#.*/, "", $1); if (!seen[$1]++) print $1 }' <<<"$subs"); do
        v="$(ghs api "repos/$r" --jq .visibility | tr -d '\r')" \
          || { v=""; echo "optivem: could not read whether $r is public, so its sub-issues are left out of the comment on $pref" >&2; }
        [ "$v" != public ] || continue
        if [ -z "$allow" ]; then
          { named="$(bash "$here/config.sh" --get namedPrivateRepos .)" && named="$(jq -r 'join(" ")' <<<"${named:-[]}")" \
            && home="$(bash "$here/config.sh" --get homeRepo .)"; } \
            || die "closed $repo#$num, but not its parent $pref: could not read the namedPrivateRepos or homeRepo setting (fix the settings file, then run close.sh again)"
          allow="$(tr '[:upper:]\r\n' '[:lower:]  ' <<<" $named $home ")"
        fi
        case "$allow" in *" $(tr '[:upper:]' '[:lower:]' <<<"$r") "*) ;; *) hidden+="$r " ;; esac
      done
    fi
    listed="$(awk -F'\t' -v h="$hidden" '{ r = $1; sub(/#.*/, "", r) } !index(h, " " r " ")' <<<"$subs")"
    left="$(awk -F'\t' -v h="$hidden" '{ r = $1; sub(/#.*/, "", r) } index(h, " " r " ") { n++ } END { print n + 0 }' <<<"$subs")"
    last=", the last one $repo#$num"
    case "$hidden" in *" $repo "*) last="" ;; esac
    { echo "Closed: every sub-issue is closed (optivem/claude-skills#708)$last."
      echo
      [ -z "$listed" ] || awk -F'\t' '{ printf "- %s %s (%s)\n", $1, $4, ($3 == "-" ? "closed" : $3) }' <<<"$listed"
      case "$left" in 0) ;; 1) echo "- and 1 in a private repo" ;; *) echo "- and $left in private repos" ;; esac; } > "$pfile"
    prc=0; pout="$(bash "$here/close.sh" "$pref" "$pfile" 2>"$perr")" || prc=$?
    case "$prc" in
      0) sed '1s/^closed /closed parent /' <<<"$pout" ;;
      3) echo "left parent $pref - $(sed -n 's/^.*not closed as completed, it has \(.*\) (answer it.*$/\1/p' "$perr")" ;;
      *) cat "$perr" >&2; die "closed $repo#$num, but could not close its parent $pref (run close.sh again to retry)" ;;
    esac
  fi
fi

# Free the tickets it blocked (optivem/claude-skills#737): a refined Backlog ticket with no blocker left (or only a chain
# of Ready or In progress ones) moves to Ready in the same run, so a looping run picks it up.
[ -n "$ready_deps" ] || exit 0
deps="$(ghs api --paginate "repos/$repo/issues/$num/dependencies/blocking" \
  --jq '.[] | select(.state == "open") | "\(.repository_url | sub(".*/repos/"; ""))#\(.number)"')" \
  || die "closed $repo#$num, but could not read the tickets it blocked (run close.sh again to retry)"
[ "$(grep -c . <<<"$deps")" -le 1 ] || gh_pace
me=""  # the current account, read once and only for an assigned dependent
for d in $deps; do
  dr="${d%%#*}" dn="${d#*#}"
  st="$(bash "$here/gh-optivem.sh" tickets -R "$dr" status "$d" 2>/dev/null)" || { echo "left $d - could not read its status"; continue; }
  case "$(tr '[:upper:]' '[:lower:]' <<<"$st")" in
    ''|backlog) ;;
    *) echo "left $d - status $st"; continue ;;
  esac
  dj="$(ghs api "repos/$dr/issues/$dn")" || { echo "left $d - could not read it"; continue; }
  held="$(jq -r '[.labels[]?.name | ascii_downcase | select(IN("stuck", "deferred", "parked", "human", "decision", "discussion"))] | first // ""' <<<"$dj" | tr -d '\r')"
  if [ -n "$held" ]; then echo "left $d - labelled $held"; continue; fi
  who="$(jq -r '[.assignees[]?.login] | join(",")' <<<"$dj" | tr -d '\r')"
  if [ -n "$who" ]; then
    [ -n "$me" ] || me="$(ghs api user --jq .login | tr -d '\r')" || { echo "left $d - could not read who you are"; continue; }
    others="$(tr ',' '\n' <<<"$who" | awk -v me="$me" 'tolower($0) != tolower(me)' | paste -sd, -)"
    if [ -n "$others" ]; then echo "left $d - assigned to $others"; continue; fi
  fi
  # Refine's `Not for implement:` line (optivem/claude-skills#1077): the ticket stays, and what it waits for is said.
  nfi="$(jq -r "$nfi_jq"'.body | not_for_implement // ""' <<<"$dj" | tr -d '\r')" || { echo "left $d - could not read its body"; continue; }
  if [ -n "$nfi" ]; then echo "left $d - not for implement: $nfi"; continue; fi
  body="$(jq -r '.body // ""' <<<"$dj" | tr -d '\r')"
  refined=no
  if grep -qE '^[[:space:]]*(#+[[:space:]]*|\*\*)Done when' <<<"$body" && [ -z "$(open_questions <<<"$body")" ]; then refined=yes; fi
  if [ "$refined" != yes ]; then echo "left $d - not refined (no Done when, or an open question)"; continue; fi
  draft="$(jq -r "$gate_jq"'(.body // "") | gsub("\r"; "") | split("\n") | unfenced
    | [("Design", "Mockup") as $w | select(gate($w) == "draft") | "draft " + ($w | ascii_downcase)] | join(" and ")' <<<"$dj" | tr -d '\r')" \
    || { echo "left $d - could not read its design status"; continue; }
  if [ -n "$draft" ]; then echo "left $d - $draft"; continue; fi
  bl="$(ghs api --paginate "${status_api[@]}" "repos/$dr/issues/$dn/dependencies/blocked_by" \
    --jq '.[] | select(.state == "open") | "\(.repository_url | sub(".*/repos/"; ""))#\(.number)\t\(.status.name // "")\t\([.labels[]?.name] | join(","))"')" \
    || { echo "left $d - could not read its blockers"; continue; }
  hold="$(tr -d '\r' <<<"$bl" | jq -Rrs --arg sc "$scope,$repo,$dr" "$bk_defs"'
    ($sc | split(",") | map(select(. != ""))) as $scope
    | split("\n") | map(select(. != "") | split("\t") | {ref: .[0], status: (.[1] // ""), labels: ((.[2] // "") | split(",") | map(select(. != ""))),
        outside: ((.[0] | sub("#.*"; "")) as $br | $scope | index($br) == null)})
    | map(select(blocker_kind | blocks_kind) | .ref) | join(", ")')" \
    || { echo "left $d - could not read its blockers"; continue; }
  if [ -n "$hold" ]; then echo "left $d - blocked by $hold"; continue; fi
  # A closed blocker is not a shipped one (optivem/claude-skills#920): the ticket's `Not before` line holds it.
  wait="$(jq -r "$nb_jq"'(.body | not_before) as $v | if $v == null then "" else "\($v)\t\(.body | not_before_repo // "")" end' <<<"$dj" | tr -d '\r')" \
    || { echo "left $d - could not read its release wait"; continue; }
  if [ -n "$wait" ]; then
    IFS=$'\t' read -r nbv nbr <<<"$wait"
    nbr="${nbr:-$dr}"
    nrc=0; bash "$here/not-before.sh" "$nbr" "$nbv" >/dev/null || nrc=$?
    case "$nrc" in
      0) ;;
      1) echo "left $d - waiting on release $nbv of $nbr"; continue ;;
      *) echo "left $d - could not read its release wait ($nbr $nbv, not-before.sh exit $nrc)"; continue ;;
    esac
  fi
  if bash "$here/gh-optivem.sh" tickets -R "$dr" move "$d" ready >/dev/null; then echo "ready $d"
  else echo "left $d - could not move it to Ready"; fi
done
