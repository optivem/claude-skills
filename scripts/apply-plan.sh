#!/usr/bin/env bash
# Apply a prepared refine plan in one call (optivem/claude-skills#1138): create, write, link, close, move to ready, tick,
# independent tickets side by side. Every check of a write by hand still runs: a ticket this run does not hold, one that
# changed since it was read and a refused close or move are left as they are. A step done is recorded in <plan>.journal,
# so a second call after a failure goes on and never creates a ticket twice.
#
# Usage: apply-plan.sh fetch --dir <dir> <ref>...
#          save each ticket's body as <dir>/<owner>-<repo>-<N>.md, to edit, and .md.base, what it was read as; prints
#          `<ref> <file>`. Run it after answers.sh send, so the answers are in it.
#        apply-plan.sh --run <run ref> [-C <clone>] [--jobs <N>] <plan.jsonl>
# One JSON object per line, one per ticket; file paths are relative to the plan's folder:
#   {"ref":"o/r#5", ...}                                         a ticket that exists
#   {"new":"a","repo":"o/r","title":"..","body":"a.md", ...}     one to create; "@a" names it on any line
#   "title", "body" (of an existing ticket: a fetched file), "type", "labels":[..], "unlabel":[..], "milestone":"<title>",
#   "comment":"file", "parent":"o/r#1" or "@a", "blockedBy":[..], "unlink":[..] (stale blockers),
#   "close":{"comment":"file","reason":"completed|not_planned|duplicate"}, "ready":true, "tick":"<outcome>",
#   "clone":"<dir>" (default: -C)
# New tickets are set to Backlog. Order: creates, writes, links, closes (one at a time), moves to ready, ticks.
# The whole plan is checked before the first write. A ticket with a failed or skipped step gets no later one.
# --jobs: tickets side by side (default 4; 1 when the GitHub allowance is low).
# Prints `created @a <ref>`, `done <ref>: <steps>`, `skipped <ref>: <why>`, `failed <ref> <step>: <why>` and a count.
# Exit codes: 0 all applied, 1 something was left (fix what is named, run it again), 2 a bad plan or arguments.
# Tests set OPTIVEM_APPLY_SCRIPTS to a folder of stand-ins for the scripts it calls.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sd="${OPTIVEM_APPLY_SCRIPTS:-$here}"
usage() { sed -n '7,23p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

norm() { tr -d '\r' <<<"$1"; }
body_of() { ghs api "repos/${1%#*}/issues/${1##*#}" --jq '.body // ""'; }
is_ref() { [[ "$1" =~ ^[^/#[:space:]]+/[^/#[:space:]]+#[0-9]+$ ]]; }

if [ "${1:-}" = fetch ]; then
  shift; [ "${1:-}" = --dir ] && [ -n "${2:-}" ] && [ $# -gt 2 ] || usage
  out="$2"; shift 2; mkdir -p "$out" || die "could not create $out"
  for r in "$@"; do is_ref "$r" || usage; done
  one() { local f="${1/\//-}" b; f="$out/${f/\#/-}.md"; errf="$(mktemp)"
    b="$(body_of "$1")" || { cat "$errf" >&2; die "could not read $1"; }
    norm "$b" > "$f.base" && cp "$f.base" "$f" || die "could not write $f"
    rm -f "$errf"; echo "$1 $f"; }
  [ $# -le 1 ] || gh_pace
  pids=()
  for r in "$@"; do
    while [ "$(jobs -rp | wc -l)" -ge 4 ]; do wait -n || true; done
    one "$r" & pids+=($!)
  done
  rc=0; for p in "${pids[@]}"; do wait "$p" || rc=1; done
  exit $rc
fi

run="" clone=. jobs=4 plan=""
while [ $# -gt 0 ]; do
  case "$1" in
    --run) [ -n "${2:-}" ] || usage; run="$2"; shift 2 ;;
    -C) [ -n "${2:-}" ] || usage; clone="$2"; shift 2 ;;
    --jobs) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || usage; jobs="$2"; shift 2 ;;
    -*) usage ;;
    *) [ -z "$plan" ] || usage; plan="$1"; shift ;;
  esac
done
[ -n "$run" ] && [ -f "$plan" ] || usage
plan="$(cd "$(dirname "$plan")" && pwd)/$(basename "$plan")"
base="${plan%/*}" journal="$plan.journal"
clone="$(cd "$clone" && pwd)" || die "no clone at $clone"
tmp="$(mktemp -d)" || die "could not create a temp folder"

# Two calls at once would both create.
lock="$plan.lock"
if ! mkdir "$lock" 2>/dev/null; then
  holder="$(cat "$lock/pid" 2>/dev/null)"
  [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null \
    || die "another apply-plan.sh is on this plan (pid ${holder:-not written yet}); wait for it, or remove $lock when none runs"
fi
echo $$ > "$lock/pid"
trap 'rm -rf "$tmp" "$lock"; rm -f "$errf"' EXIT
touch "$journal" || die "could not write $journal"

# --- the journal: <key> TAB <step> TAB <value> ------------------------------
jot() { printf '%s\t%s\t%s\n' "$1" "$2" "${3:-}" >> "$journal" || die "could not write $journal"; }
jot_of() { local k s v got="" f=1; while IFS=$'\t' read -r k s v; do [ "$k" != "$1" ] || [ "$s" != "$2" ] || { got="$v"; f=0; }; done < "$journal"; [ $f = 0 ] && echo "$got"; }
done_() { jot_of "$1" "$2" >/dev/null; }

# --- read and check the whole plan -------------------------------------------
mapfile -t lines < <(tr -d '\r' < "$plan" | grep -v '^[[:space:]]*$')
[ ${#lines[@]} -gt 0 ] || { echo "optivem: $plan has no lines" >&2; exit 2; }
n=${#lines[@]}
# The plan, parsed once: P[<line>,<field>] (lists one item per line, close.comment and close.reason apart).
parsed="$(jq -Rrn '[inputs | select(test("\\S"))] | to_entries[] | .key as $i | (.value | fromjson? // null) as $o
  | if ($o | type) != "object" then "P[\($i),bad]=1" else
    ($o + (if $o.close then {"close.comment": $o.close.comment, "close.reason": $o.close.reason, close: "yes"} else {} end)
      | to_entries[] | select(.value != null and .value != false)
      | select(.key | IN("ref","new","repo","title","body","type","labels","unlabel","milestone","comment","parent","blockedBy","unlink","close","close.comment","close.reason","ready","tick","clone"))
      | "P[\($i),\(.key)]=\(.value | if type == "array" then map(tostring) | join("\n") else tostring end | @sh)"),
    "P[\($i),extra]=\($o | keys - ["ref","new","repo","title","body","type","labels","unlabel","milestone","comment","parent","blockedBy","unlink","close","ready","tick","clone"] | join(", ") | @sh)"
    end,
    "n=\($i + 1)"' < "$plan" | tr -d '\r')" || die "could not read $plan"
declare -A P=()
n=0
eval "$parsed"
[ "$n" -gt 0 ] || { echo "optivem: $plan has no lines" >&2; exit 2; }
field() { printf '%s' "${P[$1,${2#.}]:-}"; }
path() { case "$1" in /*|[A-Za-z]:*) echo "$1" ;; *) echo "$base/$1" ;; esac; }

bad=0
err() { echo "optivem: plan line $((i + 1)): $*" >&2; bad=1; }
keys=" " titles=$'\n' refs=" "
for ((i = 0; i < n; i++)); do
  [ -z "${P[$i,bad]:-}" ] || { err "not a JSON object"; continue; }
  [ -z "${P[$i,extra]:-}" ] || err "unknown field(s): ${P[$i,extra]}"
  ref[i]="${P[$i,ref]:-}" new[i]="${P[$i,new]:-}"
  if [ -n "${ref[i]}" ] && [ -z "${new[i]}" ]; then
    is_ref "${ref[i]}" || err "'${ref[i]}' is not owner/repo#N"
    case "$refs" in *" ${ref[i]} "*) err "${ref[i]} is on two lines" ;; esac
    refs+="${ref[i]} " key[i]="${ref[i]}"
  elif [ -n "${new[i]}" ] && [ -z "${ref[i]}" ]; then
    key[i]="@${new[i]}" repo="$(field $i .repo)" title="$(field $i .title)"
    [ -n "$repo" ] && [ -n "$title" ] && [ -n "$(field $i .body)" ] || err "a new ticket needs repo, title and body"
    case "$keys" in *" ${new[i]} "*) err "two new tickets named ${new[i]}" ;; esac
    keys+="${new[i]} "
    case "$titles" in *$'\n'"$repo $title"$'\n'*) err "two new tickets titled '$title' in $repo: a rerun could not tell them apart" ;; esac
    titles+="$repo $title"$'\n'
  else err "needs either \"ref\" or \"new\""; continue; fi
  for f in "$(field $i .body)" "$(field $i .comment)" "$(field $i .close.comment)"; do
    [ -z "$f" ] || [ -s "$(path "$f")" ] || err "the file '$f' is missing or empty"
  done
  f="$(field $i .body)"
  [ -z "${ref[i]}" ] || [ -z "$f" ] || [ -f "$(path "$f").base" ] || err "'$f' has no .base beside it: get the body with apply-plan.sh fetch"
  if [ -n "$(field $i .close)" ]; then
    [ -n "$(field $i .close.comment)" ] || err "close needs a comment file"
    case "$(field $i .close.reason)" in ""|completed|not_planned|duplicate) ;; *) err "unknown close reason" ;; esac
    [ "$(field $i .ready)" != true ] || err "a ticket is not both closed and moved to ready"
  fi
done
for ((i = 0; i < n; i++)); do
  for t in ${P[$i,parent]:-} ${P[$i,blockedBy]:-} ${P[$i,unlink]:-}; do
    case "$t" in
      @*) case "$keys" in *" ${t#@} "*) ;; *) err "no new ticket is named ${t#@}" ;; esac ;;
      *) is_ref "$t" || err "'$t' is not owner/repo#N or @name" ;;
    esac
  done
done
[ "$bad" = 0 ] || exit 2

# An answer still waiting to be written would be lost under a new body.
pend="$(bash "$sd/answers.sh" pending)" || die "could not read the stored answers"
while IFS=$'\t' read -r _ p _; do
  [ -z "$p" ] || case "$refs" in *" $p "*) die "an answer for $p is not on it yet: run answers.sh send, fetch its body again, then apply" ;; esac
done <<<"$pend"

# Milestone numbers, once per repo, before anything is written.
for ((i = 0; i < n; i++)); do
  m="$(field $i .milestone)"; [ -n "$m" ] || continue
  r="${ref[i]%#*}"; [ -n "$r" ] || r="$(field $i .repo)"
  mf="$tmp/ms.${r/\//__}"
  [ -f "$mf" ] || ghs api --paginate "repos/$r/milestones?state=all&per_page=100" --jq '.[] | "\(.number)\t\(.title)"' > "$mf" \
    || die "could not read the milestones of $r"
  ms[i]="$(tr -d '\r' < "$mf" | M="$m" awk -F'\t' '$2 == ENVIRON["M"] { print $1; exit }')"
  [ -n "${ms[i]}" ] || { echo "optivem: plan line $((i + 1)): $r has no milestone '$m'; nothing written" >&2; exit 2; }
done

[ "$n" -le 1 ] || gh_pace
[ -z "${OPTIVEM_GH_PACE:-}" ] || jobs=1

# --- one ticket's steps -------------------------------------------------------
# The ref of line $1: its own, or the one created for it (empty when that failed).
ref_of() { if [ -n "${ref[$1]}" ]; then echo "${ref[$1]}"; else jot_of "${key[$1]}" create || true; fi; }
target() { case "$1" in @*) jot_of "$1" create || true ;; *) echo "$1" ;; esac; }
clone_of() { local c; c="$(field $1 .clone)"; echo "${c:-$clone}"; }
left() { [ -e "$tmp/left.$1" ]; }
skip() { echo "skipped $(ref_of $1): $2"; : > "$tmp/left.$1"; }
fail() { echo "failed ${3:-$(ref_of $1)} $2: $4"; : > "$tmp/left.$1"; }
# step <line> <name> <command>...: run it once over all calls of this plan. Its output is shown only when it fails.
step() {
  local i="$1" s="$2" out rc=0; shift 2
  done_ "${key[i]}" "$s" && return 0
  out="$("$@" 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then fail "$i" "$s" "" "$(grep -m1 '^optivem:' <<<"$out" || tail -n1 <<<"$out")"; return 1; fi
  jot "${key[i]}" "$s"; echo "$s" >> "$tmp/did.$i"
}
# May this run write the ticket of line $1 now? <closed>: `closing` when the step is the close itself.
gate() {
  local i="$1" r out rc=0
  left "$i" && return 1
  r="${ref[i]}"; [ -n "$r" ] || return 0   # created by this plan: nothing to compare with
  out="$(bash "$sd/ticket-lock.sh" read "$r" 2>&1)" || { skip "$i" "its lock could not be read: $(tail -n1 <<<"$out")"; return 1; }
  [ "${out##* }" = "$run" ] && [[ "$out" == "held "* ]] || { skip "$i" "not locked by run $run (${out}); lock it, then run this again"; return 1; }
  out="$(bash "$sd/fingerprints.sh" check "$r" 2>&1)" || rc=$?
  [ "$rc" -ne 0 ] || return 0
  # Our own close, cut off half way: close.sh finishes it and comments nothing twice.
  if [[ "$out" == "closed "* ]] && [ "${2:-}" = closing ] && done_ "${key[i]}" trying-close; then return 0; fi
  skip "$i" "${out:-fingerprints.sh exit $rc}: read it again, fingerprints.sh note, then run this again"; return 1
}
note() {
  local out
  [ -z "${ref[$1]}" ] || [ ! -e "$tmp/did.$1" ] || out="$(bash "$sd/fingerprints.sh" note "${ref[$1]}" 2>&1)" \
    || echo "note: ${ref[$1]} was not noted again, its next write will say it changed: $(tail -n1 <<<"$out")"
}

create_one() {
  local i="$1" k="${key[$1]}" repo title since found l out num labels=()
  [ -n "${new[i]}" ] && ! done_ "$k" create || return 0
  repo="$(field $i .repo)" title="$(field $i .title)"
  if since="$(jot_of "$k" trying-create)"; then
    # A call was cut off around the create: take the ticket it made, never make a second one.
    found="$(ghs api --paginate "repos/$repo/issues?state=all&since=$since&per_page=100" \
      --jq ".[] | select(.pull_request | not) | select(.created_at >= \"$since\") | \"\\(.number)\\t\\(.title)\"")" \
      || { fail "$i" create "$k" "could not look for the ticket an earlier call may have made"; return 1; }
    found="$(tr -d '\r' <<<"$found" | T="$title" awk -F'\t' '$2 == ENVIRON["T"] { print $1 }')"
    if [ "$(grep -c . <<<"$found")" -gt 1 ]; then fail "$i" create "$k" "several new tickets titled '$title' in $repo: close the extra ones"; return 1; fi
    if [ -n "$found" ]; then jot "$k" create "$repo#$found"; echo "created $k $repo#$found (made by an earlier call)"; return 0; fi
  else
    jot "$k" trying-create "$(date -u -d '5 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
  fi
  [ -z "${P[$i,labels]:-}" ] || mapfile -t labels <<<"${P[$i,labels]}"
  out="$(bash "$sd/issue.sh" create "$repo" "$title" "$(path "$(field $i .body)")" ${labels[@]+"${labels[@]}"} 2>&1)" \
    || { fail "$i" create "$k" "$(grep -m1 '^optivem:' <<<"$out" || tail -n1 <<<"$out")"; return 1; }
  num="$(tr -d '\r' <<<"$out" | awk '$1 ~ /^[0-9]+$/ { print $1; exit }')"
  [ -n "$num" ] || { fail "$i" create "$k" "no issue number in: $out"; return 1; }
  jot "$k" create "$repo#$num"; echo "created $k $repo#$num"
}

set_type() { local rc=0; bash "$sd/issue-type.sh" "$1" "$2" || rc=$?; [ "$rc" = 3 ] || [ "$rc" = 5 ] || return $rc; }
set_body() { # <ref> <file>: only over what was read
  local now
  now="$(body_of "$1")" || { echo "optivem: could not read $1"; return 1; }
  [ "$(norm "$now")" != "$(norm "$(cat "$2")")" ] || return 0
  [ "$(norm "$now")" = "$(norm "$(cat "$2.base")")" ] \
    || { echo "optivem: the body changed since it was fetched: fetch it again, redo the edit, then run this again"; return 1; }
  bash "$sd/issue.sh" set-body "$1" "$2"
}
post_comment() { # <line> <ref> <file>
  local have
  if done_ "${key[$1]}" trying-comment; then
    have="$(ghs api --paginate "repos/${2%#*}/issues/${2##*#}/comments" --jq '.[] | .body | @base64')" \
      || { echo "optivem: could not read the comments of $2"; return 1; }
    local b want; want="$(norm "$(cat "$3")")"
    while read -r b; do [ -z "$b" ] || [ "$(norm "$(base64 -d <<<"$b")")" != "$want" ] || return 0; done < <(tr -d '\r' <<<"$have")
  else jot "${key[$1]}" trying-comment; fi
  bash "$sd/issue.sh" comment "$2" "$3"
}
backlog() { bash "$sd/gh-optivem.sh" tickets -C "$(clone_of $1)" -R "${2%#*}" move "$2" backlog; }

write_one() {
  local i="$1" r f l s todo="" want="" labels=()
  left "$i" && return 0
  r="$(ref_of $i)"; [ -n "$r" ] || { : > "$tmp/left.$i"; return 0; }
  # A new ticket got its title, body and labels at its create.
  [ -z "$(field $i .type)" ] || want+=" type"
  [ -z "$(field $i .milestone)" ] || want+=" milestone"
  if [ -z "${new[i]}" ]; then
    for s in labels unlabel title body; do [ -z "$(field $i ".$s")" ] || want+=" $s"; done
  else want+=" status"; fi
  [ -z "$(field $i .comment)" ] || want+=" comment"
  for s in $want; do done_ "${key[i]}" "$s" || todo+=" $s"; done
  [ -n "$todo" ] && gate "$i" || return 0
  for s in $todo; do
    case "$s" in
      type) step $i type set_type "$r" "$(field $i .type)" ;;
      milestone) step $i milestone ghs api -X PATCH "repos/${r%#*}/issues/${r##*#}" -F "milestone=${ms[i]}" --jq .number ;;
      labels)
        mapfile -t labels <<<"${P[$i,labels]}"
        step $i labels bash "$sd/issue.sh" label "$r" "${labels[@]}" ;;
      unlabel)
        while IFS= read -r l; do
          [ -z "$l" ] || step $i "unlabel:$l" bash "$sd/issue.sh" unlabel "$r" "$l" || break
        done <<<"${P[$i,unlabel]}"
        left $i || jot "${key[i]}" unlabel ;;
      title) step $i title bash "$sd/issue.sh" title "$r" "$(field $i .title)" ;;
      body) step $i body set_body "$r" "$(path "$(field $i .body)")" ;;
      comment) step $i comment post_comment $i "$r" "$(path "$(field $i .comment)")" ;;
      status) step $i status backlog $i "$r" ;;
    esac || break
  done
  note $i
}

# link_one <line> <link|unlink> <--parent|--blocked-by> <target as written>
link_one() {
  local i="$1" verb="$2" flag="$3" r t s="$2:$3:$4"
  left "$i" && return 0
  done_ "${key[i]}" "$s" && return 0
  r="$(ref_of $i)" t="$(target "$4")"
  [ -n "$r" ] || return 0
  [ -n "$t" ] || { fail "$i" "$s" "" "$4 was not created"; return 0; }
  # A link changes no text: the lock is what is checked.
  if [ -n "${ref[i]}" ]; then gate "$i" || return 0; fi
  step $i "$s" bash "$sd/gh-optivem.sh" tickets -C "$(clone_of $i)" -R "${r%#*}" "$verb" "$r" "$flag" "$t" || true
}
links_of() {
  local i="$1" t
  for t in ${P[$i,blockedBy]:-}; do link_one $i link --blocked-by "$t"; done
  for t in ${P[$i,unlink]:-}; do link_one $i unlink --blocked-by "$t"; done
}

in_clone() { ( cd "$1" && shift && "$@" ); }
close_one() {
  local i="$1" r reason
  [ -n "$(field $i .close)" ] && ! done_ "${key[i]}" close || return 0
  r="$(ref_of $i)"; [ -n "$r" ] && gate "$i" closing || return 0
  done_ "${key[i]}" trying-close || jot "${key[i]}" trying-close
  reason="$(field $i .close.reason)"
  step $i close in_clone "$(clone_of $i)" bash "$sd/close.sh" "$r" "$(path "$(field $i .close.comment)")" ${reason:+--reason "$reason"} || true
}
ready_one() {
  local i="$1" r
  [ "$(field $i .ready)" = true ] && ! done_ "${key[i]}" ready || return 0
  r="$(ref_of $i)"; [ -n "$r" ] && gate "$i" || return 0
  step $i ready bash "$sd/issue.sh" ready "$r" -C "$(clone_of $i)" || true
  note $i
}

# Run <function> for every line, $jobs at a time, and print what each said in plan order.
side_by_side() {
  local f="$1" i
  for ((i = 0; i < n; i++)); do
    while [ "$(jobs -rp | wc -l)" -ge "$jobs" ]; do wait -n || true; done
    ( errf="$(mktemp)"; "$f" $i || : > "$tmp/left.$i"; rm -f "$errf" ) > "$tmp/out.$i" 2>&1 &
  done
  wait
  for ((i = 0; i < n; i++)); do cat "$tmp/out.$i"; done
}

side_by_side create_one
side_by_side write_one
# Parents one at a time in plan order: it is the order of the sub-issues.
for ((i = 0; i < n; i++)); do t="$(field $i .parent)"; [ -z "$t" ] || link_one $i link --parent "$t"; done
side_by_side links_of
# One at a time: closing two sub-issues at once could close their parent twice.
for ((i = 0; i < n; i++)); do close_one $i; done
side_by_side ready_one
# One at a time: each tick rewrites the run ticket's body.
for ((i = 0; i < n; i++)); do
  o="$(field $i .tick)"; [ -n "$o" ] && ! done_ "${key[i]}" tick && ! left $i || continue
  r="$(ref_of $i)"; [ -n "$r" ] || continue
  is_ref "$run" || { echo "note: run tickets are off, $r is not ticked"; continue; }
  out="$(bash "$sd/run-ticket.sh" -C "$clone" tick "$run" "$r" "$o" 2>&1)" || [[ "$out" == *"already ticked"* ]] \
    || { fail $i tick "" "$(tail -n1 <<<"$out")"; continue; }
  jot "${key[i]}" tick; echo tick >> "$tmp/did.$i"
done

lefts=0 made="$(awk -F'\t' '$2 == "create"' "$journal" | grep -c .)"
for ((i = 0; i < n; i++)); do
  r="$(ref_of $i)"; [ -n "$r" ] || r="${key[i]}"
  [ ! -e "$tmp/did.$i" ] || echo "done $r: $(paste -sd' ' "$tmp/did.$i")"
  ! left $i || lefts=$((lefts + 1))
done
echo "applied: $((n - lefts)) of $n tickets, $made created, $lefts left"
[ "$lefts" -eq 0 ] || { echo "optivem: $lefts ticket(s) left: fix what is named above and run the same command again" >&2; exit 1; }
