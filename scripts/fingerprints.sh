#!/usr/bin/env bash
# Which tickets did a skill already look at, and have not changed since? (optivem/claude-skills#546, #547)
# Usage: fingerprints.sh unchanged --skill triage|refine -C <dir> --list <file>
#          print `{"number":N,"questions":[...]}` (JSON Lines) for each issue of the list whose fingerprint equals
#          the one the skill stored at its last pass
#        fingerprints.sh record --skill triage|refine -C <dir> --list <file> [--numbers 1,2,3] [--keep <numbers>] [--read <numbers>] [--questions <file>] [--now <iso>]
#          store the fingerprints of the list's issues (only --numbers when given: refine stores the candidates left in
#          the backlog; an empty value stores none, optivem/claude-skills#943) and the skill's record time; --questions: a JSON object {"<number>": [{"s":"later|deferred|open","t":"<question>"}]}
#          kept next to the fingerprint (refine's pending questions)
#          --keep (with --numbers, optivem/claude-skills#1008): these issues, when still in the list, keep what is stored
#          for them, neither refreshed nor dropped (refine's topics this run did not check again); --numbers wins
#          --read (required with --skill triage, optivem/claude-skills#950): the tickets the pass read ("" for none);
#          a ticket is stored only when it is one of them or equals its stored fingerprint, so a changed ticket the pass
#          did not read gets none and is not counted as unchanged next time
# <file> is the output of `priority.sh open-list --body` (it carries title, body and `comments`). The fingerprint is a short
# hash of title + body + comment count: labels, assignees and board status are not part of it, so the plugin's own
# bookkeeping never brings a ticket back. No extra `gh` call per issue: one read and one write of the repo variable
# OPTIVEM_FINGERPRINTS, shared by both skills (`{"triage": {"at": <iso>, "f": {"<number>": {"h": <hash>, "q": [...]}}}, "refine": ...}`).
# An unreadable variable means nothing is unchanged (the skill re-reads everything), never an error. A value over
# 48 KB (the variable limit) is not written, with a note: the next pass re-reads everything.
#
# Exit codes: 0 ok, 1 failure (the variable could not be written), 2 bad arguments, 5 repo not attached to this session.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

cmd="${1:-}"; [ -n "$cmd" ] || usage; shift
case "$cmd" in unchanged|record) ;; *) usage ;; esac
dir=.; skill=""; list=""; numbers=""; only=false; keep_nums=""; read_nums=""; have_read=false; qfile=""; now=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --skill) [ $# -ge 2 ] || usage; skill="$2"; shift 2 ;;
    --list) [ $# -ge 2 ] || usage; list="$2"; shift 2 ;;
    --numbers) [ $# -ge 2 ] || usage; numbers="$2"; only=true; shift 2 ;;
    --keep) [ $# -ge 2 ] || usage; keep_nums="$2"; shift 2 ;;
    --read) [ $# -ge 2 ] || usage; read_nums="$2"; have_read=true; shift 2 ;;
    --questions) [ $# -ge 2 ] || usage; qfile="$2"; shift 2 ;;
    --now) [ $# -ge 2 ] || usage; now="$2"; shift 2 ;;
    *) usage ;;
  esac
done
case "$skill" in triage|refine) ;; *) usage ;; esac
[ -n "$list" ] && [ -f "$list" ] || usage
[[ "$read_nums" =~ ^[0-9,#[:space:]]*$ ]] || usage
[[ "$keep_nums" =~ ^[0-9,#[:space:]]*$ ]] || usage
[ "$cmd $skill $have_read" != "record triage false" ] || usage
[ -n "$now" ] || now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
repo="$(repo_of "$dir")"
name=OPTIVEM_FINGERPRINTS

store="{}"; have=0
out=""; rc=0
out="$(gh api "repos/$repo/actions/variables/$name" --jq .value 2>"$errf")" || rc=$?
if [ "$rc" -ne 0 ]; then
  if grep -q "$unattached" "$errf"; then echo "optivem: $repo isn't attached to this session; attach it and retry" >&2; exit 5; fi
  grep -q 'HTTP 404' "$errf" || echo "optivem: $name could not be read: nothing counts as unchanged" >&2
else
  have=1
  out="$(tr -d '\r' <<<"$out")"
  if jq -e 'type == "object"' >/dev/null 2>&1 <<<"$out"; then store="$out"; else echo "optivem: $name is malformed: nothing counts as unchanged" >&2; fi
fi

# number<TAB>hash for every issue of the list (title + body + comment count; an outside account's body is absent)
hdir="$(mktemp -d)"; trap 'rm -rf "$hdir" "$errf"' EXIT
# The store and the questions go to jq as files, never as arguments (Windows' ~32k command-line limit, optivem/claude-skills#845).
sfile="$hdir.store.json"; qf="$hdir.q.json"; trap 'rm -rf "$hdir" "$errf" "$sfile" "$qf"' EXIT
printf '%s\n' "$store" >"$sfile"
if command -v cygpath >/dev/null 2>&1; then sfile="$(cygpath -m "$sfile")"; qf="$(cygpath -m "$qf")"; fi
jq -r '[.number, ([.title, (.body // ""), ((.comments // 0) | tostring)] | join("\u0001") | @base64 | gsub("\n"; ""))] | @tsv' "$list" | tr -d '\r' \
  | while IFS=$'\t' read -r n b; do printf '%s' "$b" >"$hdir/$n"; done || { echo "optivem: cannot read the issue list $list (not the output of priority.sh open-list --body)" >&2; exit 1; }
# one sha1sum call for all of them (a process per ticket is slow)
hashes="$(cd "$hdir" && { ls | grep . >/dev/null && sha1sum -- * || true; } | awk '{ sub(/^[*]/, "", $2); print $2 "\t" substr($1, 1, 10) }')"

case "$cmd" in
unchanged)
  [ -n "$hashes" ] || exit 0
  jq -c -R -s --arg s "$skill" --slurpfile st "$sfile" '
    $st[0] as $store
    | ($store[$s].f // {}) as $f
    | split("\n") | map(select(length > 0) | split("\t")) | .[]
    | select($f[.[0]] != null and $f[.[0]].h == .[1])
    | {number: (.[0] | tonumber), questions: ($f[.[0]].q // [])}' <<<"$hashes" | tr -d '\r'
  ;;
record)
  q="{}"; [ -z "$qfile" ] || q="$(tr -d '\r' <"$qfile")"
  printf '%s\n' "$q" >"$qf"
  new="$(jq -c -R -s --arg s "$skill" --arg at "$now" --arg nums "$numbers" --argjson only "$only" --arg read "$read_nums" --arg kept "$keep_nums" --argjson haveread "$have_read" --slurpfile qq "$qf" --slurpfile st "$sfile" '
    $qq[0] as $q | $st[0] as $store
    | ($nums | split(",") | map(select(length > 0))) as $keep
    | ([$read | splits("[^0-9]+")] | map(select(length > 0))) as $seen
    | ($store[$s].f // {}) as $old
    | ([$kept | splits("[^0-9]+")] | map(select(length > 0))) as $held
    | (split("\n") | map(select(length > 0) | split("\t")[0])) as $open
    | ($old | with_entries(select(.key as $n | ($held | index($n) != null) and ($open | index($n) != null)))) as $stay
    | (split("\n") | map(select(length > 0) | split("\t"))
       | map(select(($only | not) or (.[0] as $n | $keep | index($n) != null)))
       | map(select(($haveread | not) or (.[0] as $n | $seen | index($n) != null) or $old[.[0]].h == .[1]))
       | map({key: .[0], value: ({h: .[1]} + (if ($q[.[0]] // []) | length > 0 then {q: $q[.[0]]} else {} end))}) | from_entries) as $f
    | $store | .[$s] = {at: $at, f: ($stay + $f)}' <<<"$hashes")"
  if [ "${#new}" -gt 48000 ]; then
    echo "optivem: $name would be over the 48 KB variable limit: not stored; the next pass re-reads every ticket" >&2
    echo "recorded=none"; exit 0
  fi
  if [ "$have" -eq 1 ]; then
    gh api -X PATCH "repos/$repo/actions/variables/$name" -f name="$name" -f value="$new" >/dev/null 2>"$errf" || { cat "$errf" >&2; die "could not write $name on $repo (needs repo admin)"; }
  else
    gh api -X POST "repos/$repo/actions/variables" -f name="$name" -f value="$new" >/dev/null 2>"$errf" || { cat "$errf" >&2; die "could not write $name on $repo (needs repo admin)"; }
  fi
  echo "recorded=$(jq -r --arg s "$skill" '.[$s].f | length' <<<"$new")"
  ;;
esac
