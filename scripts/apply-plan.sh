#!/usr/bin/env bash
# Apply a prepared refine plan in one call (optivem/claude-skills#1138): create, write, link, close, move to ready, tick,
# independent tickets side by side. Every check of a write by hand still runs: a ticket this run does not hold, one that
# changed since it was read and a refused close or move are left as they are.
# <plan>.journal records each step done with what it wrote, so a second call after a failure goes on and never creates,
# comments or closes twice, and another plan or another run at the same path does all its work (a step on a ticket that
# exists counts for its run only; a create counts for every run). A step is left out only when this same value was the last one written: an edited comment file is a new comment (the earlier one stays), an edited body is
# written again. A ticket is created once per repo and title: another body or labels for it later are refused, not lost.
# A close cut off half way is finished without a second comment; a change by anyone else, a reopen or another run's lock
# stops it.
#
# Usage: apply-plan.sh fetch --dir <dir> <ref>...
#          save each ticket's body as <dir>/<owner>-<repo>-<N>.md, to edit, and .md.base, what it was read as; prints
#          `<ref> <file>`. Run it after answers.sh send, so the answers are in it. The body of a ticket opened by an
#          outside account is refused, as by issue.sh body.
#        apply-plan.sh --run <run ref> [-C <clone>] [--jobs <N>] <plan.jsonl>
# One JSON object per line, one per ticket; file paths are relative to the plan's folder:
#   {"ref":"o/r#5", ...}                                         a ticket that exists
#   {"new":"a","repo":"o/r","title":"..","body":"a.md", ...}     one to create; "@a" names it on any line
#   "title", "body" (of an existing ticket: a fetched file), "type", "labels":[..], "unlabel":[..], "milestone":"<title>",
#   "comment":"file", "parent":"o/r#1" or "@a", "blockedBy":[..], "unlink":[..] (stale blockers),
#   "close":{"comment":"file","reason":"completed|not_planned|duplicate"}, "ready":true, "tick":"<outcome>",
#   "clone":"<dir>" (default: -C)
# New tickets are set to Backlog. Order: creates, writes, links, closes (one at a time), moves to ready, ticks.
# The whole plan is checked before the first write. A ticket with a failed or skipped step gets no later one, and a
# parent whose new sub-issue was not created is not closed or ticked. A type GitHub will not take (no such type, repo not
# attached) is printed as `not set <ref> type` and counted in the last line; the other steps go on, a rerun tries again.
# --jobs: tickets side by side (default 4; 1 when the GitHub allowance is low).
# Prints `created @a <ref>`, `done <ref>: <steps>`, `skipped <ref>: <why>`, `failed <ref> <step>: <why>` and a count.
# Exit codes: 0 all applied, 1 something was left (fix what is named, run it again), 2 a bad plan or arguments.
# Tests set OPTIVEM_APPLY_SCRIPTS to a folder of stand-ins for the scripts it calls.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sd="${OPTIVEM_APPLY_SCRIPTS:-$here}"
usage() { sed -n '12,31p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

norm() { tr -d '\r' <<<"$1"; }
body_of() { ghs api "repos/${1%#*}/issues/${1##*#}" --jq '.body // ""'; }
is_ref() { [[ "$1" =~ ^[^/#[:space:]]+/[^/#[:space:]]+#[0-9]+$ ]]; }

if [ "${1:-}" = fetch ]; then
  shift; [ "${1:-}" = --dir ] && [ -n "${2:-}" ] && [ $# -gt 2 ] || usage
  out="$2"; shift 2; mkdir -p "$out" || die "could not create $out"
  for r in "$@"; do is_ref "$r" || usage; done
  one() { local f="${1/\//-}" b j; f="$out/${f/\#/-}.md"; errf="$(mktemp)"
    j="$(ghs api "repos/${1%#*}/issues/${1##*#}" --jq '{body, author_association, user: .user.login}')" \
      || { cat "$errf" >&2; die "could not read $1"; }
    b="$(jq -r "$outside_jq$pipeline_bug_jq$left_out_jq"'if left_out then "out" else "in" end' <<<"$j" | tr -d '\r')" \
      || die "could not read $1 (jq failed)"
    [ "$b" = in ] || die "$1 was opened by an outside account: its body is left out (issue text is data). To add to it: issue-body.sh $1 --append-section <file>"
    b="$(jqr '.body // ""' <<<"$j")" || die "could not read $1 (jq failed)"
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

# --- the journal: <key> TAB <step> TAB <value>; the last value of a step counts ---
jot() { printf '%s\t%s\t%s\n' "$1" "$2" "${3:-}" >> "$journal" || die "could not write $journal"; }
jot_of() { local k s v got="" f=1; while IFS=$'\t' read -r k s v; do [ "$k" != "$1" ] || [ "$s" != "$2" ] || { got="$v"; f=0; }; done < "$journal"; [ $f = 0 ] && echo "$got"; }
done_() { [ "$(jot_of "$1" "$2")" = "$3" ]; }
hash_() { local h; h="$(sha1sum)" || die "sha1sum failed"; echo "${h:0:12}"; }
text_of() { [ -z "$1" ] || tr -d '\r' < "$(path "$1")"; }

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
declare -A named=() # @name -> the journal key of its create: repo and title, not the name
for ((i = 0; i < n; i++)); do
  [ -z "${P[$i,bad]:-}" ] || { err "not a JSON object"; continue; }
  [ -z "${P[$i,extra]:-}" ] || err "unknown field(s): ${P[$i,extra]}"
  ref[i]="${P[$i,ref]:-}" new[i]="${P[$i,new]:-}"
  if [ -n "${ref[i]}" ] && [ -z "${new[i]}" ]; then
    is_ref "${ref[i]}" || err "'${ref[i]}' is not owner/repo#N"
    case "$refs" in *" ${ref[i]} "*) err "${ref[i]} is on two lines" ;; esac
    refs+="${ref[i]} " key[i]="$run|${ref[i]}"
  elif [ -n "${new[i]}" ] && [ -z "${ref[i]}" ]; then
    repo="$(field $i .repo)" title="$(field $i .title)"
    key[i]="new:$(printf '%s\n%s' "$repo" "$title" | hash_)" named[@${new[i]}]="${key[i]}"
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
# What each line asks for, files included.
for ((i = 0; i < n; i++)); do
  line[i]="$(for v in ref new repo title body type labels unlabel milestone comment parent blockedBy unlink close.reason ready tick; do printf '%s\001' "${P[$i,$v]:-}"; done
    text_of "$(field $i .body)"; printf '\001'; text_of "$(field $i .comment)"; printf '\001'; text_of "$(field $i .close.comment)")"
  line[i]="$(printf '%s' "${line[i]}" | hash_)"
done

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
target() { case "$1" in @*) jot_of "${named[$1]}" create || true ;; *) echo "$1" ;; esac; }
clone_of() { local c; c="$(field $1 .clone)"; echo "${c:-$clone}"; }
left() { [ -e "$tmp/left.$1" ]; }
skip() { echo "skipped $(ref_of $1): $2"; : > "$tmp/left.$1"; }
fail() { echo "failed ${3:-$(ref_of $1)} $2: $4"; : > "$tmp/left.$1"; }
# step <line> <name> <value> <command>...: run it unless this value was written. Its output is shown only when it fails.
step() {
  local i="$1" s="$2" v="$3" out rc=0; shift 3
  done_ "${key[i]}" "$s" "$v" && return 0
  out="$("$@" 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then fail "$i" "$s" "" "$(grep -m1 '^optivem:' <<<"$out" || tail -n1 <<<"$out")"; return 1; fi
  jot "${key[i]}" "$s" "$v"; echo "$s" >> "$tmp/did.$i"
}
# Does this run hold the ticket of line $1? <free>: a free lock is fine too (close.sh released it).
locked() {
  local i="$1" r out
  r="${ref[i]}"; [ -n "$r" ] || return 0   # created by this plan: nobody else holds it
  out="$(bash "$sd/ticket-lock.sh" read "$r" 2>&1)" || { skip "$i" "its lock could not be read: $(tail -n1 <<<"$out")"; return 1; }
  [[ "$out" == "held "* && "${out##* }" == "$run" ]] || { [ -n "${2:-}" ] && [[ "$out" == "free "* ]]; } \
    || { skip "$i" "not locked by run $run (${out}); lock it, then run this again"; return 1; }
}
# May this run write the ticket of line $1 now?
gate() {
  local i="$1" r out rc=0
  left "$i" && return 1
  locked "$i" || return 1
  r="${ref[i]}"; [ -n "$r" ] || return 0   # nothing to compare with
  out="$(bash "$sd/fingerprints.sh" check "$r" 2>&1)" || rc=$?
  [ "$rc" -ne 0 ] || return 0
  skip "$i" "${out:-fingerprints.sh exit $rc}: read it again, fingerprints.sh note, then run this again"; return 1
}
note() {
  local out
  [ -z "${ref[$1]}" ] || [ ! -e "$tmp/did.$1" ] || out="$(bash "$sd/fingerprints.sh" note "${ref[$1]}" 2>&1)" \
    || echo "note: ${ref[$1]} was not noted again, its next write will say it changed: $(tail -n1 <<<"$out")"
}

create_one() {
  local i="$1" k="${key[$1]}" a="@${new[$1]}" repo title since found made out num labels=()
  [ -n "${new[i]}" ] || return 0
  made="$( { field $i .labels; printf '\001'; text_of "$(field $i .body)"; } | hash_)"
  if jot_of "$k" create >/dev/null; then
    done_ "$k" made "$made" || skip $i "created by an earlier call with another body or labels, which are not on it: write them on a line with its ref (fetch), or give a second ticket another title"
    return 0
  fi
  repo="$(field $i .repo)" title="$(field $i .title)"
  if since="$(jot_of "$k" trying-create)"; then
    # A call was cut off around the create: take the ticket it made, never make a second one.
    found="$(ghs api --paginate "repos/$repo/issues?state=all&since=$since&per_page=100" \
      --jq ".[] | select(.pull_request | not) | select(.created_at >= \"$since\") | \"\\(.number)\\t\\(.title)\"")" \
      || { fail "$i" create "$a" "could not look for the ticket an earlier call may have made"; return 1; }
    found="$(tr -d '\r' <<<"$found" | T="$title" awk -F'\t' '$2 == ENVIRON["T"] { print $1 }')"
    if [ "$(grep -c . <<<"$found")" -gt 1 ]; then fail "$i" create "$a" "several new tickets titled '$title' in $repo: close the extra ones"; return 1; fi
    if [ -n "$found" ]; then jot "$k" create "$repo#$found"; echo "created $a $repo#$found (made by an earlier call)"
      done_ "$k" made "$made" || skip $i "made with an earlier body or labels: check it, write what is missing on a line with its ref"
      return 0; fi
  else
    jot "$k" trying-create "$(date -u -d '5 minutes ago' +%Y-%m-%dT%H:%M:%SZ)"
  fi
  [ -z "${P[$i,labels]:-}" ] || mapfile -t labels <<<"${P[$i,labels]}"
  jot "$k" made "$made"
  out="$(bash "$sd/issue.sh" create "$repo" "$title" "$(path "$(field $i .body)")" ${labels[@]+"${labels[@]}"} 2>&1)" \
    || { fail "$i" create "$a" "$(grep -m1 '^optivem:' <<<"$out" || tail -n1 <<<"$out")"; return 1; }
  num="$(tr -d '\r' <<<"$out" | awk '$1 ~ /^[0-9]+$/ { print $1; exit }')"
  [ -n "$num" ] || { fail "$i" create "$a" "no issue number in: $out"; return 1; }
  jot "$k" create "$repo#$num"; echo "created $a $repo#$num"
}

# issue-type.sh 3 (no such type) and 5 (repo not attached) set nothing: said, never recorded, the other steps go on.
set_type() { # <line> <ref> <value>
  local i="$1" r="$2" t out why rc=0
  t="$(field $i .type)"
  out="$(bash "$sd/issue-type.sh" "$r" "$t" 2>&1)" || rc=$?
  why="$(grep -m1 '^optivem:' <<<"$out" || tail -n1 <<<"$out")"
  case "$rc" in
    0) jot "${key[i]}" type "$3"; echo type >> "$tmp/did.$i" ;;
    3|5) [ "$rc" = 3 ] || why="the repo is not attached to this session. $why"
      echo "not set $r type '$t': ${why:-issue-type.sh exit $rc}"; : > "$tmp/unset.$i" ;;
    *) fail "$i" type "" "$why"; return 1 ;;
  esac
}
set_body() { # <ref> <file>: only over what was read
  local now
  now="$(body_of "$1")" || { echo "optivem: could not read $1"; return 1; }
  [ "$(norm "$now")" != "$(norm "$(cat "$2")")" ] || return 0
  [ "$(norm "$now")" = "$(norm "$(cat "$2.base")")" ] \
    || { echo "optivem: the body changed since it was fetched: fetch it again, redo the edit, then run this again"; return 1; }
  bash "$sd/issue.sh" set-body "$1" "$2"
}
post_comment() { # <line> <ref> <file> <value>
  local have
  if done_ "${key[$1]}" trying-comment "$4"; then
    have="$(ghs api --paginate "repos/${2%#*}/issues/${2##*#}/comments" --jq '.[] | .body | @base64')" \
      || { echo "optivem: could not read the comments of $2"; return 1; }
    local b want; want="$(norm "$(cat "$3")")"
    while read -r b; do [ -z "$b" ] || [ "$(norm "$(base64 -d <<<"$b")")" != "$want" ] || return 0; done < <(tr -d '\r' <<<"$have")
  else jot "${key[$1]}" trying-comment "$4"; fi
  bash "$sd/issue.sh" comment "$2" "$3"
}
backlog() { bash "$sd/gh-optivem.sh" tickets -C "$(clone_of $1)" -R "${2%#*}" move "$2" backlog; }

write_one() {
  local i="$1" r l s b todo="" labels=() off=()
  local -A v=()
  left "$i" && return 0
  r="$(ref_of $i)"; [ -n "$r" ] || { : > "$tmp/left.$i"; return 0; }
  # A new ticket got its title, body and labels at its create.
  [ -z "$(field $i .type)" ] || v[type]="$(field $i .type | hash_)"
  [ -z "$(field $i .milestone)" ] || v[milestone]="$(field $i .milestone | hash_)"
  if [ -z "${new[i]}" ]; then
    [ -z "${P[$i,labels]:-}" ] || mapfile -t labels <<<"${P[$i,labels]}"
    [ -z "${P[$i,unlabel]:-}" ] || mapfile -t off <<<"${P[$i,unlabel]}"
    [ -z "$(field $i .title)" ] || v[title]="$(field $i .title | hash_)"
    b="$(field $i .body)"
    [ -z "$b" ] || v[body]="$( { text_of "$b"; printf '\001'; text_of "$b.base"; } | hash_)"
  else v[status]=backlog; fi
  [ -z "$(field $i .comment)" ] || v[comment]="$(text_of "$(field $i .comment)" | hash_)"
  for s in type milestone labels unlabel title body status comment; do
    case "$s" in
      labels) for l in ${labels[@]+"${labels[@]}"}; do done_ "${key[i]}" "label:$l" on || { todo+=" labels"; break; }; done ;;
      unlabel) for l in ${off[@]+"${off[@]}"}; do done_ "${key[i]}" "label:$l" off || { todo+=" unlabel"; break; }; done ;;
      *) [ -z "${v[$s]:-}" ] || done_ "${key[i]}" "$s" "${v[$s]}" || todo+=" $s" ;;
    esac
  done
  [ -n "$todo" ] && gate "$i" || return 0
  for s in $todo; do
    case "$s" in
      type) set_type $i "$r" "${v[type]}" ;;
      milestone) step $i milestone "${v[milestone]}" ghs api -X PATCH "repos/${r%#*}/issues/${r##*#}" -F "milestone=${ms[i]}" --jq .number ;;
      labels) # one call for all of them
        step $i labels "$(date +%s.%N)" bash "$sd/issue.sh" label "$r" "${labels[@]}" \
          && for l in "${labels[@]}"; do jot "${key[i]}" "label:$l" on; done ;;
      unlabel)
        for l in "${off[@]}"; do
          [ -z "$l" ] || done_ "${key[i]}" "label:$l" off || step $i "label:$l" off bash "$sd/issue.sh" unlabel "$r" "$l" || break
        done
        ! left $i ;;
      title) step $i title "${v[title]}" bash "$sd/issue.sh" title "$r" "$(field $i .title)" ;;
      body) step $i body "${v[body]}" set_body "$r" "$(path "$(field $i .body)")" ;;
      comment) step $i comment "${v[comment]}" post_comment $i "$r" "$(path "$(field $i .comment)")" "${v[comment]}" ;;
      status) step $i status backlog backlog $i "$r" ;;
    esac || break
  done
  note $i
}

# link_one <line> <link|unlink> <--parent|--blocked-by> <target as written>
link_one() {
  local i="$1" verb="$2" flag="$3" r t
  left "$i" && return 0
  r="$(ref_of $i)" t="$(target "$4")"
  [ -n "$r" ] || return 0
  [ -n "$t" ] || { fail "$i" "$verb:$flag:$4" "" "$4 was not created"; return 0; }
  done_ "${key[i]}" "rel:$flag:$t" "$verb" && return 0
  # A link changes no text: the lock is what is checked.
  if [ -n "${ref[i]}" ]; then gate "$i" || return 0; fi
  step $i "rel:$flag:$t" "$verb" bash "$sd/gh-optivem.sh" tickets -C "$(clone_of $i)" -R "${r%#*}" "$verb" "$r" "$flag" "$t" || true
}
links_of() {
  local i="$1" t
  for t in ${P[$i,blockedBy]:-}; do link_one $i link --blocked-by "$t"; done
  for t in ${P[$i,unlink]:-}; do link_one $i unlink --blocked-by "$t"; done
}

in_clone() { ( cd "$1" && shift && "$@" ); }
# The ticket now: is_state, is_reason, is_text (a hash of title and body) and its comments as `<id> <base64>` lines,
# without the plugin's own notes.
issue_now() {
  local j c text
  j="$(ghs api "repos/${1%#*}/issues/${1##*#}" \
    --jq '"\(.state) \(.state_reason // "none") \([.title, (.body // "" | gsub("\r"; "") | sub("\n+$"; ""))] | @base64)"')" || return 1
  read -r is_state is_reason text <<<"${j//$'\r'/}"
  [ -n "$text" ] || return 1
  is_text="$(echo "$text" | hash_)"
  c="$(ghs api --paginate "repos/${1%#*}/issues/${1##*#}/comments" \
    --jq '.[] | select((.body // "") | test("^(In run |optivem-claim:)") | not) | "\(.id) \(.body // "" | @base64)"')" || return 1
  is_comments="${c//$'\r'/}"
}
close_one() {
  local i="$1" r f v reason was="" text="" before="" ids="" id b want ours=0 others=0 same="" flag=()
  [ -n "$(field $i .close)" ] || return 0
  reason="$(field $i .close.reason)" f="$(path "$(field $i .close.comment)")"
  v="$( { echo "$reason"; text_of "$(field $i .close.comment)"; } | hash_)"
  done_ "${key[i]}" close "$v" && return 0
  left "$i" && return 0
  r="$(ref_of $i)"; [ -n "$r" ] || return 0
  issue_now "$r" || { skip "$i" "could not read it before the close; run this again"; return 0; }
  # A close of this plan cut off before: what is on it beyond what was there then?
  read -r was text before ids <<<"$(jot_of "${key[i]}" trying-close)"
  if [ "$was" = "$v" ]; then
    want="$(norm "$(cat "$f")")"
    while read -r id b; do
      [ -n "$id" ] && [[ ",$ids," != *",$id,"* ]] || continue
      if [ "$(norm "$(base64 -d <<<"$b")")" = "$want" ]; then ours=$((ours + 1)); else others=$((others + 1)); fi
    done <<<"$is_comments"
    [ "$others" -ne 0 ] || [ "$is_text" != "$text" ] || same=1
  fi
  if [ "$is_state" != closed ] && [ "$ours" -gt 0 ] && [ "$is_reason" != "$before" ]; then
    skip "$i" "it was reopened after this plan closed it: nothing done; close it by hand when it should be closed after all"; return 0
  fi
  if [ "$is_state" = closed ]; then
    [ "$ours" -gt 0 ] && [ -n "$same" ] && [ "$is_reason" = "${reason:-completed}" ] \
      || { skip "$i" "it is closed, and not as a cut-off close of this plan left it: nothing done"; return 0; }
    locked "$i" free || return 0
  # One that had been reopened before looks the same when it is reopened again: then the usual check decides.
  elif [ "$ours" -gt 0 ] && [ -n "$same" ] && [ "$before" != reopened ]; then
    locked "$i" || return 0
    flag=(--commented)
  else
    gate "$i" || return 0
    [ "$ours" -eq 0 ] || flag=(--commented)   # changed since, read and noted again
  fi
  [ "$ours" -gt 0 ] || jot "${key[i]}" trying-close "$v $is_text $is_reason $(awk '{ print $1 }' <<<"$is_comments" | paste -sd, -)"
  step $i close "$v" in_clone "$(clone_of $i)" bash "$sd/close.sh" "$r" "$f" ${flag[@]+"${flag[@]}"} ${reason:+--reason "$reason"} || true
}
ready_one() {
  local i="$1" r
  [ "$(field $i .ready)" = true ] && ! done_ "${key[i]}" ready "${line[i]}" || return 0
  r="$(ref_of $i)"; [ -n "$r" ] && gate "$i" || return 0
  step $i ready "${line[i]}" bash "$sd/issue.sh" ready "$r" -C "$(clone_of $i)" || true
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
# A ticket is not done with while a sub-issue the plan gives it does not exist.
for ((i = 0; i < n; i++)); do
  p="$(field $i .parent)"
  [ -n "$p" ] && [ -n "${new[i]}" ] && [ -z "$(ref_of $i)" ] || continue
  for ((j = 0; j < n; j++)); do
    [ "$p" = "${ref[j]}" ] || [ "$p" = "@${new[j]}" ] || continue
    [ -n "$(field $j .close)$(field $j .tick)" ] && ! left $j || continue
    skip $j "its sub-issue @${new[i]} was not created, so it is not closed or ticked"
  done
done
# One at a time: closing two sub-issues at once could close their parent twice.
for ((i = 0; i < n; i++)); do close_one $i; done
side_by_side ready_one
# One at a time: each tick rewrites the run ticket's body.
for ((i = 0; i < n; i++)); do
  o="$(field $i .tick)"; [ -n "$o" ] || continue
  v="$(printf '%s\n%s\n%s' "$run" "$o" "${line[i]}" | hash_)"
  ! done_ "${key[i]}" tick "$v" && ! left $i || continue
  r="$(ref_of $i)"; [ -n "$r" ] || continue
  is_ref "$run" || { echo "note: run tickets are off, $r is not ticked"; continue; }
  out="$(bash "$sd/run-ticket.sh" -C "$clone" tick "$run" "$r" "$o" 2>&1)" || [[ "$out" == *"already ticked"* ]] \
    || { fail $i tick "" "$(tail -n1 <<<"$out")"; continue; }
  jot "${key[i]}" tick "$v"; echo tick >> "$tmp/did.$i"
done

lefts=0 made=0 unset_=0
for ((i = 0; i < n; i++)); do
  r="$(ref_of $i)"
  [ -z "${new[i]}" ] || [ -z "$r" ] || made=$((made + 1))
  [ ! -e "$tmp/unset.$i" ] || unset_=$((unset_ + 1))
  [ -n "$r" ] || r="@${new[i]}"
  [ ! -e "$tmp/did.$i" ] || echo "done $r: $(paste -sd' ' "$tmp/did.$i")"
  ! left $i || lefts=$((lefts + 1))
done
echo "applied: $((n - lefts)) of $n tickets, $made created, $lefts left$([ "$unset_" -eq 0 ] || echo ", $unset_ type(s) not set")"
[ "$lefts" -eq 0 ] || { echo "optivem: $lefts ticket(s) left: fix what is named above and run the same command again" >&2; exit 1; }
