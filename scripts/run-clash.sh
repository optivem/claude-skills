#!/usr/bin/env bash
# Which candidate tickets would clash with what other runs, on any computer, have in progress
# (optivem/claude-skills#1049; optivem/claude-skills#1004 can reuse it). Nothing is claimed, moved or edited; the clones
# are fetched, their working trees untouched. The one write: with --run, a `clash` releases that run's lock on the ticket
# (ticket-lock.sh, optivem/claude-skills#1084), which it now skips.
#
# Usage: run-clash.sh -C <clone>... [--run <id>] [--named <refs>] [--files <ref>=<files>]... [--any-file] <ref>...
#        run-clash.sh --any-file --among -C <clone>    stdin: the lines of `brief.sh groups`
#   -C <clone>            a clone of a candidate's repo (one per repo)
#   --run <id>            this run's id: a ticket whose latest `In run <ref>` or `optivem-claim: run <id>` comment names it
#                         is this run's own, never a clash
#   --named <refs>        candidates the user named by ref (comma or space separated): a clash is `warn`, they are worked
#   --files <ref>=<files> the files of a ticket (candidate or held), for its `Touches:` line (comma or space separated,
#                         `<file>::<part>` allowed): what the caller found in the code for an `unknown` one
#   --any-file            one shared code file is a clash, not half of them: the all-day round's rule (pick.sh;
#                         optivem/claude-skills#1085). Docs, ignored paths and two named parts of a file still are none
#   --among               no GitHub read, no held ticket: compares the tickets of stdin (`<ref><TAB><size><TAB><files>`)
#                         with each other and prints the lines again, a common `::overlap-<i>-<j>` entry on each pair
#                         that overlaps, so `brief.sh groups` keeps the two in one worker; one `shared:` line per pair
#                         on stderr
# Held tickets: the open issues In progress or In review of each candidate's repo (gh-optivem.sh tickets list), epics and
# parents apart, that another live run holds: the latest run marker names a run other than --run that `run-ticket.sh
# alive` calls live (or paused); no marker, a dead or a closed run holds nothing. A run that is no issue ref (homeRepo
# none) holds while the marker comment is younger than the runStaleHours setting. Held too: a ticket another run has
# locked (ticket-lock.sh, claim-rule.sh lock_holds), still in Ready included (optivem/claude-skills#1085). Files that
# match the implement.overlapIgnorePaths setting never count as overlap. A held ticket's files: its `Touches:`
# line, plus the files of the commits on the upstream default branch (fetched here) that name it, its full ref.
# Prints first one tab-separated line per held ticket (none when nothing is held), its files `-` when none are known:
#   held     <ref>  <run>  <files, comma-separated>
#   stale    <ref>  <run>  <marker date>   not held: a run that is no issue ref, its marker older than runStaleHours. Its age
#                                          can't show that the run is dead, so report it
# then one per candidate, in the order given:
#   clear    <ref>
#   clash    <ref>  <held refs, comma-separated>  <shared files, comma-separated>   leave it out
#   warn     <ref>  <held refs>  <shared files>                                    a clash, but named: work it
#   unknown  <ref>  <refs whose files are not known, comma-separated>               never safe
# A ticket's files are not known without a `Touches:` line or --files: its pushed commits show only the work so far, so
# they can make a `clash`, never a `clear`.
# The clash rule is the lane rule: the same `<file>::<part>`, or at least half of the candidate's code files (docs not
# counted) are the held ticket's, a directory or glob covering the files below it; with --any-file, one of them.
# Exit codes: 0 ok, 1 a read failed (no line is printed: never read as clear), 2 bad arguments, 5 the repo isn't
# attached to this session, 124 a gh call timed out.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
gho_sh="${OPTIVEM_GHO_SH:-$here/gh-optivem.sh}"  # a stub in scripts/tests/run-clash.test.sh
usage() { sed -n '/^# Usage:/,/^# Held tickets:/{/^# Held tickets:/!p;}' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
. "$here/claim-rule.sh"
gh_time_limit

lower() { tr '[:upper:]' '[:lower:]' <<<"$1"; }
clones=() cands=() named=" " run="" given="" any=0 among=0
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; clones+=("$2"); shift 2 ;;
    --run) [ -n "${2:-}" ] || usage; run="$2"; shift 2 ;;
    --any-file) any=1; shift ;;
    --among) among=1; shift ;;
    --named) [ $# -ge 2 ] || usage; named+="${2//,/ } "; shift 2 ;;
    --files) [[ "${2:-}" == *=* ]] && is_ref "${2%%=*}" || usage; given+="${2%%=*}"$'\t'"${2#*=}"$'\n'; shift 2 ;;
    -*) usage ;;
    *) is_ref "$1" || { echo "optivem: '$1' is not an issue ref (owner/repo#N)" >&2; exit 2; }; cands+=("$1"); shift ;;
  esac
done
[ ${#clones[@]} -gt 0 ] && { [ "$among" = 1 ] || [ ${#cands[@]} -gt 0 ]; } || usage

# The files of candidate list $1 that clash with held list $2, one per line; nothing when they don't clash.
# Twin of the lane rule: glob2re, lit, shares, meet, isdoc and majority in speedup.sh (and `groups` in brief.sh). Keep
# them in step; scripts/tests/run-clash.test.sh pins the same cases.
shared() {
  awk -v x="$1" -v y="$2" -v z="${3:-}" -v any="$any" '
    function glob2re(g,   i, c, out) {
      out = ""
      for (i = 1; i <= length(g); i++) {
        c = substr(g, i, 1)
        if (c == "*" && substr(g, i + 1, 1) == "*") { out = out ".*"; i++ }
        else if (c == "*") out = out "[^/]*"
        else if (c == "?") out = out "[^/]"
        else if (index("\\^$.[]|()+{}", c)) out = out "\\" c
        else out = out c
      }
      return "^" out "(/.*)?$"
    }
    function lit(g,   i) { i = match(g, /[*?]/); return i ? substr(g, 1, i - 1) : g }
    function shares(a, b,   ga, gb, pa, pb) {
      sub(/::.*$/, "", a); sub(/::.*$/, "", b)
      if (a == b) return 1
      ga = (a ~ /[*?]/); gb = (b ~ /[*?]/)
      if (!gb && b ~ glob2re(a)) return 1
      if (!ga && a ~ glob2re(b)) return 1
      if (ga && gb) { pa = lit(a); pb = lit(b); return index(pa, pb) == 1 || index(pb, pa) == 1 }
      if (ga) { pa = lit(a); return pa == b || index(pa, b "/") == 1 }
      if (gb) { pb = lit(b); return pb == a || index(pb, a "/") == 1 }
      return 0
    }
    function isdoc(f) { return f ~ /(^|\/)docs\// || f ~ /(^|\/)(README|CONTRIBUTING|LAYOUT|CHANGELOG|LICENSE|CLAUDE)(\.md)?$/ }
    function add(f) { if (!(f in listed)) { listed[f] = 1; out[++no] = f } }
    # The files of list s that match no ignored path, into out; returns their number.
    function kept(s, out,   all, n, i, k, f, no) {
      n = split(s, all, " ")
      for (i = 1; i <= n; i++) {
        f = all[i]; sub(/::.*$/, "", f)
        for (k = 1; k <= nz; k++) if (f ~ glob2re(fz[k])) break
        if (k > nz) out[++no] = all[i]
      }
      return no
    }
    BEGIN {
      nz = split(z, fz, " "); nx = kept(x, fx); ny = kept(y, fy)
      for (a = 1; a <= nx; a++) {
        f = fx[a]; sub(/::.*$/, "", f); px = index(fx[a], "::")
        for (b = 1; b <= ny; b++) {
          py = index(fy[b], "::")
          if (px && py && substr(fx[a], px) == substr(fy[b], py) && shares(fx[a], fy[b])) { same = 1; add(fx[a]) }
        }
        if (f == "" || isdoc(f)) continue
        if (!(f in seen)) { seen[f] = 1; nc++ }
        for (b = 1; b <= ny; b++) if (!(f in hit) && !(px && index(fy[b], "::")) && shares(fx[a], fy[b])) { hit[f] = 1; cnt++; h[++nh] = f }
      }
      major = cnt > 0 && (any || 2 * cnt >= nc)
      if (major) for (i = 1; i <= nh; i++) add(h[i])
      if (same || major) for (i = 1; i <= no; i++) print out[i]
    }'
}

# The implement.overlapIgnorePaths setting of each clone, space separated.
ignored=()
for i in "${!clones[@]}"; do
  j="$(bash "$here/config.sh" --get implement.overlapIgnorePaths "${clones[$i]}")" || die "could not read the implement.overlapIgnorePaths setting"
  [ -n "$j" ] || j='[]'
  ignored[$i]="$(jq -r 'join(" ")' <<<"$j" | tr -d '\r')" || die "the implement.overlapIgnorePaths setting is not a list of paths: $j"
done

# --among: the tickets of one round against each other, by the same rule.
if [ "$among" = 1 ]; then
  [ ${#cands[@]} -eq 0 ] || usage
  lines=() lists=() extra=()
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    [ -n "$line" ] || continue
    IFS=$'\t' read -r ref _ files <<<"$line"
    read -ra words <<<"${files//,/ }"   # a directory's trailing slash off, as a `Touches:` line's
    lines+=("$line"); lists+=("${words[*]%/}"); extra+=("")
  done
  for ((j = 1; j < ${#lines[@]}; j++)); do
    for ((i = 0; i < j; i++)); do
      s="$(shared "${lists[$j]}" "${lists[$i]}" "${ignored[0]}")" || die "could not compare the tickets of the round"
      [ -n "$s" ] || continue
      tag="::overlap-$((i + 1))-$((j + 1))"
      extra[$i]+=" $tag"; extra[$j]+=" $tag"
      echo "shared: ${lines[$j]%%$'\t'*} with ${lines[$i]%%$'\t'*}: $(paste -sd , - <<<"$s")" >&2
    done
  done
  for ((i = 0; i < ${#lines[@]}; i++)); do printf '%s%s\n' "${lines[$i]}" "${extra[$i]}"; done
  exit 0
fi

repos=()
for d in "${clones[@]}"; do
  git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || die "$d is not a git clone"
  r="$(repo_of "$d")" && [ -n "$r" ] || die "could not resolve the GitHub repo of $d from its origin remote"
  repos+=("$(lower "$r")")
done
for c in "${cands[@]}"; do
  found=""
  for r in "${repos[@]}"; do [ "$(lower "${c%%#*}")" != "$r" ] || found=1; done
  [ -n "$found" ] || { echo "optivem: run-clash.sh: no -C clone for $c" >&2; exit 2; }
done

# `<created_at><TAB><run>` of the latest run comment of the repo's own people on $1, empty when there is none.
run_of() {
  local out
  out="$(ghs api --paginate "repos/${1%%#*}/issues/${1#*#}/comments" \
    --jq '.[] | select((.author_association // "") | IN("OWNER", "MEMBER", "COLLABORATOR")) | {at: (.created_at // ""), line: ((.body // "") | split("\n")[0])} | select(.line | startswith("In run ") or startswith("optivem-claim: run ")) | .at + "\t" + .line')" \
    || die "could not read the comments of $1"
  tr -d '\r' <<<"$out" | tail -n 1 | sed -E 's/\t(In run |optivem-claim: run )/\t/; s/[[:space:]]+$//'
}

# `<clone index><TAB><ref><TAB><run>` per ticket another live run holds, in the repos of the candidates. Each run's
# liveness is read once.
held="" stale="" live=" " gone=" "
for i in "${!clones[@]}"; do
  has=""
  for c in "${cands[@]}"; do [ "$(lower "${c%%#*}")" != "${repos[$i]}" ] || has=1; done
  [ -n "$has" ] || continue
  refs=""
  for status in inProgress inReview; do
    list="$(bash "$gho_sh" tickets -C "${clones[$i]}" list "$status" --json)" || die "could not list the $status tickets of ${repos[$i]}"
    out="$(jq -r 'select(.parent != true) | select([(.labels // [])[] | (.name? // .) | ascii_downcase] | index("epic") | not) | .ref' <<<"$list")" \
      || die "could not read the $status tickets of ${repos[$i]} (not JSON)"
    refs+="$(tr -d '\r' <<<"$out")"$'\n'
  done
  for ref in $(awk 'NF && !seen[$0]++' <<<"$refs"); do
    mark="$(run_of "$ref")" || die "could not read the comments of $ref"
    theirs="${mark#*$'\t'}"
    [ -n "$theirs" ] && [ "$theirs" != "$run" ] && [[ "$gone" != *" $theirs "* ]] || continue
    if ! is_ref "$theirs"; then
      fresh="$(young_marker "${mark%%$'\t'*}" "${clones[$i]}")" || die "could not read how old the run marker of $ref is"
      [ "$fresh" = yes ] || { stale+="stale"$'\t'"$ref"$'\t'"$theirs"$'\t'"${mark%%$'\t'*}"$'\n'; continue; }
    elif [[ "$live" != *" $theirs "* ]]; then
      state="$(bash "$run_ticket_sh" -C "${clones[$i]}" alive "$theirs")" || die "could not read whether the run $theirs, which holds $ref, is alive"
      case "$state" in
        live\ *|paused\ *) live+="$theirs " ;;
        dead\ *|closed\ *) gone+="$theirs "; continue ;;
        *) die "could not read whether the run $theirs, which holds $ref, is alive (got '$state')" ;;
      esac
    fi
    held+="$i"$'\t'"$ref"$'\t'"$theirs"$'\n'
  done
  # A locked ticket is another run's too, before its status moves.
  slug=""
  for c in "${cands[@]}"; do [ "$(lower "${c%%#*}")" != "${repos[$i]}" ] || { slug="${c%%#*}"; break; }; done
  locks="$(bash "$ticket_lock_sh" list "$slug" </dev/null)" || die "could not list the ticket locks of $slug"
  while read -r ref _ renewed _ _ theirs; do
    [ -n "$ref" ] && [ "${ref##*#}" != choose ] && [ "$theirs" != "$run" ] || continue
    [[ "${held,,}" != *$'\t'"${ref,,}"$'\t'* ]] || continue
    if [[ "$live" != *" $theirs "* ]]; then
      holds="$(lock_holds "$ref" "$theirs" "$renewed" "${clones[$i]}")" || die "could not read whether the lock of $ref still holds"
      [ "$holds" = yes ] || continue
    fi
    held+="$i"$'\t'"$ref"$'\t'"$theirs"$'\n'
  done <<<"${locks//$'\r'/}"
done
if [ -z "$held" ]; then
  printf '%s' "$stale"
  for c in "${cands[@]}"; do printf 'clear\t%s\n' "$c"; done
  exit 0
fi

# The files of ticket $1: those given with --files, else its `Touches:` line.
touches() {
  local body line
  line="$(awk -F'\t' -v r="$1" '$1 == r { f = f " " $2 } END { print f }' <<<"$given")"
  if [ -z "${line// /}" ]; then
    body="$(ghs api "repos/${1%%#*}/issues/${1#*#}" --jq '.body // ""')" || die "could not read $1"
    line="$(touches_line <<<"$body")"
  fi
  touches_words "$line"
}
# The files of the pushed commits that name ticket $2 in clone $1, `Bump to` commits apart.
commit_files() {
  local c="$1" ref="$2" up pat out="" log found=""
  pat="(^|[^0-9A-Za-z/_.-])${ref%%#*}#${ref#*#}([^0-9]|\$)"
  for up in "$(git -C "$c" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)" origin/main origin/master; do
    [ -n "$up" ] && git -C "$c" rev-parse -q --verify "$up^{commit}" >/dev/null 2>&1 || continue
    found=1
    log="$(git -C "$c" -c core.quotepath=false log "$up" -E --grep="$pat" --name-only --format='%x01%s')" || die "could not read the log of $up in $c"
    out+="$(tr -d '\r' <<<"$log" | awk '/^\001/ { skip = /^\001Bump to /; next } NF && !skip')"$'\n'
  done
  [ -n "$found" ] || die "$c has no origin/HEAD, origin/main or origin/master to read the pushed commits from"
  awk 'NF && !seen[$0]++' <<<"$out" | paste -sd ' ' -
}

# `<clone index><TAB><ref><TAB><known: 1 or 0><TAB><files>` per held ticket, and its `held` line.
rows="" result="$stale" fetched=" "
while IFS=$'\t' read -r i ref theirs; do
  [ -n "$ref" ] || continue
  if [[ "$fetched" != *" $i "* ]]; then
    git -C "${clones[$i]}" fetch --quiet origin || die "git fetch failed in ${clones[$i]}"
    fetched+="$i "
  fi
  t="$(touches "$ref")" || die "could not read the files of $ref"
  log="$(commit_files "${clones[$i]}" "$ref")" || die "could not read the commits of $ref"
  # A committed file that Touches names, with or without a part, adds nothing: the part stays.
  files="$(awk -v t="$t" -v c="$log" 'BEGIN {
    n = split(t, a, " "); for (i = 1; i <= n; i++) { out = out " " a[i]; f = a[i]; sub(/::.*$/, "", f); in_t[f] = 1 }
    n = split(c, b, " "); for (i = 1; i <= n; i++) if (!(b[i] in in_t)) out = out " " b[i]
    print substr(out, 2) }')"
  known=0; [ -z "$t" ] || known=1
  rows+="$i"$'\t'"$ref"$'\t'"$known"$'\t'"$files"$'\n'
  list="${files// /,}"
  result+="held"$'\t'"$ref"$'\t'"$theirs"$'\t'"${list:--}"$'\n'
done <<<"$held"

# Every line is built before the first is printed, so a failed read prints none.
for c in "${cands[@]}"; do
  others="" mine="" hits="" files="" unk=""
  others="$(awk -F'\t' -v r="$(lower "${c%%#*}")#" -v self="$(lower "$c")" 'index(tolower($2), r) == 1 && tolower($2) != self { print $2 "\t" $3 "\t" $4 }' <<<"$rows")"
  for i in "${!clones[@]}"; do
    [ "${repos[$i]}" != "$(lower "${c%%#*}")" ] || break
  done
  if [ -n "$others" ]; then
    mine="$(touches "$c")" || die "could not read the files of $c"
    if [ -z "$mine" ]; then
      unk="$c"
      mine="$(commit_files "${clones[$i]}" "$c")" || die "could not read the commits of $c"
    fi
    ci=$i
    while IFS=$'\t' read -r ref known theirs; do
      [ "$known" = 1 ] || unk="${unk:+$unk,}$ref"
      [ -n "$mine" ] && [ -n "$theirs" ] || continue
      s="$(shared "$mine" "$theirs" "${ignored[$ci]}")" || die "could not compare $c with $ref"
      [ -n "$s" ] || continue
      hits="${hits:+$hits,}$ref"; files+="$s"$'\n'
    done <<<"$others"
  fi
  if [ -n "$hits" ]; then
    v=clash; [[ "${named//$'\n'/ }" != *" $c "* ]] || v=warn
    result+="$v"$'\t'"$c"$'\t'"$hits"$'\t'"$(awk 'NF && !seen[$0]++' <<<"$files" | paste -sd , -)"$'\n'
  elif [ -n "$unk" ]; then result+="unknown"$'\t'"$c"$'\t'"$unk"$'\n'
  else result+="clear"$'\t'"$c"$'\n'
  fi
done
if [ -n "$run" ]; then
  while IFS=$'\t' read -r v c _; do
    [ "$v" = clash ] || continue
    rc=0; why="$(bash "$ticket_lock_sh" release "$c" --run "$run" 2>&1 >/dev/null </dev/null)" || rc=$?
    # 4: another run holds it, nothing of this run's to give back.
    [ "$rc" = 0 ] || [ "$rc" = 4 ] || echo "optivem: could not release the lock of $c (exit $rc), still held by run $run: $why" >&2
  done <<<"$result"
fi
printf '%s' "$result"
