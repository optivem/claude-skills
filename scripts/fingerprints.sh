#!/usr/bin/env bash
# Which tickets did a skill already look at, and have not changed since? (optivem/claude-skills#546, #547)
# Usage: fingerprints.sh unchanged --skill triage|refine -C <dir> --list <file>
#          print `{"number":N,"questions":[...]}` (JSON Lines) for each issue of the list whose fingerprint equals
#          the one the skill stored at its last pass
#        fingerprints.sh record --skill triage|refine -C <dir> --list <file> [--numbers 1,2,3] [--keep <numbers>] [--read <numbers>] [--questions <file>] [--now <iso>]
#          store the fingerprints of the list's issues (only --numbers when given: refine stores the candidates left in
#          the backlog; an empty value stores none, optivem/claude-skills#943) and the skill's record time; --questions: a JSON object {"<number>": [{"s":"later|deferred|open","t":"<question>"}]}
#          kept next to the fingerprint (refine's pending questions)
#          --numbers, --keep, --read: numbers separated by commas or spaces (optivem/claude-skills#1056)
#          --keep (with --numbers, optivem/claude-skills#1008): these issues, when still in the list, keep what is stored
#          for them, neither refreshed nor dropped (refine's topics this run did not check again); --numbers wins
#          --read (required with --skill triage, optivem/claude-skills#950): the tickets the pass read ("" for none);
#          a ticket is stored only when it is one of them or equals its stored fingerprint, so a changed ticket the pass
#          did not read gets none and is not counted as unchanged next time
#
# Did a ticket change between the read and the write of one sitting? (optivem/claude-skills#1032)
# Usage: fingerprints.sh note [--scope <s>] <ref>...    remember how each ticket looks now: run it when it is read, and
#                                                       again after your own write to it (`noted <ref>`, `closed <ref> <reason>`)
#        fingerprints.sh check [--if-noted] <ref>...    right before a write: `same <ref>`, `changed <ref>` or
#                                                       `closed <ref> <reason>` (--if-noted: a ticket never noted is `unnoted <ref>`, or
#                                                       `closed`)
#        fingerprints.sh against --list <file> <ref>... the same three answers, against the list the tickets were read from
#        fingerprints.sh gone                           `closed <ref> <reason>` for each ticket this session noted today and
#                                                       closed since (every page of each repo; each said once)
#        fingerprints.sh forget <ref>...
# A ticket looks the same while its title, body and comment count are (note and check leave out the plugin's own `In run`
# and claim comments). Stored per session and ticket in ~/.claude/optivem-seen (OPTIVEM_SEEN_DIR overrides it), so one
# session never sees another's note or takes its notice. The session: OPTIVEM_SEEN_SCOPE, else $CLAUDE_CODE_SESSION_ID,
# else $CLAUDE_SESSION_ID; `note --scope` notes for another one (the session whose stored answer waits). A read that fails is
# an error, never `same`. check and against exit 3 when a ticket changed or is closed, 1 when one could not be judged.
#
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
usage() { sed -n '3,16p;/^# Usage: fingerprints.sh note/,/^#        fingerprints.sh forget/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
cmd="${1:-}"; [ -n "$cmd" ] || usage; shift

seen="${OPTIVEM_SEEN_DIR:-$HOME/.claude/optivem-seen}"
scope="${OPTIVEM_SEEN_SCOPE-${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-}}}"
[ "$cmd" != note ] || [ "${1:-}" != --scope ] || { [ -n "${2:-}" ] || usage; scope="$2"; shift 2; }
scope="${scope//[^A-Za-z0-9._-]/_}"
[ -z "$scope" ] || seen="$seen/$scope"
seen_file() { local r="${1%#*}"; echo "$seen/${r//\//__}__${1##*#}"; }
# The ticket $1 now: l_state, l_reason and, as JSON, l_json.
look() {
  local r="${1%#*}" n="${1##*#}"
  l_json="$(ghs api "repos/$r/issues/$n" --jq '{state, reason: (.state_reason // ""), title, body: (.body // ""), comments: (.comments // 0)}')" \
    || { cat "$errf" >&2; die "could not read $1"; }
  l_state="$(jqr .state <<<"$l_json")"; l_reason="$(jqr .reason <<<"$l_json")"
}
# The hash of the looked-at ticket $1; $2: the comment count (default: its comments without the plugin's own notes).
seen_hash() {
  local count="${2:-}" ids h
  if [ -z "$count" ]; then
    count="$(jqr .comments <<<"$l_json")"
    if [ "$count" != 0 ]; then
      ids="$(ghs api --paginate "repos/${1%#*}/issues/${1##*#}/comments" \
        --jq '.[] | select((.body // "") | test("^(In run |optivem-claim:)") | not) | .id')" || { cat "$errf" >&2; die "could not read the comments of $1"; }
      count="$(tr -d '\r' <<<"$ids" | grep -c . || true)"
    fi
  fi
  h="$(jq -r --arg c "$count" '[.title, (.body | gsub("\r"; "") | sub("\n+$"; "")), $c] | join("\u0001") | @base64' <<<"$l_json" | tr -d '\r\n' | sha1sum)" \
    || die "could not read $1 (jq failed)"
  echo "${h:0:10}"
}
is_ticket() { [[ "$1" =~ ^[^/#[:space:]]+/[^/#[:space:]]+#[0-9]+$ ]] || usage; }

case "$cmd" in
  note|check|against)
    . "$here/lib.sh"; gh_time_limit; trap 'rm -f "$errf"' EXIT
    ifnoted=false list=""
    if [ "$cmd" = check ] && [ "${1:-}" = --if-noted ]; then ifnoted=true; shift; fi
    if [ "$cmd" = against ]; then [ "${1:-}" = --list ] && [ -f "${2:-}" ] || usage; list="$2"; shift 2; fi
    [ $# -gt 0 ] || usage
    rc=0
    for ref in "$@"; do
      is_ticket "$ref"; f="$(seen_file "$ref")"
      if [ "$cmd" = check ] && [ ! -f "$f" ]; then
        if $ifnoted; then
          look "$ref"
          if [ "$l_state" = closed ]; then echo "closed $ref $l_reason"; rc=3; else echo "unnoted $ref"; fi
          continue
        fi
        die "$ref was never noted (fingerprints.sh note): what it looked like when it was read is unknown"
      fi
      look "$ref"
      if [ "$cmd" = note ]; then
        h="$(seen_hash "$ref")"
        mkdir -p "$seen" && echo "$h $(date +%s) 0" > "$f" || die "could not write $f"
        if [ "$l_state" = closed ]; then echo "closed $ref $l_reason"; else echo "noted $ref"; fi
        continue
      fi
      if [ "$l_state" = closed ]; then echo "closed $ref $l_reason"; rc=3; continue; fi
      if [ "$cmd" = check ]; then
        read -r was _ < "$f" || die "could not read $f"
      else
        entry="$(jq -c --argjson n "${ref##*#}" 'select(.number == $n)' "$list" | tr -d '\r')" || die "could not read the issue list $list"
        [ -n "$entry" ] || die "$ref is not in the issue list $list"
        now_json="$l_json"; l_json="$(jq -c '{title, body: (.body // ""), comments: (.comments // 0)}' <<<"$entry")"
        was="$(seen_hash "$ref" "$(jqr .comments <<<"$l_json")")"; l_json="$now_json"
      fi
      if [ "$cmd" = check ]; then h="$(seen_hash "$ref")"; else h="$(seen_hash "$ref" "$(jqr .comments <<<"$l_json")")"; fi
      if [ "$h" = "$was" ]; then echo "same $ref"; else echo "changed $ref"; rc=3; fi
    done
    exit "$rc" ;;
  gone)
    . "$here/lib.sh"; gh_time_limit; trap 'rm -f "$errf"' EXIT
    [ $# -eq 0 ] || usage
    [ -d "$seen" ] || exit 0
    open=()
    while IFS= read -r f; do
      read -r _ _ told < "$f" || continue
      [ "$told" = 0 ] && open+=("$f")
    done < <(find "$seen" -maxdepth 1 -type f -mmin -1440)
    [ ${#open[@]} -gt 0 ] || exit 0
    since="$(date -u -d '-1 day' +%Y-%m-%dT%H:%M:%SZ)"
    for r in $(printf '%s\n' "${open[@]##*/}" | sed -E 's/__[0-9]+$//' | sort -u); do
      repo="${r/__//}"
      out="$(ghs api --paginate "repos/$repo/issues?state=closed&since=$since&per_page=100" --jq '.[] | "\(.number) \(.state_reason // "")"')" \
        || { cat "$errf" >&2; die "could not list the closed tickets of $repo"; }
      while read -r n reason; do
        f="$seen/${r}__$n"
        printf '%s\n' "${open[@]}" | grep -qxF -- "$f" || continue
        read -r h at _ < "$f" && echo "$h $at 1" > "$f" || die "could not write $f"
        echo "closed $repo#$n $reason"
      done <<<"$(tr -d '\r' <<<"$out")"
    done
    exit 0 ;;
  forget)
    for ref in "$@"; do [[ "$ref" =~ ^[^/#[:space:]]+/[^/#[:space:]]+#[0-9]+$ ]] || usage; rm -f "$(seen_file "$ref")"; done
    exit 0 ;;
esac

case "$cmd" in unchanged|record) ;; *) usage ;; esac
. "$here/lib.sh"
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
# Every entry of the three number lists is a number (a leading # is fine); any other is named (optivem/claude-skills#1056).
check_nums() { # <option> <value>
  local e; local -a entries=()
  IFS=$', \t\r\n' read -r -d '' -a entries <<<"$2" || true   # read -d '' always ends on end of input, with status 1
  for e in ${entries[@]+"${entries[@]}"}; do
    [[ "$e" =~ ^#?[0-9]+$ ]] || { echo "fingerprints.sh: $1: not a ticket number: $e" >&2; exit 2; }
  done
}
check_nums --numbers "$numbers"
check_nums --keep "$keep_nums"
check_nums --read "$read_nums"
[ "$cmd $skill $have_read" != "record triage false" ] || usage
[ -n "$now" ] || now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
repo="$(repo_of "$dir")"
name=OPTIVEM_FINGERPRINTS

store="{}"; have=0
out=""; rc=0
out="$(gh_t api "repos/$repo/actions/variables/$name" --jq .value 2>"$errf")" || rc=$?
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

# A number the list does not have is never stored: say it, rather than a bare recorded=0 (optivem/claude-skills#1056).
say_missing() { # <option> <value>
  local missing
  missing="$(tr -c '0-9' '\n' <<<"$2" | awk 'NR == FNR { open[$1] = 1; next } length && !($0 in open) { printf "%s%s", sep, $0; sep = " " }' <(printf '%s\n' "$hashes") -)"
  [ -z "$missing" ] || echo "fingerprints.sh: $1: not in the list, so not stored: $missing" >&2
}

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
  say_missing --numbers "$numbers"
  say_missing --read "$read_nums"
  q="{}"; [ -z "$qfile" ] || q="$(tr -d '\r' <"$qfile")"
  printf '%s\n' "$q" >"$qf"
  new="$(jq -c -R -s --arg s "$skill" --arg at "$now" --arg nums "$numbers" --argjson only "$only" --arg read "$read_nums" --arg kept "$keep_nums" --argjson haveread "$have_read" --slurpfile qq "$qf" --slurpfile st "$sfile" '
    $qq[0] as $q | $st[0] as $store
    | ([$nums | splits("[^0-9]+")] | map(select(length > 0))) as $keep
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
    gh_t api -X PATCH "repos/$repo/actions/variables/$name" -f name="$name" -f value="$new" >/dev/null 2>"$errf" || { cat "$errf" >&2; die "could not write $name on $repo (needs repo admin)"; }
  else
    gh_t api -X POST "repos/$repo/actions/variables" -f name="$name" -f value="$new" >/dev/null 2>"$errf" || { cat "$errf" >&2; die "could not write $name on $repo (needs repo admin)"; }
  fi
  echo "recorded=$(jq -r --arg s "$skill" '.[$s].f | length' <<<"$new")"
  ;;
esac
