#!/usr/bin/env bash
# The deterministic part of implement's pre-work checks, in one call per run (optivem/claude-skills#345): read-only, REST only.
#
# Usage: prework.sh [-C <clone dir>] <ref>...
#   <ref>        owner/repo#N, an issue URL, or #N / N (the repo of -C, default: the current directory)
#   -C <dir>     the clone of the current repo; other repos' clones come from workspace.sh (not-before needs one)
# Prints one JSON line per ticket:
#   {"ref","state","assignees":[...],"labels":[...],"type":"" when none,"outside":bool (author not OWNER/MEMBER/COLLABORATOR),
#    "blockers":["owner/repo#M",...] (open blocked-by links),
#    "not_before":{"version":null|"x.y.z","verdict":"none"|"released"|"waiting"|"unknown"},
#    "done_when":bool (a `## Done when` heading or a bold `**Done when**` line), "open_questions":N (unticked `- [ ]` under
#    `## Open questions` or a bold `**Open questions**` line), "decisions":bool (a `## Decisions` heading or bold `**Decisions**` line), "refined":bool (done_when and open_questions 0)}
#    "reparked":bool (the latest own-people comment is a "Not refined"/"Parked" comment newer than the last body edit:
#    the ticket came back to ready unchanged, so park it again without reading it)
# A ticket with open_questions > 0 and decisions true needs the judgment of whether its Decisions answer them.
# What stays judgment (the caller's): already done, size, lanes, whether the Done when is testable. Comments are read here only for
# `reparked` (own people, one call, only for a ticket with comments); anything else is comments.sh. A ticket that can't be read prints {"ref","error":"..."} and the script goes on (exit 1 at the end).
#
# Exit codes: 0 ok, 1 a ticket could not be read, 2 bad arguments, 5 a repo isn't attached to this session (cloud session).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

dir=.
refs=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    -*) usage ;;
    *) refs+=("$1"); shift ;;
  esac
done
[ "${#refs[@]}" -gt 0 ] || usage

cur=""
cur_repo() { [ -n "$cur" ] || cur="$(repo_of "$dir")" || die "could not resolve the repo of '$dir' from its origin remote"; echo "$cur"; }
# The clone of <owner/repo>: -C when it is that repo, else workspace.sh's path, else empty.
clone_of() {
  if [ "$(cur_repo)" = "$1" ]; then echo "$dir"; return; fi
  bash "$here/workspace.sh" "$dir" 2>/dev/null | awk -v r="$1" '$1 == r { print $2; exit }' || true
}

rc_all=0
for arg in "${refs[@]}"; do
  case "$arg" in
    https://github.com/*/*/issues/*) a="${arg#https://github.com/}"; repo="${a%%/issues/*}"; num="${a##*/issues/}"; num="${num%%[/?#]*}" ;;
    */*#*) repo="${arg%%#*}"; num="${arg#*#}" ;;
    \#*|[0-9]*) repo="$(cur_repo)"; num="${arg#\#}" ;;
    *) echo "optivem: '$arg' is not an issue ref (owner/repo#N, an issue URL, or #N)" >&2; exit 2 ;;
  esac
  [[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$arg' is not an issue ref (owner/repo#N, an issue URL, or #N)" >&2; exit 2; }
  ref="$repo#$num"

  if ! issue="$(ghs api "repos/$repo/issues/$num" 2>"$errf")"; then
    jq -nc --arg ref "$ref" --arg e "$(head -c 300 "$errf" | tr '\n' ' ')" '{ref: $ref, error: ("could not read the issue: " + $e)}'
    rc_all=1; continue
  fi
  blockers="$(ghs api "repos/$repo/issues/$num/dependencies/blocked_by" --paginate \
    --jq '[.[] | select(.state == "open") | ((.repository_url | sub(".*/repos/"; "")) + "#" + (.number | tostring))]' 2>/dev/null | jq -sc 'add // []')" || blockers='[]'
  [ -n "$blockers" ] || blockers='[]'

  # reparked (optivem/claude-skills#384): the latest comment by the repo's own people is a "Not refined"/"Parked" park
  # comment newer than the last body edit, so the ticket came back to ready unchanged. One comments call, and only when
  # the ticket has comments; one GraphQL call (REST has no body-edit time), and only when that comment is a park.
  reparked=false
  if [ "$(jq '.comments // 0' <<<"$issue")" -gt 0 ]; then
    if ! last="$(ghs api --paginate "repos/$repo/issues/$num/comments"         --jq '.[] | select((.author_association // "") | IN("OWNER", "MEMBER", "COLLABORATOR")) | {at: .created_at, body: (.body // "")}'         2>"$errf" | jq -sc 'last // empty')"; then
      jq -nc --arg ref "$ref" '{ref: $ref, error: "could not read the comments"}'; rc_all=1; continue
    fi
    if [ -n "$last" ] && jq -e '.body | test("^[[:space:]]*(Not refined|Parked)"; "i")' <<<"$last" >/dev/null; then
      owner="${repo%%/*}"; name="${repo#*/}"
      if ! edited="$(ghs api graphql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){issue(number:$n){lastEditedAt}}}'           -f o="$owner" -f r="$name" -F n="$num" --jq '.data.repository.issue.lastEditedAt // ""' 2>"$errf")"; then
        jq -nc --arg ref "$ref" '{ref: $ref, error: "could not read the last body edit"}'; rc_all=1; continue
      fi
      base="$(printf %s "$edited" | tr -d '[:cntrl:]')"; [ -n "$base" ] || base="$(jq -r .created_at <<<"$issue")"
      jq -e --arg base "$base" '.at > $base' <<<"$last" >/dev/null && reparked=true
    fi
  fi

  line="$(jq -c --arg ref "$ref" --argjson reparked "$reparked" --argjson blockers "$blockers" "$nb_jq"'
    def lines: (.body // "") | gsub("\r"; "") | split("\n");
    def heading(t): test("^(#{2,}[[:space:]]*" + t + "|[*][*][[:space:]]*" + t + "[[:space:]]*:?[[:space:]]*[*][*]:?)"; "i");
    (lines) as $l
    | ([$l | to_entries[] | select(.value | heading("open questions")) | .key] | .[0]) as $oq
    | (if $oq == null then 0
       else ($l[($oq + 1):]) as $rest
            | ([range(0; $rest | length) | select($rest[.] | test("^(#{1,6}[[:space:]]|[*][*][^*]+[*][*]:?[[:space:]]*$)"))] | .[0]) as $stop
            | (if $stop == null then $rest else $rest[:$stop] end)
            | map(select(test("^[[:space:]]*[-*][[:space:]]+\\[ \\]"))) | length end) as $nq
    | ([$l[] | select(heading("done when"))] | length > 0) as $dw
    | {ref: $ref, state: .state, assignees: [.assignees[].login], labels: [.labels[].name],
       type: (.type.name // ""), outside: ((.author_association // "") | ascii_upcase | IN("OWNER", "MEMBER", "COLLABORATOR") | not),
       blockers: $blockers, nb: (.body | not_before),
       done_when: $dw, open_questions: $nq, decisions: ([$l[] | select(heading("decisions"))] | length > 0),
       refined: ($dw and $nq == 0), reparked: $reparked}' <<<"$issue")"

  nb="$(jq -r '.nb // ""' <<<"$line")"
  verdict=none
  if [ -n "$nb" ]; then
    clone="$(clone_of "$repo")"
    if [ -z "$clone" ]; then verdict=unknown
    else
      nrc=0; bash "$here/not-before.sh" -C "$clone" "$nb" >/dev/null 2>&1 || nrc=$?
      case "$nrc" in 0) verdict=released ;; 1) verdict=waiting ;; *) verdict=unknown ;; esac
    fi
  fi
  jq -c --arg v "$verdict" '(.nb) as $nb | del(.nb) | .not_before = {version: $nb, verdict: $v}' <<<"$line"
done
exit "$rc_all"
