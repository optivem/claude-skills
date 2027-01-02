#!/usr/bin/env bash
# Compare a stage's measured tokens with its budget (optivem/claude-skills#403), for the hand-back.
# Usage: token-budget.sh <triage|refine|implement> <tokens> <units> [--subagent | --subagents <N>] [--bare <N>] [--errors <N>] [--mockups <N>] [--human <N>] [--in-session-repos <N>]
#        token-budget.sh implement <tokens> --state <state file> [--skipped <refs>] [--already-done <refs>]
#        token-budget.sh --run-tokens <run log>   the run's measured tokens so far (optivem/claude-skills#566)
#        token-budget.sh --run-budget <run log> [-C <clone>]   may a new ticket start? (optivem/claude-skills#1101)
#        token-budget.sh --carry <run log> <file>   the log's sessions, for the run that goes on (#1126)
#        token-budget.sh --split <run log> [--state <state file> [--skipped <refs>] [--already-done <refs>] | --tickets <N>]
#                                                 an implement run's tokens per kind, checked (#924)
#   <tokens>: the measured tokens (an `Agent` result's count, a cycle log; `45k` and `45000` both work);
#   <units>: tickets handled; `--subagent`: the work ran in a helper subagent, whose start-up cost is budgeted too;
#   `--subagents <N>`: it ran in N subagents, each start-up budgeted (optivem/claude-skills#610; --subagent is N=1).
#   `--bare <N>` (refine only, optivem/claude-skills#891): N of the <units> are bare reports (no text, only an image),
#   budgeted at the `tokenBudgets.bare` allowance (default 4k) instead of the refine one.
#   `--errors <N>` (refine only, optivem/claude-skills#1003): N of the <units> are error reports (an error message and no
#   Done when), budgeted at the `tokenBudgets.errorReport` allowance (default 5k) instead of the refine one.
#   `--mockups <N>` (refine only, optivem/claude-skills#980): N mockup pages were built by helpers; each adds the
#   `tokenBudgets.mockup` allowance (default 75k, the page's own work, without the helper's start-up).
#   `--human <N>` (triage only, optivem/claude-skills#987): N of the <units> are `human` tickets, budgeted at the
#   `tokenBudgets.triageHuman` allowance (default 2k) instead of the triage one, and counted apart in the line.
#   `--in-session-repos <N>` (triage only, not with --subagent, optivem/claude-skills#948): the pass ran in the calling
#   session over N repos; with N above 1 the budget adds `tokenBudgets.triagePass` (default 18k), the reads of every
#   repo in scope that hardly depend on the number of tickets.
#   `--state <state file>` (implement only, in place of <units>; `--skipped`, `--already-done` as for --split): the run's
#   worked tickets and their sizes, from the progress state file (optivem/claude-skills#1021).
# An implement budget is the sum of a figure per ticket size (optivem/claude-skills#1021): `tokenBudgets.implementSmall`
#   (default 350k), `implement` (medium, 650k) and `implementBig` (2600k). The size is the state file's; a ticket with
#   none (and every ticket without --state) uses the medium figure, and the line says how many did.
# Budget = units x per-ticket tokens (+ N x the start-up tokens), from the `tokenBudgets` setting
#   (optivem/claude-skills#548; defaults: triage 3k per ticket in the triage set (optivem/claude-skills#1040), refine 2k per ticket, implement
#   650k per medium ticket in processed tokens (below), measured on three runs, optivem/claude-skills#964; small and
#   big are the rounded means of 51 small and 51 big tickets of 21 runs, 2026-12-23 to 2026-12-31 (109 medium ones
#   averaged 703k), a lane worker's tokens split evenly over its tickets, optivem/claude-skills#1021),
#   subagent 30k), read in the current directory's repo.
# An implement run's figures (--run-tokens, --split and so the `implement` budget) are processed tokens weighted by price
# (optivem/claude-skills#964), not the `Agent` result's count in the run log, which is the agent's context size at its last
# request. Each agent of the log (the line's 7th field) is read from its own transcript, `agent-<id>.jsonl` under
# $OPTIVEM_TRANSCRIPTS, else ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects: every request once, in input-token
# equivalents (input 1, cache write 1.25 or 2 for the 1-hour cache, cache read 0.1, output 5). A step with no agent id or
# no transcript on this computer has no figure: it is named, never replaced by its context size.
# --run-tokens prints the sum of those (0 when no agent is logged yet; a missing figure is said on stderr, the sum then
#   a lower bound; exit 1 when the log is missing), so the loop's budget stop (await-ready.sh --tokens) reads a measured
#   per-run count, not an estimate.
# --split (optivem/claude-skills#924) reads the run log's agent steps, each agent once, and prints:
#   Tokens by kind: workers <n> (<share>, <agents>), reviews ..., pre-work ...; <total> in all[, ~<n> per ticket] for <N>
#     ticket(s) against a budget of <the sum of each ticket's size figure>[ (<K> with no size, at the medium figure)];
#     processed tokens weighted by price
#   No figure for <K> step(s): <names>; ...   only when a finished agent step (worker, inline, review, subagent ...) has
#     no agent id or no transcript: the total is then a lower bound and no average per ticket is given
#   Leading session: orchestrator <n> (optivem/claude-skills#984): the session(s) the log names (`session` rows), each
#     request of its transcript `<session id>.jsonl` between the log's first and last line, weighted like the agents'; not
#     counted in the verdict. No session id, no transcript or no request there: it says which, never 0. With two or more
#     sessions each is measured over its own lines.
#   Inline, at most: <ticket> <n>   an inline step with no agent id: the leading session's tokens in its time window;
#     part of the orchestrator figure, not in the total, so then no average per ticket is given
#   Token verdict: within budget | over budget (<x>x)[; reviews <share>, above the <limit>% limit]   (nothing recorded:
#     not measured)
#   Main causes: ... and Offer: ...   only over the budget, or with reviews above the `reviewSharePercent` setting
#     (default 30) of the recorded tokens; the caller creates the ticket only on the user's yes. A run of fewer than 3
#     tickets that is not over its budget is not judged on that share (optivem/claude-skills#1125): the verdict still
#     prints it, says `not counted` and why, and nothing is offered
#   workers: steps worker, work and inline (optivem/claude-skills#949); reviews: step review; pre-work: every other step with a count and the subagent
#   steps. Tickets (optivem/claude-skills#1020): with --state, the progress state file's (progress.sh's header) tickets the
#   run worked, every status but queued and running, less the refs of --skipped and --already-done (separated by commas
#   or spaces); the skills always pass it. Else --tickets, else the tickets the log's worker, work, inline and review
#   steps name, said on a `Tickets:` line: a lane's worker row names only its first ticket.
#   Exit codes: 0 nothing to offer, 1 a ticket to offer, 2 bad arguments, a bad setting, or a log that is
#   missing, unreadable or malformed (its line is named; --run-tokens too, except that it exits 1 on a missing log).
# --run-budget (optivem/claude-skills#1101) compares the whole run's processed tokens so far with the
#   `implement.tokenBudget` setting (default 20000000; null: no limit), read in <clone> (default: the current
#   directory). Counted from the log's first line on: each session the log names (`session` rows), its own requests and
#   those of every agent it started (`<session id>/subagents/`, the ones still running included), plus any other agent
#   the log names. Prints one line. Exit 0: under the budget, or no limit; 1: reached, start no new ticket; 3: the
#   tokens could not all be read and the read part (said as `at least`) is under the budget: a missing figure is named,
#   never counted as zero; 2: bad arguments, a bad setting or a malformed log.
# A run that goes on by itself in another session (optivem/claude-skills#1126) counts the earlier ones: the file
#   $OPTIVEM_BUDGET_CARRY holds one `<session id> TAB <since epoch>` line per session of the run. --run-budget counts
#   each of them, up to the next line's start (what that session did later is not the run's), and adds its own log's
#   sessions. A missing file or transcript is a figure that can't be read (exit 3), never zero. Unset (a command the
#   user typed): the run starts at zero. --carry writes the sessions of <run log> into <file> (made when missing); exit
#   2 when the log names no session.
# Without --split or --run-tokens, prints one plain-terms line ending in `within budget`, `over budget` (up to 2x) or `OVER 2x: file a plugin gap`.
# Exit codes: 0 within 2x, 1 over 2x (the caller proposes or files a plugin-gap ticket), 2 bad arguments.
set -euo pipefail
usage() { sed -n '3,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
# The rows of a run log, CR and blank lines dropped, in the format run-log.sh writes: <epoch> TAB start|end TAB <ticket>
# TAB <step> TAB <result> TAB <tokens or empty>[ TAB <agent id>]; or <epoch> TAB session TAB - TAB - TAB <session id> TAB
# (which session writes the rows that follow). An unreadable log or any other row: exit 2, never skipped.
rows() {
  local raw
  raw="$(tr -d '\r' < "$1")" || { echo "optivem: could not read the run log $1" >&2; exit 2; }
  RUN_LOG_FILE="$1" awk -F'\t' '
    /^[ \t]*$/ { next }
    (NF != 6 && NF != 7) || $1 !~ /^[0-9]+$/ || ($2 != "start" && $2 != "end" && $2 != "session") || $6 !~ /^[0-9]*$/ {
      print "optivem: " ENVIRON["RUN_LOG_FILE"] " line " NR " is not a run-log row (run-log.sh format: <epoch> TAB start|end TAB <ticket> TAB <step> TAB <result> TAB <tokens>[ TAB <agent id>]); fix or remove it: " substr($0, 1, 120) > "/dev/stderr"
      exit 2
    }
    { print }' <<<"$raw" || exit 2
}
# The price-weighted tokens of one request (the weights of skill-timings.sh, kept equal by the test).
weighted_jq='def weighted:
  (.cache_creation_input_tokens // 0) as $write | ([.cache_creation.ephemeral_1h_input_tokens // 0, $write] | min) as $hour
  | (.input_tokens // 0) + 1.25 * ($write - $hour) + 2 * $hour + 0.1 * (.cache_read_input_tokens // 0)
    + 5 * (.output_tokens // 0);'
# `<agent id> TAB <processed tokens>` for each agent of the rows on stdin that has a transcript with a request in it.
# The same number of processes and one glob whatever the number of agents (optivem/claude-skills#1005): a process per
# agent, or a glob over every session's folder per agent, takes seconds on Windows.
processed() {
  local logs="${OPTIVEM_TRANSCRIPTS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}" ids id f want=" " files=()
  ids="$(awk -F'\t' 'NF == 7 && $7 != "" && !seen[$7]++ { print $7 }')"
  command -v jq >/dev/null 2>&1 || { echo "optivem: jq is needed to read the agents' transcripts" >&2; exit 2; }
  for id in $ids; do
    [[ ! "$id" =~ ^[A-Za-z0-9_-]+$ ]] || want="$want$id "
  done
  [ "$want" != " " ] || return 0
  shopt -s nullglob
  for f in "$logs"/*/*/subagents/agent-*.jsonl; do
    id="${f##*/agent-}"
    [[ "$want" != *" ${id%.jsonl} "* ]] || files+=("$f")
  done
  shopt -u nullglob
  [ ${#files[@]} -gt 0 ] || return 0
  # awk puts the agent id of its file before each line that has a usage (the only ones counted).
  awk 'index($0, "\"usage\"") { id = FILENAME; sub(/.*\/agent-/, "", id); sub(/\.jsonl$/, "", id); print id "\t" $0 }' "${files[@]}" \
    | jq -nrR "$weighted_jq"'
      reduce (inputs | index("\t") as $i | .[0:$i] as $id | .[$i + 1:] | fromjson? | objects | [$id, .]) as [$id, $o] ({};
        if $o.type == "assistant" and ($o.message.usage? != null) and $o.message.model != "<synthetic>"
        then ($o.message.id // $o.requestId // $o.uuid) as $r | .[$id][$r] = ([.[$id][$r] // 0, ($o.message.usage | weighted)] | max)
        else . end)
      | to_entries[] | "\(.key)\t\(.value | add | round)"' | tr -d '\r' \
    || { echo "optivem: could not read the agents' transcripts" >&2; exit 2; }
}
# The leading session of the rows of a log ($1), measured from its transcript (optivem/claude-skills#984). Sets `orch`
# (the `Leading session:` line) and `inline` (`<row number> TAB <tokens>` for each inline step that has a figure).
leading() {
  local logs="${OPTIVEM_TRANSCRIPTS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}" windows id files reqs out
  local n=0 total=0 got=0 gaps=""
  orch="" inline=""
  windows="$(awk -F'\t' '
    $2 == "session" { cur = $5; if (!(cur in seen)) { seen[cur] = 1; ids[++m] = cur } }
    {
      if (min == "" || $1 < min) min = $1; if ($1 > max) max = $1
      if (cur == "") { if (early == "" || $1 < early) early = $1 }
      else { if (!(cur in from) || $1 < from[cur]) from[cur] = $1; if ($1 > to[cur]) to[cur] = $1 }
    }
    $2 == "session" { next }
    $4 == "inline" && $7 == "" && $2 == "start" { open[$3] = $1 }
    $4 == "inline" && $7 == "" && $2 == "end" { w++; row[w] = NR; a[w] = ($3 in open) ? open[$3] : (last != "" ? last : $1); b[w] = $1; by[w] = cur; delete open[$3] }
    { last = $1 }
    END {
      for (i = 1; i <= m; i++) {
        id = ids[i]; f = from[id]
        if (m == 1) { print "S\t" id "\t" min "\t" max; continue }
        if (i == 1 && early != "" && early < f) f = early
        print "S\t" id "\t" f "\t" to[id]
      }
      for (i = 1; i <= w && m; i++) print "I\t" (by[i] == "" ? ids[1] : by[i]) "\t" a[i] "\t" b[i] "\t" row[i]
    }' <<<"$1")"
  if [ -z "$windows" ]; then orch="Leading session: orchestrator not measured: no session id in the run log"; return 0; fi
  shopt -s nullglob
  for id in $(awk -F'\t' '$1 == "S" { print $2 }' <<<"$windows"); do
    n=$((n + 1))
    [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || { gaps="$gaps; '$id' is not a session id"; continue; }
    files=("$logs"/*/"$id".jsonl)
    [ ${#files[@]} -gt 0 ] || { gaps="$gaps; no transcript for session $id on this computer"; continue; }
    # A transcript is big: only the lines with a usage are parsed, once, whatever the number of windows.
    reqs="$(cat "${files[@]}" | { grep -F '"usage"' || [ $? -eq 1 ]; } | jq -rR "$weighted_jq"'
      fromjson? | objects | select(.type == "assistant" and .message.usage? != null and .message.model != "<synthetic>"
        and .isSidechain != true and .timestamp != null)
      | ["R", (.timestamp[0:19] + "Z" | fromdateiso8601), (.message.id // .requestId // .uuid), (.message.usage | weighted)] | @tsv' | tr -d '\r')" \
      || { echo "optivem: could not read the transcript of session $id" >&2; exit 2; }
    out="$(awk -F'\t' -v id="$id" '
      $1 == "R" { r++; at[r] = $2; req[r] = $3; tok[r] = $4; next }
      $2 == id { w++; kind[w] = $1; a[w] = $3; b[w] = $4; row[w] = $5 }
      END {
        for (i = 1; i <= w; i++) {
          split("", most); s = 0; hit = 0
          for (j = 1; j <= r; j++) if (at[j] >= a[i] && at[j] <= b[i] && (!(req[j] in most) || tok[j] > most[req[j]])) { most[req[j]] = tok[j]; hit = 1 }
          for (x in most) s += most[x]
          if (hit) printf "%s\t%s\t%.0f\n", kind[i], row[i], s
        }
      }' <(printf '%s\n' "$reqs") <(printf '%s\n' "$windows"))"
    if grep -q '^S' <<<"$out"; then
      got=$((got + 1)); total=$((total + $(awk -F'\t' '$1 == "S" { print $3 }' <<<"$out")))
    else gaps="$gaps; no request of session $id between the log's first and last line"; fi
    inline="$inline$(awk -F'\t' '$1 == "I" { print $2 "\t" $3 }' <<<"$out")"$'\n'
  done
  shopt -u nullglob
  gaps="${gaps#; }"
  if [ "$got" -eq 0 ]; then orch="Leading session: orchestrator not measured: $gaps"; return 0; fi
  local what="its transcript between the log's first and last line, weighted like the agents'"
  [ "$n" -eq 1 ] || what="$n sessions wrote this log, each measured over its own lines, weighted like the agents'"
  [ -z "$gaps" ] || what="at least this: $gaps"
  [ "$total" -lt 1000 ] || total="$(((total + 500) / 1000))k"
  orch="Leading session: orchestrator $total ($what; its inline steps are in it; not counted in the verdict: tokenBudgets.implement was set from agents only)"
}
if [ "${1:-}" = --run-tokens ]; then
  [ $# -eq 2 ] || usage
  [ -f "$2" ] || { echo "optivem: no run log at $2" >&2; exit 1; }
  log="$(rows "$2")" || exit 2
  proc="$(processed <<<"$log")" || exit 2
  PROC="$proc" awk -F'\t' '
    BEGIN { m = split(ENVIRON["PROC"], l, "\n"); for (i = 1; i <= m; i++) if (split(l[i], f, "\t") == 2) tot[f[1]] = f[2] }
    $7 != "" { if ($7 in tot) used[$7] = 1; else gone[$7] = 1; next }
    $2 == "end" && ($6 != "" || $4 == "worker" || $4 == "work" || $4 == "inline" || $4 == "review") { gone["line " NR] = 1 }
    END {
      for (id in used) t += tot[id]
      for (id in gone) miss++
      if (miss) print "optivem: no processed-token figure for " miss " agent step(s) (no agent id, or no transcript on this computer): the total is at least this" > "/dev/stderr"
      printf "%d\n", t
    }' <<<"$log"; exit 0
fi
# Adds to the carry file $2 the sessions of the rows $1 that it lacks, each since the log's first line.
carry_add() {
  local id from
  from="$(awk -F'\t' 'min == "" || $1 + 0 < min { min = $1 + 0 } END { print min + 0 }' <<<"$1")"
  for id in $(awk -F'\t' '$2 == "session" && !seen[$5]++ { print $5 }' <<<"$1"); do
    [ -f "$2" ] && cut -f1 "$2" | tr -d '\r' | grep -qxF -- "$id" || printf '%s\t%s\n' "$id" "$from" >> "$2" || return 1
  done
}
if [ "${1:-}" = --carry ]; then
  [ $# -eq 3 ] && [ -n "$3" ] || usage
  [ -f "$2" ] || { echo "optivem: no run log at $2" >&2; exit 2; }
  log="$(rows "$2")" || exit 2
  awk -F'\t' '$2 == "session" { f = 1 } END { exit !f }' <<<"$log" \
    || { echo "optivem: no session id in the run log $2: the run that goes on cannot count this one" >&2; exit 2; }
  mkdir -p "$(dirname "$3")" && carry_add "$log" "$3" || { echo "optivem: could not write $3" >&2; exit 2; }
  echo "carried: $3"; exit 0
fi
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# 950k, 12.3M, 20M
human_tokens() { awk -v t="$1" 'BEGIN { if (t >= 999500) { s = sprintf("%.1f", t / 1000000); sub(/\.0$/, "", s); print s "M" } else printf "%.0fk\n", t / 1000 }'; }
if [ "${1:-}" = --run-budget ]; then
  [ $# -eq 2 ] || { [ $# -eq 4 ] && [ "$3" = -C ] && [ -n "$4" ]; } || usage
  runlog="$2" clone="${4:-.}"
  [ -d "$clone" ] || { echo "optivem: no clone at $clone" >&2; exit 2; }
  budget="$(bash "$here/config.sh" --get implement.tokenBudget "$clone" | tr -d '\r')" \
    || { echo "optivem: could not read the implement.tokenBudget setting" >&2; exit 2; }
  [ -n "$budget" ] || { echo "run budget: no limit (implement.tokenBudget is null)"; exit 0; }
  [[ "$budget" =~ ^[1-9][0-9]*$ ]] || { echo "optivem: the implement.tokenBudget setting '$budget' is not a whole number above 0" >&2; exit 2; }
  shown="$(human_tokens "$budget")"
  [ -f "$runlog" ] || { echo "run budget: tokens used could not be read: no run log at $runlog (budget $shown)"; exit 3; }
  log="$(rows "$runlog")" || exit 2
  command -v jq >/dev/null 2>&1 || { echo "optivem: jq is needed to read the transcripts" >&2; exit 2; }
  logs="${OPTIVEM_TRANSCRIPTS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"
  from="$(awk -F'\t' 'min == "" || $1 + 0 < min { min = $1 + 0 } END { print min + 0 }' <<<"$log")"
  files=() gaps="" inside=" " windows=""
  # the earlier sessions of a run that goes on by itself: `<id> TAB <since> TAB <until or 0>`
  carry="${OPTIVEM_BUDGET_CARRY:-}" earlier="" own="$(awk -F'\t' '$2 == "session" && !seen[$5]++ { print $5 }' <<<"$log")"
  if [ -n "$carry" ]; then
    if [ -f "$carry" ]; then
      carry_add "$log" "$carry" || { echo "optivem: could not write $carry" >&2; exit 2; }   # first: it ends the one before
      earlier="$(tr -d '\r' < "$carry" | OWN="$own" awk -F'\t' '
        BEGIN { m = split(ENVIRON["OWN"], o, "\n"); for (i = 1; i <= m; i++) mine[o[i]] = 1 }
        NF == 2 && $2 ~ /^[0-9]+$/ { n++; id[n] = $1; since[n] = $2; next }
        NF { exit 2 }
        END { for (i = 1; i <= n; i++) if (!(id[i] in mine)) print id[i] "\t" since[i] "\t" (i < n ? since[i + 1] : 0) }')" \
        || { echo "optivem: $carry is not a budget carry file (<session id> TAB <epoch> per line); fix or remove it" >&2; exit 2; }
    else gaps="$gaps; the earlier sessions of this run are not counted: no file $carry"; fi
  fi
  shopt -s nullglob
  while IFS=$'\t' read -r id since until; do
    [ -n "$id" ] || continue
    [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || { gaps="$gaps; '$id' is not a session id"; continue; }
    main=("$logs"/*/"$id".jsonl)
    [ ${#main[@]} -gt 0 ] || { gaps="$gaps; no transcript for session $id on this computer"; continue; }
    for f in "${main[@]}" "$logs"/*/"$id"/subagents/agent-*.jsonl; do
      files+=("$f"); windows="$windows$f"$'\t'"$since"$'\t'"$until"$'\n'
      [[ "$f" != */subagents/agent-* ]] || { a="${f##*/agent-}"; inside="$inside${a%.jsonl} "; }
    done
  done <<<"$earlier
$(awk -v from="$from" 'NF { print $0 "\t" from "\t" 0 }' <<<"$own")"
  shopt -u nullglob
  [ -n "$own" ] || gaps="$gaps; no session id in the run log, so the leading session is not measured"
  total=0 requests=0
  if [ ${#files[@]} -gt 0 ]; then
    # one awk and one jq whatever the number of files; a request counts once per file, by its largest figure. In a
    # session's own transcript a sidechain line repeats an agent's and is left out.
    sums="$(WINDOWS="$windows" awk '
      BEGIN { m = split(ENVIRON["WINDOWS"], l, "\n"); for (i = 1; i <= m; i++) if (split(l[i], f, "\t") == 3) w[f[1]] = f[2] "\t" f[3] }
      index($0, "\"usage\"") { print FILENAME "\t" w[FILENAME] "\t" $0 }' "${files[@]}" \
      | jq -nrR "$weighted_jq"'
        reduce (inputs | split("\t") as $p | ($p[3:] | join("\t") | fromjson? | objects) | [$p[0], ($p[1] | tonumber), ($p[2] | tonumber), .])
            as [$f, $from, $until, $o] ({};
            if $o.type == "assistant" and ($o.message.usage? != null) and $o.message.model != "<synthetic>"
              and ($o.isSidechain != true or ($f | test("/subagents/agent-")))
              and ($o.timestamp == null
                or (($o.timestamp[0:19] + "Z" | fromdateiso8601) as $t | $t >= $from and ($until == 0 or $t < $until)))
            then ($o.message.id // $o.requestId // $o.uuid) as $r
              | .["\($f)\t\($r)"] = ([.["\($f)\t\($r)"] // 0, ($o.message.usage | weighted)] | max)
            else . end)
        | "\([.[]] | add // 0 | round) \(length)"' | tr -d '\r')" \
      || { echo "optivem: could not read the transcripts" >&2; exit 2; }
    read -r total requests <<<"$sums"
  fi
  # the agents the log names that are in no session folder read above
  others="$(awk -F'\t' -v inside="$inside" 'NF == 7 && $7 != "" && !index(inside, " " $7 " ")' <<<"$log")"
  if [ -n "$others" ]; then
    proc="$(processed <<<"$others")" || exit 2
    while IFS=$'\t' read -r a n; do
      [ -z "$a" ] || { total=$((total + n)); requests=$((requests + 1)); }
    done <<<"$proc"
    lost="$(PROC="$proc" awk -F'\t' '
      BEGIN { m = split(ENVIRON["PROC"], l, "\n"); for (i = 1; i <= m; i++) if (split(l[i], f, "\t") == 2) got[f[1]] = 1 }
      !($7 in got) && !seen[$7]++ { n++ } END { print n + 0 }' <<<"$others")"
    [ "$lost" -eq 0 ] || gaps="$gaps; no transcript for $lost agent(s) the log names"
  fi
  gaps="${gaps#; }"
  [ "$requests" -gt 0 ] || { echo "run budget: tokens used could not be read: ${gaps:-no request in the transcripts since the run log\047s first line} (budget $shown)"; exit 3; }
  used="$(human_tokens "$total")"
  [ -z "$gaps" ] || used="at least $used"
  note="${gaps:+ ($gaps)}"
  [ "$total" -lt "$budget" ] || { echo "run budget reached: $used of $shown tokens used$note"; exit 1; }
  [ -z "$gaps" ] || { echo "run budget: tokens used could not all be read: $used of $shown$note"; exit 3; }
  echo "run budget: $used of $shown tokens used"; exit 0
fi
setting() {  # a whole-number setting, read in the current repo
  local v; v="$(bash "$here/config.sh" --get "$1" | tr -d '\r')" || { echo "optivem: could not read the $1 setting" >&2; exit 2; }
  [[ "$v" =~ ^[0-9]+$ ]] || { echo "optivem: the $1 setting '$v' is not a whole number" >&2; exit 2; }
  echo "$v"
}
# `<worked> <small> <medium> <big>` of the state file $1 without the refs of $2: every status but queued and running.
state_sizes() {
  [ -f "$1" ] || { echo "optivem: no state file at $1" >&2; exit 2; }
  tr -d '\r' < "$1" | STATE_FILE="$1" LEFT="$2" awk -F'\t' '
    BEGIN { n = split(ENVIRON["LEFT"], l, /[ ,]+/); for (i = 1; i <= n; i++) out[l[i]] = 1 }
    /^#/ || /^[ \t]*$/ { next }
    NF < 10 || $6 !~ /^(queued|running|reviewing|committed|done|rerun|blocked|stuck)$/ {
      print "optivem: " ENVIRON["STATE_FILE"] " line " NR " is not a state-file row (progress.sh header); fix it: " substr($0, 1, 120) > "/dev/stderr"
      bad = 1; exit 2
    }
    $6 != "queued" && $6 != "running" && !($2 in out) && !($2 in seen) { seen[$2] = 1; c++; s[$5]++ }
    END { if (!bad) print c + 0, s["small"] + 0, s["medium"] + 0, s["big"] + 0 }' || exit 2
}
# the lists are refs: a bare count (as progress.sh --counts takes) can't say which tickets to leave out
refs_only() { ! tr ', ' '\n\n' <<<"$1" | grep -v '#' | grep -q .; }
size_setting() {
  local v; v="$(setting "tokenBudgets.$1")" || exit 2
  [ "$v" -ge 1 ] || { echo "optivem: the tokenBudgets.$1 setting must be 1 or more" >&2; exit 2; }
  echo "$v"
}
if [ "${1:-}" = --split ]; then
  [ $# -ge 2 ] || usage
  runlog="$2"; shift 2
  tickets=0 state="" left=""
  while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || usage
    case "$1" in
      --tickets) [[ "$2" =~ ^[1-9][0-9]*$ ]] || usage; tickets="$2" ;;
      --state) [ -n "$2" ] || usage; state="$2" ;;
      --skipped|--already-done) left="$left $2" ;;
      *) usage ;;
    esac
    shift 2
  done
  [ -z "$state" ] || [ "$tickets" -eq 0 ] || usage
  [ -z "${left//[ ,]/}" ] || { [ -n "$state" ] && refs_only "$left"; } || usage
  [ -f "$runlog" ] || { echo "optivem: no run log at $runlog" >&2; exit 2; }
  log="$(rows "$runlog")" || exit 2
  small=0 medium=0 big=0
  if [ -n "$state" ]; then
    sizes="$(state_sizes "$state" "$left")" || exit 2
    read -r tickets small medium big <<<"$sizes"
  fi
  per="$(size_setting implement)" && per_small="$(size_setting implementSmall)" && per_big="$(size_setting implementBig)" || exit 2
  limit="$(setting reviewSharePercent)"
  # the budget of the state file's tickets; without one no size is known and awk takes tickets x the medium figure
  sized=$((small * per_small + medium * per + big * per_big)) unsized=0
  if [ -n "$state" ]; then unsized=$((tickets - small - medium - big)); sized=$((sized + unsized * per)); fi
  [ "$limit" -le 100 ] || { echo "optivem: the reviewSharePercent setting '$limit' is over 100" >&2; exit 2; }
  proc="$(processed <<<"$log")" || exit 2
  command -v jq >/dev/null 2>&1 || { echo "optivem: jq is needed to read the transcripts" >&2; exit 2; }
  leading "$log"
  PROC="$proc" ORCH="$orch" INLINE="$inline" awk -F'\t' -v per="$per" -v limit="$limit" -v tickets="$tickets" -v state="$state" -v sized="$sized" -v unsized="$unsized" '
    function k(t) { return t >= 1000 ? int(t / 1000 + 0.5) "k" : t + 0 }
    function pct(t) { return sprintf("%.0f%%", t * 100 / sum) }
    function part(c, label) { return label " " k(t[c]) " (" pct(t[c]) ", " n[c] + 0 " agent" (n[c] == 1 ? "" : "s") ")" }
    BEGIN { m = split(ENVIRON["PROC"], l, "\n"); for (i = 1; i <= m; i++) if (split(l[i], f, "\t") == 2) proc[f[1]] = f[2]; m = 0
      c = split(ENVIRON["INLINE"], l, "\n"); for (i = 1; i <= c; i++) if (split(l[i], f, "\t") == 2) win["line " f[1]] = f[2] }
    function session() {
      print ENVIRON["ORCH"]
      if (inl != "") print "Inline, at most (the leading session\047s tokens in the step\047s time window, where other work can fall too; part of the orchestrator figure, not added to it or to the total): " inl
    }
    $2 == "session" { next }
    $2 != "end" && $7 == "" { next }
    $2 == "start" || $6 ~ /^[0-9]+$/ || $4 == "worker" || $4 == "work" || $4 == "inline" || $4 == "review" || $4 ~ /^subagent / {
      c = ($4 == "worker" || $4 == "work" || $4 == "inline") ? "w" : ($4 == "review") ? "r" : "p"
      id = $7 != "" ? $7 : "line " NR   # an agent id: only its last total counts (optivem/claude-skills#874)
      if (!(id in kind)) { ids[++m] = id; name[id] = $4 }
      kind[id] = c
      if ($3 != "" && $3 != "-") {
        if (!((id, $3) in named)) { named[id, $3] = 1; name[id] = name[id] " " $3 }
        if (c != "p" && !($3 in seen)) { seen[$3] = 1; worked++ }
      }
      if (id in proc) tot[id] = proc[id]
    }
    END {
      for (i = 1; i <= m; i++) {
        id = ids[i]
        if (!(id in tot) && (id in win)) { inl = inl (inl == "" ? "" : ", ") name[id] " " k(win[id]); continue }
        if (!(id in tot)) name[id] = name[id] (id ~ /^line / ? " (no agent id)" : " (no transcript)")
        if (id in tot) { t[kind[id]] += tot[id]; n[kind[id]]++; sum += tot[id] }
        else { miss++; missing = missing (missing == "" ? "" : ", ") name[id] }
      }
      from_log = !tickets && state == ""
      if (from_log) tickets = worked + 0
      budget = sized
      if (state == "") { budget = tickets * per; unsized = tickets }
      nofig = miss ? "No figure for " miss " step" (miss == 1 ? "" : "s") ": " missing : ""
      if (!sum) {
        print "Tokens by kind: none recorded"
        if (miss) print nofig
        session()
        print "Token verdict: not measured"
        exit 0
      }
      line = "Tokens by kind: " part("w", "workers") ", " part("r", "reviews") ", " part("p", "pre-work") "; " k(sum) " in all"
      part_only = miss || inl != ""
      if (tickets) line = line (part_only ? "" : ", ~" k(int(sum / tickets)) " per ticket") " for " tickets " ticket(s) against a budget of ~" k(budget) (unsized ? " (" unsized " with no size, at the medium figure)" : "")
      print line "; processed tokens, weighted by price, from the agents\047 transcripts"
      if (from_log) print "Tickets: counted from the run log\047s rows only (no --state), where a lane\047s later tickets are missing"
      if (miss) print nofig "; the total is at least this, so no average per ticket"
      session()
      miss = part_only
      over = tickets && sum > budget
      high = t["r"] * 100 > limit * sum
      # a review has a fixed cost (the diff and the Done when), which one or two tickets do not average out
      few = high && !over && tickets && tickets < 3
      if (few) high = 0
      ratio = tickets ? sprintf("%.1fx", int(sum * 10 / budget) / 10) : ""
      v = !tickets ? "no ticket to budget against" : over ? "over budget (" ratio ")" : miss ? "within budget on the recorded figures only" : "within budget"
      if (high) v = v "; reviews " pct(t["r"]) (miss ? " of the recorded tokens" : "") ", above the " limit "% limit"
      if (few) v = v "; reviews " pct(t["r"]) (miss ? " of the recorded tokens" : "") ", above the " limit "% limit, not counted: fewer than 3 tickets and not over budget, and the fixed cost of a review does not average out over so few"
      print "Token verdict: " v
      if (!over && !high) exit 0
      cause = "workers " pct(t["w"]) ", reviews " pct(t["r"]) ", pre-work " pct(t["p"])
      if (n["r"] && tickets) cause = cause "; " n["r"] " review agent" (n["r"] == 1 ? "" : "s") " for " tickets " ticket(s)"
      for (j = 1; j <= 3; j++) {
        b = ""
        for (i = 1; i <= m; i++) if ((ids[i] in tot) && !(ids[i] in used) && (b == "" || tot[ids[i]] > tot[b])) b = ids[i]
        if (b == "") break
        used[b] = 1; cause = cause (j == 1 ? "; the most tokens: " : ", ") name[b] " " k(tot[b])
      }
      print "Main causes: " cause
      fit = !tickets ? "with no ticket to budget against" : over ? "at " ratio " its budget" : miss ? "within budget on the recorded figures only" : "within budget"
      print "Offer: a ticket to investigate the token usage, \"Token usage: implement run " fit (high ? ", reviews " pct(t["r"]) " of " (miss ? "the recorded tokens" : "it") : "") "\", with these figures (created only on your yes)"
      exit 1
    }' <<<"$log"
  exit $?
fi
[ $# -ge 3 ] || usage
stage="$1"; tok="$2"; units=""
if [ "$3" = --state ]; then shift 2; else units="$3"; shift 3; [ -n "$units" ] || usage; fi
sub=0 bare=0 errors=0 human=0 mocks=0 repos=0 state="" left=""
while [ $# -gt 0 ]; do
  case "$1" in
    --subagent) sub=1; shift ;;
    --subagents) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; sub="$2"; shift 2 ;;
    --bare) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; bare="$2"; shift 2 ;;
    --errors) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; errors="$2"; shift 2 ;;
    --mockups) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; mocks="$2"; shift 2 ;;
    --human) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; human="$2"; shift 2 ;;
    --in-session-repos) [ $# -ge 2 ] && [[ "$2" =~ ^[1-9][0-9]*$ ]] || usage; repos="$2"; shift 2 ;;
    --state) [ $# -ge 2 ] && [ -n "$2" ] && [ -z "$units$state" ] || usage; state="$2"; shift 2 ;;
    --skipped|--already-done) [ $# -ge 2 ] || usage; left="$left $2"; shift 2 ;;
    *) usage ;;
  esac
done
case "$stage" in triage|refine|implement) ;; *) usage ;; esac
[ "$bare" -eq 0 ] || [ "$stage" = refine ] || usage
[ "$errors" -eq 0 ] || [ "$stage" = refine ] || usage
[ "$human" -eq 0 ] || [ "$stage" = triage ] || usage
[ "$mocks" -eq 0 ] || [ "$stage" = refine ] || usage
[ "$repos" -eq 0 ] || { [ "$stage" = triage ] && [ "$sub" -eq 0 ]; } || usage
[ -z "$state" ] || [ "$stage" = implement ] || usage
[ -z "${left//[ ,]/}" ] || { [ -n "$state" ] && refs_only "$left"; } || usage
small=0 medium=0 big=0
if [ -n "$state" ]; then
  sizes="$(state_sizes "$state" "$left")" || exit 2
  read -r units small medium big <<<"$sizes"
  [ "$units" -ge 1 ] || { echo "implement: no ticket worked yet in the state file, no budget to compare"; exit 0; }
fi
budget_of() { setting "tokenBudgets.$1"; }  # the tokenBudgets setting (defaults 3000, 2000, 650000, 30000)
per="$(budget_of "$stage")"; startup="$(budget_of subagent)"
[ "$per" -ge 1 ] || { echo "optivem: the tokenBudgets.$stage setting must be 1 or more" >&2; exit 2; }
case "$tok" in *[kK]) tok="${tok%[kK]}"; [[ "$tok" =~ ^[0-9]+$ ]] || usage; tok=$((tok * 1000)) ;; esac
[[ "$tok" =~ ^[0-9]+$ ]] && [[ "$units" =~ ^[0-9]+$ ]] && [ "$units" -ge 1 ] || usage
[ $((bare + errors)) -le "$units" ] && [ "$human" -le "$units" ] || usage
bper=0; [ "$bare" -eq 0 ] || bper="$(budget_of bare)"
eper=0 reports=""; [ "$errors" -eq 0 ] || { eper="$(budget_of errorReport)"; reports=", $errors of them error report(s)"; }
hper=0 humans=""; [ "$human" -eq 0 ] || { hper="$(budget_of triageHuman)"; humans=", $human of them human"; }
mper=0 pages=""; [ "$mocks" -eq 0 ] || { mper="$(budget_of mockup)"; pages=", $mocks mockup page(s)"; }
fixed=0; [ "$repos" -le 1 ] || fixed="$(budget_of triagePass)"
nosize=""; sizes_extra=0
if [ "$stage" = implement ]; then
  psmall="$(size_setting implementSmall)" && pbig="$(size_setting implementBig)" || exit 2
  sizes_extra=$((small * (psmall - per) + big * (pbig - per)))
  unsized=$((units - small - medium - big))
  [ "$unsized" -eq 0 ] || nosize=", $unsized with no size, at the medium figure"
fi
budget=$(((units - bare - errors - human) * per + sizes_extra + bare * bper + errors * eper + human * hper + sub * startup + mocks * mper + fixed))
r=$((tok * 10 / budget))
x="$((r / 10)).$((r % 10))x"
if [ "$tok" -gt $((budget * 2)) ]; then v='OVER 2x: file a plugin gap'; rc=1
elif [ "$tok" -gt "$budget" ]; then v='over budget'; rc=0
else v='within budget'; rc=0; fi
printf '%s: ~%dk tokens for %d ticket(s)%s (~%dk per ticket) against a budget of ~%dk, %s: %s\n' \
  "$stage" $((tok / 1000)) "$units" "$humans$reports$pages$nosize" $((tok / units / 1000)) $((budget / 1000)) "$x" "$v"
exit "$rc"
