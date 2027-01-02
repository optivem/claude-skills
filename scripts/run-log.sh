#!/usr/bin/env bash
# The run log of an implement run (optivem/claude-skills#631): one timestamped line per step and sub-step (pull,
# preflight, pipelines, pre-work, each ticket's claim / worker / gate / review / commit / push / close), with
# its duration, its result in one phrase and, where known, its token count. Steps only, never every tool call. The log
# is a file in the run's scratchpad; GitHub keeps it (no copy is kept after the run): the full log as the `## Run log`
# section of the run ticket's body, each ticket's own part as a comment on that ticket.
#
# Usage: run-log.sh --file <log> start <step> [--ticket <owner/repo#N>] [--agent <id>]
#        run-log.sh --file <log> end <step> <result> [<tokens>] [--ticket <owner/repo#N>] [--agent <id>]
#        run-log.sh --file <log> render [--ticket <owner/repo#N>]
#        run-log.sh --file <log> post <run ref>        write the full log as the run ticket's `## Run log` section
#        run-log.sh --file <log> post-ticket <ticket>  comment the ticket's own part on the ticket
#        run-log.sh --file <log> summary [--top <N>]   one FYI line: the total time and the N slowest steps
#        run-log.sh --file <log> tokens [--total <tokens>] [--cost <usd>]   one line: tokens per kind of step
# --file defaults to $OPTIVEM_RUN_LOG. Each line of the file: <epoch> TAB start|end TAB <ticket or -> TAB <step>
# TAB <result> TAB <tokens>[ TAB <agent id>]. An `end` closes the newest open `start` of the same step and ticket; an end with no start
# counts from the line before it.
# An agent step (`end worker`, `work` or `review`) needs --agent (optivem/claude-skills#1168: token-budget.sh --split
# reads the agent's transcript by it): without it nothing is logged, exit 2. `--agent unknown`, for an id that can't be
# known, logs the row with none, and --split names the step. `-` as <tokens> is no count.
# start and end also record which session leads the run (optivem/claude-skills#984): before the row, when
# CLAUDE_CODE_SESSION_ID (a subagent has its leading session's) is not the last one recorded, a line
# <epoch> TAB session TAB - TAB - TAB <session id> TAB. token-budget.sh --split reads that session's transcript; with no
# id in the environment no line is written and --split says so. render and summary skip these lines. render prints markdown: a `## Run log` heading, the total, and a `<details>` table
# `Time (UTC) | Ticket | Step | Took | Result | Tokens` (with --ticket: only that ticket's rows, no Ticket column, its
# heading `Run log for <ticket>`); a step still open shows `running` and no duration. post replaces the section on
# every call (implement posts at each ticket's end and at the hand-back, so a run cut off midway still leaves its log),
# through issue-body.sh --append-section; post-ticket adds one comment (at the ticket's close or deferral).
# summary prints the one-line timing every skill puts in its report's FYI (optivem/claude-skills#644), e.g.
# `Time: 2m 10s; slowest: pipeline-bug check 38s, board read 25s, labels 12s` (the total from the first to the last
# line, then the --top slowest finished steps, default 3, with their ticket in brackets when they have one; steps named
# `sitting` or `apply` are added when not among them).
# The token counts in the log are each agent's context size at its last request, not the tokens it processed
# (optivem/claude-skills#964: the budget uses the processed ones, token-budget.sh).
# tokens sums the logged token counts per kind (optivem/claude-skills#674): `workers` (steps worker, work, inline),
# `review agents` (review), `read-only subagents` (every other step with a count, e.g. `subagent research`), each with
# its agent count. A resumed agent's total already includes its earlier work, so end every agent step with
# --agent <its id>: an agent logged more than once counts once, by its last total (optivem/claude-skills#874; a line
# with no id counts on its own). `start <step> --agent <id>` records that an agent is being continued
# (optivem/claude-skills#963): until its new total is logged, the line names it and leaves its old total out, and the
# orchestrator is `not measured`. `end` warns on stderr (and still logs) when the agent id was logged with a higher
# total before (optivem/claude-skills#968). With --total (the session's total, e.g. claude -p's JSON) the `orchestrator` is the rest, else
# `orchestrator not measured`; --cost adds the session's cost. render prints the same line under the total.
# Tests set RUN_LOG_NOW to an epoch second to fix the clock, RUN_LOG_ISSUE_BODY to stand in for issue-body.sh.
#
# Exit codes: 0 ok, 1 error (no log file to render, a GitHub write failed), 2 bad arguments.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
usage() { sed -n '8,14p' "$0" | sed 's/^# //' >&2; exit 2; }

file="${OPTIVEM_RUN_LOG:-}" ticket="-" top=3 total="" cost="" agent="" args=()
while [ $# -gt 0 ]; do
  case "$1" in
    --top) [ $# -ge 2 ] || usage; top="$2"; shift 2
      case "$top" in ''|*[!0-9]*) echo "run-log: --top must be a number: $top" >&2; exit 2 ;; esac ;;
    --file) [ $# -ge 2 ] || usage; file="$2"; shift 2 ;;
    --ticket) [ $# -ge 2 ] || usage; ticket="$2"; shift 2 ;;
    --agent) [ $# -ge 2 ] && [ -n "$2" ] || usage; agent="$2"; shift 2 ;;
    --total) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+$ ]] || usage; total="$2"; shift 2 ;;
    --cost) [ $# -ge 2 ] && [[ "$2" =~ ^[0-9]+(\.[0-9]+)?$ ]] || usage; cost="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) args+=("$1"); shift ;;
  esac
done
[ ${#args[@]} -gt 0 ] || usage
[ -n "$file" ] || { echo "run-log: no log file (--file or OPTIVEM_RUN_LOG)" >&2; exit 2; }
cmd="${args[0]}"
now() { echo "${RUN_LOG_NOW:-$(date +%s)}"; }
clean() { printf '%s' "$1" | tr '\t\r\n' '   '; }
session_row() {  # <epoch>: the `session` line, when this session is not the last one recorded
  local id="${CLAUDE_CODE_SESSION_ID:-}" last=""
  [ -n "$id" ] || return 0
  if [ -f "$file" ]; then
    last="$(awk -F'\t' '$2 == "session" { s = $5 } END { print s }' "$file" | tr -d '\r')" || { echo "run-log: could not read $file" >&2; exit 1; }
  fi
  [ "$last" = "$(clean "$id")" ] || printf '%s\tsession\t-\t-\t%s\t\n' "$1" "$(clean "$id")" >> "$file"
}

# The tokens-per-kind line (awk over the log): `Tokens by kind: workers 84k (1), review agents 12k (1), ...`.
kinds() {
  awk -F'\t' -v total="$total" -v cost="$cost" '
    function k(n) { return n >= 1000 ? sprintf("%dk", int(n / 1000 + 0.5)) : n "" }
    $7 != "" && ($2 == "start" || $6 !~ /^[0-9]+$/ && ($7 in tot)) {   # continued: its total is out of date
      if (!($7 in stale)) late[++l] = $7
      stale[$7] = $4 ($3 == "-" ? "" : " " $3)
    }
    $2 == "end" && $6 ~ /^[0-9]+$/ {
      c = ($4 == "worker" || $4 == "work" || $4 == "inline") ? "w" : ($4 == "review") ? "r" : "s"
      id = $7 != "" ? $7 : "line " NR   # an agent id: only its last total counts
      kind[id] = c; tot[id] = $6
      delete stale[id]
    }
    END {
      for (i = 1; i <= l; i++) { id = late[i]; if (!(id in stale) || (id in named)) continue
        named[id] = 1; delete tot[id]; old = old (old == "" ? "" : ", ") stale[id] " (" id ")" }
      for (id in tot) { t[kind[id]] += tot[id]; n[kind[id]]++; sum += tot[id] }
      line = "Tokens by kind: workers " k(t["w"] + 0) " (" n["w"] + 0 "), review agents " k(t["r"] + 0) " (" n["r"] + 0 "), read-only subagents " k(t["s"] + 0) " (" n["s"] + 0 ")"
      if (total != "" && old == "") line = line ", orchestrator " k(total > sum ? total - sum : 0) " (the session total " k(total) " minus the agents)"
      else line = line ", orchestrator not measured"
      if (cost != "") line = line "; cost $" cost " for the session"
      if (old != "") line = line "; no new total for a continued agent: " old
      line = line "; each figure is the agent\047s context size at its last request, not the tokens it processed"
      print line
    }' "$file"
}

render() { # <ticket filter or ->
  [ -f "$file" ] || { echo "run-log: no log at $file" >&2; return 1; }
  local kl=""; [ "$1" != "-" ] || kl="$(kinds)"
  awk -F'\t' -v want="$1" -v now="$(now)" -v kindline="$kl" '
    function took(s,   h, m) { if (s < 0) s = 0; h = int(s / 3600); m = int((s % 3600) / 60); s = s % 60
      if (h > 0) return sprintf("%dh %02dm", h, m); if (m > 0) return sprintf("%dm %02ds", m, s); return s "s" }
    function hhmm(t) { t = t % 86400; return sprintf("%02d:%02d", int(t / 3600), int((t % 3600) / 60)) }
    $2 == "session" { next }
    {
      if (want != "-" && $3 != want) { last = $1; next }
      if ($2 == "start") { n++; at[n] = $1; tk[n] = $3; st[n] = $4; done[n] = 0; open[$3 SUBSEP $4] = open[$3 SUBSEP $4] " " n }
      else if ($2 == "end") {
        k = $3 SUBSEP $4; i = 0
        if (open[k] != "") { c = split(open[k], ids, " "); i = ids[c]; sub(/ [0-9]+$/, "", open[k]) }
        else { n++; i = n; at[i] = (last != "" ? last : $1); tk[i] = $3; st[i] = $4 }
        done[i] = 1; dur[i] = $1 - at[i]; res[i] = $5; tok[i] = $6
      }
      last = $1
      if (first == "" || $1 < first) first = $1
      if ($1 > end) end = $1
    }
    END {
      if (n == 0) { print (want == "-" ? "## Run log" : "Run log for " want); print ""; print "No steps logged."; exit }
      running = 0; for (i = 1; i <= n; i++) if (!done[i]) running++
      print (want == "-" ? "## Run log" : "Run log for " want); print ""
      line = n " steps, " took(end - first) " from the first to the last line"
      if (running) line = line ", " running " still running"
      print line; print ""
      if (want == "-") { print kindline; print "" }
      print "<details><summary>Steps</summary>"; print ""
      if (want == "-") { print "| Time (UTC) | Ticket | Step | Took | Result | Tokens |"; print "|---|---|---|---|---|---|" }
      else { print "| Time (UTC) | Step | Took | Result | Tokens |"; print "|---|---|---|---|---|" }
      for (i = 1; i <= n; i++) {
        d = done[i] ? took(dur[i]) : "running"; r = done[i] ? res[i] : ""; t = done[i] ? tok[i] : ""
        if (want == "-") printf "| %s | %s | %s | %s | %s | %s |\n", hhmm(at[i]), (tk[i] == "-" ? "" : tk[i]), st[i], d, r, t
        else printf "| %s | %s | %s | %s | %s |\n", hhmm(at[i]), st[i], d, r, t
      }
      print ""; print "</details>"
    }' "$file"
}

summary() {
  [ -f "$file" ] || { echo "run-log: no log at $file" >&2; return 1; }
  awk -F'\t' -v top="$top" '
    function took(s,   h, m) { if (s < 0) s = 0; h = int(s / 3600); m = int((s % 3600) / 60); s = s % 60
      if (h > 0) return sprintf("%dh %02dm", h, m); if (m > 0) return sprintf("%dm %02ds", m, s); return s "s" }
    $2 == "session" { next }
    {
      if ($2 == "start") { n++; at[n] = $1; open[$3 SUBSEP $4] = open[$3 SUBSEP $4] " " n }
      else if ($2 == "end") {
        k = $3 SUBSEP $4; i = 0
        if (open[k] != "") { c = split(open[k], ids, " "); i = ids[c]; sub(/ [0-9]+$/, "", open[k]) }
        else { n++; i = n; at[i] = (last != "" ? last : $1) }
        fin++; name[fin] = $4 ($3 == "-" ? "" : " (" $3 ")"); dur[fin] = $1 - at[i]
      }
      last = $1
      if (first == "" || $1 < first) first = $1
      if ($1 > end) end = $1
    }
    END {
      if (first == "") { print "Time: no steps logged"; exit }
      line = "Time: " took(end - first)
      for (j = 1; j <= top && j <= fin; j++) {
        b = 0; for (i = 1; i <= fin; i++) if (!used[i] && (b == 0 || dur[i] > dur[b])) b = i
        used[b] = 1; line = line (j == 1 ? "; slowest: " : ", ") name[b] " " took(dur[b])
      }
      # Refine: the sitting and the apply step are always named (optivem/claude-skills#1138).
      for (i = 1; i <= fin; i++) if (!used[i] && (name[i] == "sitting" || name[i] == "apply")) line = line "; " name[i] " " took(dur[i])
      print line
    }' "$file"
}

case "$cmd" in
  start)
    [ ${#args[@]} -eq 2 ] || usage
    [ "$agent" != unknown ] || agent=""
    mkdir -p "$(dirname "$file")"
    at="$(now)"; session_row "$at"
    printf '%s\tstart\t%s\t%s\t\t%s\n' "$at" "$(clean "$ticket")" "$(clean "${args[1]}")" "${agent:+$'\t'$(clean "$agent")}" >> "$file" ;;
  end)
    [ ${#args[@]} -ge 3 ] && [ ${#args[@]} -le 4 ] || usage
    tokens="${args[3]:-}"; [ "$tokens" != - ] || tokens=""
    case "${args[1]}" in worker|work|review)
      [ -n "$agent" ] || { echo "run-log: nothing logged: end ${args[1]} needs --agent <the agent's id>, or --agent unknown when it can't be known" >&2; exit 2; } ;;
    esac
    [ "$agent" != unknown ] || agent=""
    case "$tokens" in ''|*[!0-9]*) [ -z "$tokens" ] || { echo "run-log: tokens must be a number: $tokens" >&2; exit 2; } ;; esac
    mkdir -p "$(dirname "$file")"
    if [ -n "$agent" ] && [ -n "$tokens" ] && [ -f "$file" ]; then
      most="$(AGENT="$(clean "$agent")" awk -F'\t' '$2 == "end" && $7 == ENVIRON["AGENT"] && $6 + 0 > m { m = $6 + 0 } END { print m + 0 }' "$file")" \
        || { echo "run-log: could not read $file" >&2; exit 1; }
      [ "$most" -le "$tokens" ] || echo "run-log: warning: agent $agent was logged with $most before, now $tokens (lower): the figure is its context size, which can shrink; log its highest total" >&2
    fi
    at="$(now)"; session_row "$at"
    printf '%s\tend\t%s\t%s\t%s\t%s%s\n' "$at" "$(clean "$ticket")" "$(clean "${args[1]}")" "$(clean "${args[2]}")" "$tokens" \
      "${agent:+$'\t'$(clean "$agent")}" >> "$file" ;;
  render)
    [ ${#args[@]} -eq 1 ] || usage
    render "$ticket" ;;
  post)
    [ ${#args[@]} -eq 2 ] || usage
    sec="$(mktemp)"; trap 'rm -f "$sec"' EXIT
    render - > "$sec" || exit 1
    bash "${RUN_LOG_ISSUE_BODY:-$here/issue-body.sh}" "${args[1]}" --append-section "$sec" >/dev/null || { echo "run-log: could not write the run log to ${args[1]}" >&2; exit 1; }
    echo "posted: ${args[1]}" ;;
  post-ticket)
    [ ${#args[@]} -eq 2 ] || usage
    ref="${args[1]}"; repo="${ref%#*}" num="${ref##*#}"
    case "$ref" in */*#*) ;; *) echo "run-log: ticket must be owner/repo#N: $ref" >&2; exit 2 ;; esac
    body="$(render "$ref")" || exit 1
    ( . "$here/lib.sh"; . "$here/public-text.sh"; gh_time_limit; check_public_text "$repo" . comment "$body" ) || exit 1
    OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"
    gh_t api "repos/$repo/issues/$num/comments" -f "body=$body" >/dev/null || { echo "run-log: could not comment on $ref" >&2; exit 1; }
    echo "posted: $ref" ;;
  summary)
    [ ${#args[@]} -eq 1 ] || usage
    summary ;;
  tokens)
    [ ${#args[@]} -eq 1 ] || usage
    [ -f "$file" ] || { echo "run-log: no log at $file" >&2; exit 1; }
    kinds ;;
  *) usage ;;
esac
