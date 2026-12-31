#!/usr/bin/env bash
# Which computer has which tickets, one column per computer with a live run (optivem/claude-skills#1082). Read-only:
# nothing is claimed, moved, commented or edited.
# Usage: computers.sh [-C <clone>]... [--width N]
#   -C <clone>   a repo whose Ready tickets are listed (repeatable; default: the current directory). The open run tickets
#                are read from the run-record repo of the first one.
#   --width N    the window width (default: $COLUMNS, else `tput cols`, else 80)
# Reads: `run-ticket.sh runs --json` once, `ticket-lock.sh list` once per repo, and per -C repo one Ready list and, when a
# Ready ticket is on no computer, one GraphQL query for the open issues with their bodies and blocked-by links, then
# `not-before.sh` once per distinct release or date they name. Never one call of its own per ticket.
# A column per computer (by its run tickets' `Computer:`), a block per open run of it with unticked tickets:
#   done    ticked on the run ticket, or done, committed or rerun in the run's progress report
#   in work running or reviewing in the progress report. The report carries no time of its own and no ticket start, so
#           the time is `at least` its elapsed time there plus the age of the run ticket
#   to do   the rest. A lock alone is not in work (a lane locks all its tickets at its start): a run with no progress
#           report says below its tickets that it has not written which one it is working on
# A header that is too long is cut in the computer name only (the rest goes on a line of its own when needed).
# A quiet run (no write for longer than runStaleHours) is marked `quiet <age>h` and shows nothing as in work.
# Below: `Not given to a computer:` (Ready tickets on no open run and not locked; epics and parents apart) and `Waiting:`
# (those with a reason: an open blocker, `not before` not yet passed (or `could not check`), a label that holds the
# ticket (`held`, lib.sh), an assignee (not `own_free`), or files that clash
# with a ticket of a live implement run, by the lane rule of run-clash.sh). A reason that can't be read is named on a
# line of its own, and the ticket is still listed.
# No open run with an unticked ticket: one line, `No run is live on any computer.`
# Exit codes: 0 ok, 1 the run tickets can't be read, 2 bad arguments, 3 run tickets are off (homeRepo: none),
# 5 the repo isn't attached to this session, 124 gh timed out.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
run_ticket="${OPTIVEM_RUN_TICKET_SH:-$here/run-ticket.sh}"     # stubs in scripts/tests/computers.test.sh
ticket_lock="${OPTIVEM_TICKET_LOCK_SH:-$here/ticket-lock.sh}"
not_before_sh="$here/not-before.sh"
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"
usage() { sed -n '4,7p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

clones=() width=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; clones+=("$2"); shift 2 ;;
    --width) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || usage; width="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ ${#clones[@]} -gt 0 ] || clones=(.)
[ -n "$width" ] || width="${COLUMNS:-}"
[[ "$width" =~ ^[1-9][0-9]*$ ]] || width="$(tput cols 2>/dev/null)" || width=""  # no terminal: the fallback below
[[ "$width" =~ ^[1-9][0-9]*$ ]] || width=80

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" "$errf"' EXIT
rc=0; bash "$run_ticket" -C "${clones[0]}" runs --json >"$tmp/runs" || rc=$?
[ "$rc" -eq 0 ] || exit "$rc"  # run-ticket.sh has said why
jq -c 'select(.total == 0 or .ticked < .total) | select(.total > 0)' "$tmp/runs" | tr -d '\r' >"$tmp/live" \
  || die "could not read the run tickets (not JSON)"
if [ ! -s "$tmp/live" ]; then echo "No run is live on any computer."; exit 0; fi

: >"$tmp/notes"; : >"$tmp/ready"; : >"$tmp/locks"; : >"$tmp/issues"; : >"$tmp/touches"; : >"$tmp/clash"; : >"$tmp/nb"
note() { printf '%s\n' "$*" >>"$tmp/notes"; }
why() { head -n1 "$tmp/err" 2>/dev/null | tr -d '\r' | cut -c1-200; }

slugs=()
for d in "${clones[@]}"; do
  slug="$(repo_of "$d")" && [ -n "$slug" ] || die "could not resolve the repo of '$d' from its origin remote"
  slugs+=("$slug")
  if out="$(bash "$gho_sh" tickets -C "$d" list ready --json 2>"$tmp/err")" \
    && out="$(jq -c --arg repo "$slug" '. + {repo: $repo}' <<<"$out")"; then
    printf '%s\n' "$out" | tr -d '\r' >>"$tmp/ready"
  else note "The Ready tickets of $slug could not be read: $(why)"; fi
done

jqr '.items[] | .ref | sub("#.*"; "")' "$tmp/live" >"$tmp/repos"
while IFS= read -r repo; do
  [ -n "$repo" ] || continue
  if out="$(bash "$ticket_lock" list "$repo" 2>"$tmp/err")"; then printf '%s\n' "$out" >>"$tmp/locks"
  else note "The locks of $repo could not be read: $(why)"; fi
done < <(printf '%s\n' "${slugs[@]}" | cat - "$tmp/repos" | awk 'NF && !seen[tolower($0)]++')

# The Ready tickets that no open run lists and no lock holds: only they need their blockers and files.
free="$(jq -rn --slurpfile runs "$tmp/live" --slurpfile ready "$tmp/ready" --rawfile locks "$tmp/locks" '
  ([$runs[].items[] | .ref | ascii_downcase] + [$locks | split("\n")[] | split(" ")[0] // empty | ascii_downcase]) as $taken
  | $ready[] | select((.ref | ascii_downcase) as $r | $taken | index($r) | not) | .ref' | tr -d '\r')" \
  || die "could not read the Ready tickets (jq failed)"
if [ -n "$free" ]; then
  query='query($owner: String!, $name: String!, $endCursor: String) { repository(owner: $owner, name: $name) {
    issues(first: 100, states: OPEN, after: $endCursor) { pageInfo { hasNextPage endCursor } nodes { number body
    blockedBy(first: 20) { nodes { number state title repository { nameWithOwner } labels(first: 20) { nodes { name } } } } } } } }'
  for slug in "${slugs[@]}"; do
    [[ "${free,,}" == *"${slug,,}#"* ]] || continue
    if out="$(ghs api graphql --paginate -f "query=$query" -f "owner=${slug%/*}" -f "name=${slug#*/}" \
        --jq '.data.repository.issues.nodes[]' 2>"$tmp/err")" \
      && out="$(jq -c --arg repo "$slug" '. + {ref: "\($repo)#\(.number)"}' <<<"$out")"; then
      printf '%s\n' "$out" | tr -d '\r' >>"$tmp/issues"
    else note "Why tickets of $slug wait could not be read: $(why)"; fi
  done

  # Files that clash: run-clash.sh's own function, so the rule is written once.
  eval "$(tr -d '\r' <"$here/run-clash.sh" | sed -n '/^shared() {$/,/^}$/p')"
  declare -F shared >/dev/null || die "could not read the clash rule: no shared() function in $here/run-clash.sh"
  any=0  # shared() reads it: the lane rule, not an all-day round's --any-file
  declare -A ignored=()  # per repo, the paths that never count (implement.overlapIgnorePaths), as run-clash.sh reads them
  for i in "${!slugs[@]}"; do
    j="$(bash "$here/config.sh" --get implement.overlapIgnorePaths "${clones[$i]}")" \
      && ignored["${slugs[$i],,}"]="$(jq -r 'join(" ")' <<<"${j:-[]}" | tr -d '\r')" \
      || die "could not read the implement.overlapIgnorePaths setting of ${slugs[$i]}"
  done
  held="$(jq -r 'select(.kind == "implement" and (.stale | not)) | .items[] | select(.done | not) | .ref' "$tmp/live" | tr -d '\r')"
  # `<ref><TAB><files of its Touches line>` for the free and the held tickets that have one: one jq picks the lines
  # (touches_line's match), so only a ticket with a line costs a process start.
  while IFS=$'\t' read -r ref line; do
    [ -z "$ref" ] || printf '%s\t%s\n' "$ref" "$(touches_words "$line")" >>"$tmp/touches"
  done < <(jq -r --arg want "$free"$'\n'"$held" '
    ($want | gsub("\r"; "") | ascii_downcase | split("\n")) as $w
    | select(.ref | ascii_downcase | IN($w[]))
    | ([(.body // "") | gsub("\r"; "") | split("\n")[]
        | capture("^\\s*(\\*\\*)?touches(\\*\\*)?\\s*:(\\*\\*)?(?<v>.*)$"; "i") | .v] | .[0]) as $line
    | select($line != null) | "\(.ref)\t\($line | gsub("\t"; " "))"' "$tmp/issues" | tr -d '\r')

  # Whether two file lists can share a file at all, without a process start: shared() is only asked then.
  may_share() {
    local a b
    for a in $1; do
      a="${a%%::*}"; a="${a%%[*?]*}"
      for b in $2; do
        b="${b%%::*}"; b="${b%%[*?]*}"
        [[ "$a" != "$b"* && "$b" != "$a"* ]] || return 0
      done
    done
    return 1
  }
  declare -A files=()
  while IFS=$'\t' read -r ref f; do files["${ref,,}"]="$f"; done <"$tmp/touches"
  set -f
  for c in $free; do
    mine="${files["${c,,}"]:-}"
    [ -n "$mine" ] || continue
    slug="${c%%#*}"; slug="${slug,,}"
    for h in $held; do
      theirs="${files["${h,,}"]:-}"
      [ -n "$theirs" ] && [ "${h%%#*}" = "${c%%#*}" ] && may_share "$mine" "$theirs" || continue
      s="$(shared "$mine" "$theirs" "${ignored["$slug"]:-}")" || die "could not compare the files of $c and $h"
      [ -z "$s" ] || printf '%s\t%s\n' "$c" "$h" >>"$tmp/clash"
    done
  done
  set +f

  # Has the release or date a ticket waits for come? not-before.sh decides; one call per distinct value.
  declare -A nb_said=()
  while IFS=$'\t' read -r ref want other; do
    [ -n "$ref" ] || continue
    key="${ref%%#*} $other $want"
    if [ -z "${nb_said["$key"]+x}" ]; then
      dir="${clones[0]}"
      for i in "${!slugs[@]}"; do [ "${slugs[i],,}" != "${key%% *}" ] || dir="${clones[i]}"; done
      rc=0; bash "$not_before_sh" -C "$dir" ${other:+"$other"} "$want" >/dev/null 2>&1 </dev/null || rc=$?
      said="not before ${other:+$other }$want"
      case "$rc" in 0) said="" ;; 1) ;; *) said+=", could not check" ;; esac
      nb_said["$key"]="$said"
    fi
    printf '%s\t%s\n' "$ref" "${nb_said["$key"]}" >>"$tmp/nb"
  done < <(jq -rn --arg want "$free" --slurpfile ready "$tmp/ready" --slurpfile issues "$tmp/issues" "$nb_jq"'
    ($want | gsub("\r"; "") | ascii_downcase | split("\n")) as $w
    | $ready[] | select((.ref | ascii_downcase | IN($w[])) and .not_before != null)
    | (.ref | ascii_downcase) as $k | .not_before as $v
    | ([$issues[] | select((.ref | ascii_downcase) == $k)] | .[0].body) as $b
    | [(.ref | ascii_downcase), (($b | not_before) // ($v | if type == "object" then .version else . end) // "a release"),
       (($b | not_before_repo) // ($v | if type == "object" then .repo else null end) // .not_before_repo // "")]
    | @tsv' | tr -d '\r')
fi

bk="$(bash "$here/blocker-kind.sh" jq | tr -d '\r')"
jq -rn --rawfile nb "$tmp/nb" --argjson width "$width" --argjson now "${RUN_TICKET_NOW:-0}" --slurpfile runs "$tmp/live" \
  --slurpfile ready "$tmp/ready" --slurpfile issues "$tmp/issues" --rawfile locks "$tmp/locks" \
  --rawfile clash "$tmp/clash" --rawfile notes "$tmp/notes" "$bk$nld_jq"'
  def clean: (. // "") | gsub("[\\p{Cc}\\p{Cf}]+"; " ");
  def cut($n): if length <= $n then . elif $n < 1 then "" else .[0:$n - 1] + "\u2026" end;
  def pad($n): . + (" " * ([$n - length, 0] | max));
  def lc: ascii_downcase;
  def wrap($n): reduce split(" ")[] as $w ([];
    if length > 0 and ((.[-1] + " " + $w) | length) <= $n then .[:-1] + [.[-1] + " " + $w] else . + [$w | cut($n)] end);
  def mins: ([capture("(?<v>[0-9]+)h")] | .[0].v // "0" | tonumber) * 60 + ([capture("(?<v>[0-9]+)m")] | .[0].v // "0" | tonumber);
  def dur: if . < 60 then "\(.) min" else "\(. / 60 | floor)h \(. % 60)m" end;
  ($now | if . == 0 then (now | floor) else . end) as $t
  | ([$nb | split("\n")[] | gsub("\r"; "") | split("\t") | select(length == 2) | {key: .[0], value: .[1]}] | from_entries) as $late
  | ([$locks | split("\n")[] | gsub("\r"; "") | split(" ") | select(length >= 6)
      | {key: (.[0] | lc), value: {computer: .[4]}}] | from_entries) as $lock
  | ([$runs[] | .items[].ref, (.ref)] + [$ready[].ref] | [.[] | sub("#.*"; "") | lc] as $all
      | [$runs[].items[].ref, $ready[].ref | sub("#.*"; "") | lc] | unique | length) as $nrepos
  | def short: if $nrepos > 1 then sub("^[^/]*/"; "") else sub("^[^#]*"; "") end;
    def ticket($run):
      . as $i | (.ref | lc) as $k
      | ([$run.report[]? | select((.ref | lc) == $k)] | .[0]) as $row
      | ($row.status // "") as $s
      | (if $i.done or ($s | test("^(done|committed|rerun)$")) then "done"
         elif $s | test("^(blocked|stuck)$") then "stopped"
         elif ($run.stale | not) and ($s | test("^(running|reviewing)$")) then "work"
         else "todo" end) as $state
      | (if $state == "stopped" then $s
         elif $state == "work" and ($row.elapsed // "") != "" then
           "at least " + ((($row.elapsed | mins) + ([($t - ($run.updated_at | fromdateiso8601)) / 60 | floor, 0] | max)) | dur)
         else "" end) as $time
      | {state: $state, time: $time,
         left: "\({done: "\u2714", work: "\u25b6"}[$state] // "\u00b7") \($i.ref | short) \($i.title | clean)"};
    ([$runs[] | . as $r | {computer: ($r.computer // "unknown computer" | clean), started: ($r.started // ""),
        kind: ($r.kind // "run" | clean), quiet: (if $r.stale then " \u00b7 quiet \($r.age_hours)h" else "" end),
        unwritten: (($r.stale | not) and ($r.report // []) == [] and any($r.items[]; .done | not)),
        tickets: [$r.items[] | ticket($r)]}]
      | group_by(.computer | lc) | map(sort_by(.started))) as $cols
    | 5 as $gap | 32 as $min
    | ([[(($width + $gap) / ($min + $gap) | floor), ($cols | length)] | min, 1] | max) as $per
    | ((($width - $gap * ($per - 1)) / $per) | floor) as $max
    | ([$cols[][].tickets[].time | length] | max // 0) as $tw
    | ([$cols[][].tickets[].left | length] | max // 0) as $longest
    | ([$longest, (if $tw == 0 then $max else $max - 2 - $tw end)] | min) as $lmax
    | ([$cols[] | . as $c
        | [range(0; length) as $n | $c[$n] as $r
            | " \u00b7 \($r.kind) \u00b7 \([$r.tickets[] | select(.state == "done")] | length) of \($r.tickets | length) done\($r.quiet)" as $rest
            | ($max - ($rest | length)) as $room
            | (if ($r.computer | length) <= $room then [$r.computer + $rest]
               elif $room >= 6 then [($r.computer | cut($room)) + $rest]
               else [$r.computer | cut($max)] + ($rest[3:] | wrap($max)) end) as $head
            | [$r.tickets[] | (.left | cut($lmax)) as $left
                | if .time == "" then $left else (($left | pad($lmax + 2)) + .time) | cut($max) end] as $rows
            | ([([($head + $rows)[] | length] | max), 32] | max) as $wide
            | (if $n > 0 then "" else empty end), $head[], ("\u2500" * ([$head[] | length] | max)), $rows[],
              (if $r.unwritten
               then "The run has not written which ticket it is working on yet." | wrap([$wide, $max] | min)[] else empty end)]]) as $blocks
    | ($blocks | [range(0; length; $per) as $i | .[$i:$i + $per]]
        | map(. as $band
            | [$band[] | [.[] | length] | max] as $w
            | ([$band[] | length] | max) as $h
            | [range(0; $h) as $y
                | [range(0; $band | length) as $x | ($band[$x][$y] // "") | pad($w[$x])] | join(" " * $gap) | sub(" +$"; "")]
            | join("\n"))
        | join("\n\n")) as $table
    | ([$runs[].items[].ref | lc] + ($lock | keys)) as $taken
    | ([$clash | split("\n")[] | gsub("\r"; "") | split("\t") | select(length == 2)]) as $cl
    | ([$ready[] | select((.parent == true or any(.labels[]?; (.name? // .) | lc | IN("epic", "run"))) | not)
        | (.ref | lc) as $k | select($taken | index($k) | not)
        | . as $tk | ([$issues[] | select((.ref | lc) == $k)] | .[0]) as $is
        | ([($is.blockedBy.nodes // [])[]
              | {state, title, labels: [.labels.nodes[]?.name], ref: "\(.repository.nameWithOwner)#\(.number)"}
              | select(blocker_kind | IN("closed", "live-check") | not) | .ref | short]) as $by
        | ([$cl[] | select((.[0] | lc) == $k) | .[1] | short] | unique) as $same
        | ([.labels[]? | (.name? // .) | . as $l | select(held([$l]; $is.body))]) as $lab
        | {ref: (.ref | short), why: ([
            (if $by != [] then "blocked by \($by | join(", "))" else empty end),
            (if $same != [] then "same files as \($same | join(", "))" else empty end),
            ($late[$k] // "" | select(. != "") | clean),
            (if $lab != [] then "labelled \($lab | join(", ") | clean)" else empty end),
            (if ($tk.assignees // []) != [] and $tk.own_free != true then "assigned to \([$tk.assignees[] | .login? // .] | join(", ") | clean)" else empty end)]
          | join("; "))}]) as $free
    | ([$ready[].ref | lc] ) as $readyrefs
    | ([$readyrefs[] | . as $k | select($lock[$k] != null and ([$runs[].items[].ref | lc] | index($k) | not))
          | "\($k | short) (\($lock[$k].computer | clean))"]) as $locked
    | ([$free[] | select(.why == "") | .ref]) as $open
    | ([$free[] | select(.why != "") | "\(.ref) (\(.why))"]) as $wait
    | ([(if $open != [] then "Not given to a computer: \($open | join(", "))" else empty end),
        (if $wait != [] then "Waiting: \($wait | join(", "))" else empty end)]) as $foot
    | ([(if ($foot | join("   ") | length) <= $width then $foot | join("   ") else $foot[] end),
        (if $locked != [] then "Locked, in no open run: \($locked | join(", "))" else empty end),
        ($notes | split("\n")[] | gsub("\r"; "") | select(. != "") | clean)]
       | map(select(. != ""))) as $below
    | $table, (if $below != [] then "", $below[] else empty end)
' | tr -d '\r'
