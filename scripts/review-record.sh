#!/usr/bin/env bash
# The review of a ticket as evidence triage can reuse (optivem/claude-skills#946). implement's review already checked every
# Done-when line against the code; its comment on the ticket records each line with its evidence and the reviewed commits, so
# a later triage closes the ticket from that record instead of reading the code again.
#
# Usage: review-record.sh save (--agent <id> | --handback <file>) --results <dir> <owner/repo#N>...
#          the reviewer's hand-back (agents/reviewer.md → Return) becomes one review file per named ticket,
#          <dir>/<owner>-<repo>-<N>.review.md, printed `saved <ref>: <I> important, <M> minor, <file>` (optivem/claude-skills#956).
#          Free text around the reviews is left out. It exits 1, naming the ticket and the line, and leaves no review file of
#          the named tickets, when a review does not parse, counts other findings than it lists, or a named ticket has none.
#          `one per line below it:` copied onto the `Findings:` line is left out when findings follow (optivem/claude-skills#1061).
#          --agent (optivem/claude-skills#1011): the hand-back is read from the reviewer's own transcript, agent-<id>.jsonl under
#          $OPTIVEM_TRANSCRIPTS, else ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects: its newest SubagentHandback message, or a
#          later review it returned as text. This session's ($CLAUDE_CODE_SESSION_ID) is looked up first, then every
#          session's; finding it and reading it each stop after $OPTIVEM_TRANSCRIPT_TIMEOUT seconds (default 60), exit 1
#          naming --handback (optivem/claude-skills#1107). It exits 1 when there is no single transcript, it holds no review, or the reviewer
#          was asked again since its last one. --handback: the returned text, written as it came to a file, for those cases.
#          <review file without .md>.seen keeps the commits the reviewers were given (optivem/claude-skills#1039): read with
#          --agent from their briefs and commands; `unknown` with --handback
#        review-record.sh write -C <clone> <owner/repo#N> --review <review file> --commits "<sha>..." --out <comment file>
#          make the comment to post on the ticket from the saved review (agents/reviewer.md → Return). --commits: every commit
#          of the ticket, fixes included. One no reviewer was given (.seen) is named as not reviewed, in the comment and as
#          `not reviewed <sha7>`. With the reviewed commits not known (no .seen, --handback, an uncommitted change reviewed)
#          every one counts as reviewed, said on stderr. Prints `recorded <ref>: <K> of <T> Done-when lines met` and one
#          `open <line> | <why>` per line triage will still have to check, e.g. a line the review did not copy word for word
#        review-record.sh check -C <clone> --list <open-list --body file> [--only "<N>..."]
#          for each ticket of the list that a commit on origin's default branch names (commit-map.sh, which fetches):
#            reviewed #<N> <sha7>[,<sha7>...] <K>/<T>    the newest record covers every commit naming the ticket; then per
#                                                        Done-when line of the ticket's body as it is now
#            met #<N> <line> | evidence: <evidence>      shown met by the review: no code read
#            open #<N> <line> | <why>                    not in the record, not met, or no evidence: check it in the code
#            unreviewed #<N> <why>                       no usable record: check every line in the code
#            finding #<N> <file>:<line> <what> - <why>   per important finding of that record, behind its `unreviewed` line
#          A ticket no commit names, or opened by an outside account, gets no line.
# A record is used only when it stands in a comment of the repo's own people (comments.sh: OWNER, MEMBER, COLLABORATOR), names
# this ticket, has no important finding left, and covers every commit naming the ticket: a later commit (a fix, a revert) or
# one the review never saw means `unreviewed`. A commit is recognised by its SHA or, since the pull before a push may rebase it,
# by its patch id (the same change). The newest record counts, never an older one behind it. In doubt it is `unreviewed`: a failed
# fetch (every ticket, exit 1), a Done when stated outside its section, a line found not met that the Done when does not have.
# Only commits in the ticket's own repo (the clone) are looked at, so a ticket whose body names another repo (`owner/repo#N` or a
# github.com URL) is `unreviewed`; one that names it any other way (a bare repo name) is not recognised.
#
# Exit codes: 0 ok, 1 failure (save: see above; write: a review that does not parse, or a ticket without a Done when; check: origin or a ticket's
# comments could not be read, the lines say so, the others hold), 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '6,34p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

cmd="${1:-}"; [ $# -eq 0 ] || shift
case "$cmd" in save|write|check) ;; *) usage ;; esac
dir="" ref="" review="" commits="" out="" list="" only="" handback="" agent="" results="" refs=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --handback) [ -n "${2:-}" ] || usage; handback="$2"; shift 2 ;;
    --agent) [ -n "${2:-}" ] || usage; agent="$2"; shift 2 ;;
    --results) [ -n "${2:-}" ] || usage; results="$2"; shift 2 ;;
    --review) [ -n "${2:-}" ] || usage; review="$2"; shift 2 ;;
    --commits) [ -n "${2:-}" ] || usage; commits="$2"; shift 2 ;;
    --out) [ -n "${2:-}" ] || usage; out="$2"; shift 2 ;;
    --list) [ -n "${2:-}" ] || usage; list="$2"; shift 2 ;;
    --only) [ $# -ge 2 ] || usage; only=" $(tr ',#' '  ' <<<"$2") "; shift 2 ;;
    -*) usage ;;
    *) [ -n "$1" ] || usage; refs+=("$1"); ref="$1"; shift ;;
  esac
done
if [ "$cmd" = save ]; then
  [ -n "$handback$agent" ] && { [ -z "$handback" ] || [ -z "$agent" ]; } && [ -n "$results" ] && [ ${#refs[@]} -gt 0 ] && [ -z "$dir$review$commits$out$list$only" ] || usage
else
  [ -n "$dir" ] && [ -z "$handback$agent$results" ] && [ ${#refs[@]} -le 1 ] || usage
fi
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" "$errf"' EXIT

# The patch id of a commit (empty: no change of its own, e.g. a merge).
patch_of() { git -C "$dir" diff-tree -p --root --no-color "$1" | git patch-id --stable | cut -d' ' -f1 | tr -d '\r'; }

# stdin: an issue body; prints its Done-when lines, one per line: bullets and checkboxes stripped, a wrapped line joined. A
# section is a `##` heading, up to the next heading of its level or higher, or a bold `**Done when**` line (text on it counts), up
# to the next heading or a bold label of a known section; there may be several. Nothing in one is dropped: an unusual line comes
# out as a line, so the worst case is one more line to check. The one exception (optivem/claude-skills#951): after bullets, a
# separate paragraph that only names related tickets (an optional "Related:", "See also:" or "Povezano:" and refs), and
# (optivem/claude-skills#1039) an unindented paragraph behind the criteria that starts with a ticket label (`Touches:`,
# `Skill:`, `Layer:`, `Source:`, ...), up to the next blank line or bullet. Exit 3: a line outside every section also starts with "Done when" or
# "Acceptance criteria", so criteria may be missing here.
done_when() {
  tr -d '\r' | awk '
    function put(t) { gsub(/[ \t]+/, " ", t); sub(/^ /, "", t); sub(/ $/, "", t); if (t != "") { print t; had = 1 } }
    function only_related(t) {
      gsub(/[*_]/, "", t); sub(/^[ \t]+/, "", t)
      sub(/^((R|r)elated( (tickets|issues))?|(S|s)ee also|(P|p)ovezano|(П|п)овезано)[ \t]*:[ \t]*/, "", t)
      if (!gsub(/(https:\/\/github\.com\/[A-Za-z0-9_.\/-]+\/(issues|pull)\/|([A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+)?#)[0-9]+/, " ", t)) return 0
      gsub(/[ \t,;.]+/, " ", t); gsub(/ (and|i|и) /, " ", t)
      return t ~ /^ *$/
    }
    function flush() { if (!(para && only_related(cur))) put(cur); cur = ""; para = 0 }
    function sub_end() { flush(); if (pend != "" && !had) put(pend); pend = "" }
    # what stands behind "done when" on its own line; a bare colon or a (note) is no criterion
    function rest_of(t) { sub(/^[ \t]*:?[ \t]*/, "", t); return t ~ /^(\([^)]*\))?[ \t]*:?[ \t]*$/ ? "" : t }
    { s = $0; sub(/^ ? ? ?/, "", s); l = tolower(s) }
    /^[ \t]*```/ { fence = !fence; if (on) cur = cur " " $0; next }
    fence && on { cur = cur " " $0; next }
    !fence && l ~ /^##+[ \t]*done when/ {
      sub_end(); match(s, /^#+/); lvl = RLENGTH; on = 1; bold = 0; bullets = blank = 0
      put(rest_of(substr(s, index(l, "done when") + 9))); next
    }
    !fence && l ~ /^\*\*[ \t]*done when[^*]*\*\*/ {
      sub_end(); on = 1; bold = 1; bullets = blank = 0; e = index(substr(s, 3), "**") + 2
      put(rest_of(substr(s, index(l, "done when") + 9, e - index(l, "done when") - 9)))
      cur = rest_of(substr(s, e + 2)); next
    }
    on && s ~ /^#+[ \t]/ {
      sub_end(); match(s, /^#+/)
      if (bold || RLENGTH <= lvl) on = 0; else { pend = s; sub(/^#+[ \t]+/, "", pend); had = 0; next }
    }
    on && bold && l ~ /^\*\*(why|what happens|steps|open questions|decisions|touches|design|diagnosis|source|related)[ \t]*:?[ \t]*\*\*/ { sub_end(); on = 0 }
    !on {
      sub(/^[ \t>*_#-]*([0-9]+[.)][ \t]*)?(\[[ x]\])?[ \t*_]*/, "", l)
      if (l ~ /^(done[ -]when|acceptance criteria)/) doubt = 1
      next
    }
    s ~ /^[ \t]*$/ { flush(); blank = 1; meta = 0; next }
    (bullets || (blank && (had || cur != ""))) && $0 ~ /^(\*\*)?(Touches|Skill|Plugin version|Fallback( taken)?|Layer|Source|Not before|Blocked by|Missed check)(\*\*)?[ \t]*:/ { flush(); meta = 1; next }
    {
      t = $0
      if (meta && t !~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/) next
      meta = 0
      if (t ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/) { flush(); bullets = 1; sub(/^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/, "", t); sub(/^\[[ xX]\][ \t]*/, "", t) }
      else {
        if (t ~ /^[ \t]*\*\*/) flush()
        if (blank && bullets && cur == "") para = 1
      }
      blank = 0
      cur = cur " " t
    }
    END { sub_end(); if (doubt) exit 3 }'
}

# compare <body lines file> <record or review file>: `met <line> | evidence: <e>` or `open <line> | <why>` per body line, and
# `stray <verdict>: <line>` per line the review found not met (or could not tell) that is none of them. A line with two verdicts
# keeps the worse one.
compare() {
  tr -d '\r' <"$2" | awk -v linesf="$1" '
    function norm(s) { gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    match($0, /^[ \t]*- (met|not met|can.t tell): /) {
      v = $0; sub(/^[ \t]*- /, "", v); sub(/: .*/, "", v)
      t = substr($0, RLENGTH + 1); e = ""; p = 0
      while ((i = index(substr(t, p + 1), " | evidence:")) > 0) p += i
      if (p) { e = norm(substr(t, p + 12)); t = substr(t, 1, p - 1) }
      t = norm(t); sub(/^\[[ xX]\] /, "", t)
      if ((t in verdict) && verdict[t] != "met") next
      verdict[t] = v; ev[t] = e
    }
    END {
      while ((getline l < linesf) > 0) {
        body[l] = 1
        if (!(l in verdict)) print "open " l " | not in the review"
        else if (verdict[l] != "met") print "open " l " | the review says " verdict[l] (ev[l] == "" ? "" : ": " ev[l])
        else if (ev[l] == "" || tolower(ev[l]) ~ /^(none|-|n\/a)$/) print "open " l " | the review gives no evidence"
        else print "met " l " | evidence: " ev[l]
      }
      for (t in verdict) if (verdict[t] != "met" && !(t in body)) print "stray " verdict[t] ": " t
    }'
}

if [ "$cmd" = save ]; then
  for r in "${refs[@]}"; do
    [[ "$r" =~ ^[^/[:space:]]+/[^#[:space:]]+#[0-9]+$ ]] || { echo "optivem: '$r' is not an issue ref (owner/repo#N)" >&2; exit 2; }
  done
  [[ "$agent" =~ ^[A-Za-z0-9_-]*$ ]] || { echo "optivem: '$agent' is not an agent id" >&2; exit 2; }
  [ -n "$agent" ] || [ -r "$handback" ] \
    || die "cannot read the hand-back $handback: use --agent <agent id> (the reviewer's) instead, or write the text the reviewer returned, as it came, to that file"
  mkdir -p "$results" || die "could not create $results"
  # An earlier review of these tickets must not pass for this one when this one fails.
  files=()
  for r in "${refs[@]}"; do f="${r//[\/#]/-}.review.md"; files+=("$f"); rm -f "$results/$f" || die "could not remove $results/$f"; done
  mkdir "$tmp/save" || die "could not create $tmp/save"
  if [ -n "$agent" ]; then
    other="write the text the reviewer returned, as it came, to a file and pass --handback <file>"
    command -v jq >/dev/null 2>&1 || die "jq is needed to read the reviewer's transcript: $other"
    logs="${OPTIVEM_TRANSCRIPTS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"
    secs="${OPTIVEM_TRANSCRIPT_TIMEOUT:-60}"
    [[ "$secs" =~ ^[1-9][0-9]*$ ]] || die "OPTIVEM_TRANSCRIPT_TIMEOUT is not a number of seconds: $secs"
    bounded() { if command -v timeout >/dev/null 2>&1; then timeout -k 5 "$secs" "$@"; else "$@"; fi; }
    # This session's folder first: the reviewer is its agent, and a computer keeps hundreds of other sessions.
    transcripts=() session="${CLAUDE_CODE_SESSION_ID:-}"
    if [[ "$session" =~ ^[A-Za-z0-9-]+$ ]]; then
      shopt -s nullglob; transcripts=("$logs"/*/"$session"/subagents/agent-"$agent".jsonl); shopt -u nullglob
    fi
    if [ ${#transcripts[@]} -eq 0 ]; then
      bounded bash -c 'shopt -s nullglob; for f in "$1"/*/*/subagents/agent-"$2".jsonl; do printf "%s\n" "$f"; done' _ "$logs" "$agent" >"$tmp/found"; frc=$?
      [ "$frc" -ne 124 ] || die "the transcript of agent $agent was not found within ${secs}s under $logs: $other"
      [ "$frc" -eq 0 ] || die "could not search $logs for the transcript of agent $agent: $other"
      while IFS= read -r f; do transcripts+=("$f"); done <"$tmp/found"
    fi
    [ ${#transcripts[@]} -gt 0 ] || die "no transcript of agent $agent under $logs: $other"
    [ ${#transcripts[@]} -eq 1 ] || die "${#transcripts[@]} transcripts of agent $agent under $logs, so the newest review is not known: $other"
    handback="$tmp/handback"
    # The text is data: jq copies it out, nothing evaluates it. A review line is what the save below looks for.
    bounded jq -nRr 'reduce (inputs | fromjson? | objects) as $o ({text: null, asked: false};
        if $o.type == "assistant" then reduce ($o.message.content | arrays | .[] | objects) as $b (.;
          if $b.type == "tool_use" and $b.name == "SubagentHandback" then {text: ($b.input.message // ""), asked: false}
          elif $b.type == "text" and ($b.text | test("(^|\\n)[ \\t#>*`_-]*[^ /\\n]+/[^ #\\n]+#[0-9]+[*`]* review: [0-9]+ important"))
          then {text: $b.text, asked: false} else . end)
        elif $o.type == "user" and $o.origin.kind? == "coordinator" then .asked = true else . end)
      | if .text == null then "none" elif .asked then "asked" else "ok\n" + .text end' "${transcripts[0]}" >"$tmp/said" \
      || { rc=$?; die "could not read ${transcripts[0]} (within ${secs}s): $other"; }
    case "$(head -n1 "$tmp/said" | tr -d '\r')" in
      ok) sed '1d' "$tmp/said" >"$handback" || die "could not write $handback" ;;
      asked) die "agent $agent was asked again and has not returned a review since: wait for it, or $other" ;;
      *) die "no review in the transcript of agent $agent (no SubagentHandback, no review text): $other" ;;
    esac
    # The commits the reviewer was given: named in its briefs and in the commands it ran, never in what they printed
    # (a `git log` shows commits nobody reviewed). `uncommitted`: its first brief had it read a change not committed yet.
    bounded jq -nRr '
      def sha: "[0-9a-f]{7,40}(?:[~^][0-9]*)*";
      def pair: "\\b(?:(" + sha + ")\\.\\.\\.?(" + sha + ")|([0-9a-f]{7,40}(?:[~^][0-9]*)+) +(" + sha + ")|diff(?: +-[^ ]+)* +([0-9a-f]{7,40}) +([0-9a-f]{7,40})\\b)";
      [inputs | fromjson? | objects
        | if .type == "user" then {brief: (.message.content | if type == "string" then . else (arrays | .[] | objects | select(.type == "text") | .text) end)}
          elif .type == "assistant" then {cmd: (.message.content | arrays | .[] | objects | select(.type == "tool_use" and .name == "Bash") | .input.command // empty)}
          else empty end]
      | (([.[] | .brief // empty][0] // "") | if test("diff(?: +(?:--cached|--staged))* +-- |diff +(?:--cached|--staged)") then "uncommitted" else empty end),
        (.[] | (.brief // .cmd)
          | (match(pair; "g") | [.captures[] | .string | select(. != null)] | "range " + join(" ")),
            (gsub(pair; " ") | match("\\b[0-9a-f]{7,40}\\b(?![~^])"; "g") | "sha " + .string))' "${transcripts[0]}" >"$tmp/seen" \
      || { rc=$?; die "could not read the commits of ${transcripts[0]} (within ${secs}s): $other"; }
  else
    echo unknown >"$tmp/seen"
  fi
  tr -d '\r' <"$handback" | awk -v refs="${refs[*]}" -v outdir="$tmp/save" '
    function fail(line, who, why) { printf "line %d: %s%s\n", line, (who == "" ? "" : who ": "), why; bad = 1; exit 1 }
    # a finding as write reads it: indented, bulleted, bold or capitalised is still one
    function finding(x,   w) {
      sub(/^[ \t]*([-*+][ \t]+)?/, "", x); w = x; sub(/[ \t].*/, "", w); gsub(/[*_:]/, "", w); w = tolower(w)
      if (w != "important" && w != "minor") return ""
      sub(/^[^ \t]+[ \t]*/, "", x); return w " " x
    }
    function close_block(   f, file) {
      if (cur == "") return
      if (state == "head" || state == "done") fail(at, cur, "the review has no Done when: and Findings: lines: ask the reviewer for it in the format of agents/reviewer.md (Return)")
      if (state == "find" && !ni && !nm) fail(at, cur, "the review has an empty Findings: write none or the findings")
      if (told >= 0 && told != ni + nm) fail(at, cur, "the Findings: line says " told " findings, but " (ni + nm) " are listed under it")
      if (ni != wi || nm != wm) fail(at, cur, "the review line counts " wi " important, " wm " minor, but " ni " important, " nm " minor are listed under Findings:")
      file = outdir "/" name[tolower(cur)]
      printf "%s\nDone when:\n%sFindings:%s\n", head, verdicts, (ni + nm ? "\n" substr(list, 1, length(list) - 1) : " none") > file
      close(file)
      saved[tolower(cur)] = sprintf("%d important, %d minor", ni, nm)
      cur = ""
    }
    function take(x,   f, l) {
      l = tolower(x)
      if (x ~ /^[ \t]*$/) return
      f = finding(x)
      if (state == "find") {
        if (!ni && !nm && !lead && l ~ /^[ \t]*none[.]?[ \t]*$/) { state = "after"; return }
        if (f ~ /^(important|minor) [^ \t]/) {
          if (l ~ /[;|,][ \t]*[*_]*(important|minor)[*_:]* [^ \t]+:[0-9]/) fail(NR, cur, "two findings on one line: " x)
          if (f ~ /^important /) ni++; else nm++
          list = list x "\n"; return
        }
        if (!ni && !nm) fail(NR, cur, "not none and not a finding (important|minor <file>:<line> <what> - <why>): " x)
        state = "after"; return
      }
      if (f ~ /^(important|minor) [^ \t]+:[0-9]/) fail(NR, cur, "a finding behind the end of the findings list: " x)
    }
    BEGIN { n = split(refs, want, " "); for (i = 1; i <= n; i++) { name[tolower(want[i])] = want[i] ".review.md"; gsub(/[\/#]/, "-", name[tolower(want[i])]) } }
    {
      h = $0; sub(/^[ \t#>*`_-]+/, "", h); gsub(/[*`]/, "", h)
      if (h ~ /^[^ \/]+\/[^ #]+#[0-9]+ review:/) {
        r = h; sub(/ .*/, "", r)
        close_block()
        if (h !~ /^[^ ]+ review: [0-9]+ important, [0-9]+ minor/) fail(NR, r, "the review line is not <ref> review: <I> important, <M> minor, <file>")
        if (!(tolower(r) in name)) fail(NR, r, "a review for a ticket that was not named")
        if (tolower(r) in saved) fail(NR, r, "a second review of the same ticket")
        split(h, p, " "); wi = p[3] + 0; wm = p[5] + 0
        cur = r; at = NR; head = h; state = "head"; verdicts = list = ""; ni = nm = lead = 0; told = -1
        next
      }
      if (state == "" || state == "after") {
        if ($0 ~ /^Done when:[ \t]*$/) fail(NR, cur, "a Done when: with no <ref> review: line above it")
        if (state == "after") take($0)
        next
      }
      if (state == "head") {
        if ($0 ~ /^Done when:[ \t]*$/) state = "done"
        else if ($0 ~ /^Findings:/) fail(NR, cur, "Findings: with no Done when: above it")
        next
      }
      if (state == "done") {
        if ($0 ~ /^Findings:/) {
          if (verdicts == "") fail(NR, cur, "no Done-when lines between Done when: and Findings:")
          state = "find"; x = $0; sub(/^Findings:/, "", x)
          # The words of the format itself, copied by a reviewer, with or without a count (optivem/claude-skills#1061).
          if (x ~ /^[ \t]*([0-9]+,[ \t]*)?one per line below( it)?[ \t]*:?[ \t]*$/) { lead = 1; if (x ~ /[0-9]/) told = x + 0 }
          else take(x)
        } else if ($0 ~ /^[ \t]*- (met|not met|can.t tell): /) verdicts = verdicts $0 "\n"
        else if ($0 !~ /^[ \t]*$/) fail(NR, cur, "not a Done-when line (- met|not met|can\047t tell: <line> | evidence: <evidence>): " $0)
        next
      }
      take($0)
    }
    END {
      if (bad) exit 1
      close_block()
      if (bad) exit 1
      for (i = 1; i <= n; i++) if (!(tolower(want[i]) in saved)) fail(NR, want[i], "no review in the hand-back: ask the reviewer for it")
      for (i = 1; i <= n; i++) print "saved " want[i] ": " saved[tolower(want[i])]
    }' >"$tmp/saved" || { [ -z "$agent" ] || handback="the hand-back of agent $agent,"; die "$handback $(tail -n1 "$tmp/saved")"; }
  i=0
  while IFS= read -r line; do
    mv "$tmp/save/${files[$i]}" "$results/${files[$i]}" || die "could not write $results/${files[$i]}"
    # Added to what earlier reviews saw: a fresh re-reviewer of a fix gets only the fix.
    seen="$results/${files[$i]%.md}.seen"
    { cat "$seen" 2>/dev/null; tr -d '\r' <"$tmp/seen"; } | sort -u >"$tmp/seen.all" && cp "$tmp/seen.all" "$seen" || die "could not write $seen"
    echo "$line, $results/${files[$i]}"; i=$((i + 1))
  done <"$tmp/saved"
  exit 0
fi

if [ "$cmd" = write ]; then
  [ -n "$ref" ] && [ -n "$review" ] && [ -n "$commits" ] && [ -n "$out" ] && [ -z "$list$only" ] || usage
  [[ "$ref" =~ ^[^/[:space:]]+/[^#[:space:]]+#[0-9]+$ ]] || { echo "optivem: '$ref' is not an issue ref (owner/repo#N)" >&2; exit 2; }
  [ -r "$review" ] || die "cannot read the review $review"
  # Every line of the review must parse: one that does not could be an unmet line or an important finding (never recorded as none).
  tr -d '\r' <"$review" >"$tmp/review"
  ask="ask the reviewer for the format of agents/reviewer.md (Return)"
  [ "$(grep -c '^Done when:[[:space:]]*$' "$tmp/review")" -eq 1 ] && [ "$(grep -c '^Findings:' "$tmp/review")" -eq 1 ] \
    || die "$review needs one 'Done when:' line and one 'Findings:' line behind it: $ask"
  sed -n '/^Done when:/,/^Findings:/p' "$tmp/review" | sed '1d;$d' | grep '[^[:space:]]' >"$tmp/verdicts" || true
  sed -n '/^Findings:/,$p' "$tmp/review" | sed '1s/^Findings://' | grep '[^[:space:]]' >"$tmp/text" || true
  [ -s "$tmp/verdicts" ] || die "$review has no Done-when lines between 'Done when:' and 'Findings:': $ask"
  bad="$(grep -vE "^[[:space:]]*- (met|not met|can.t tell): " "$tmp/verdicts" | head -n1)"
  [ -z "$bad" ] || die "$review has a Done-when line that is not '- met|not met|can't tell: <line> | evidence: <evidence>': $bad; $ask"
  : >"$tmp/findings"
  if ! { [ "$(wc -l <"$tmp/text")" -eq 1 ] && grep -qiE '^[[:space:]]*none[.]?[[:space:]]*$' "$tmp/text"; }; then
    [ -s "$tmp/text" ] || die "$review has an empty Findings: write 'none' or the findings; $ask"
    # indented, bulleted, bold or capitalised: still a finding
    awk '{ sub(/^[ \t]*([-*+][ \t]+)?/, ""); w = $1; gsub(/[*_:]/, "", w); w = tolower(w)
      if (w == "important" || w == "minor") { sub(/^[^ \t]+[ \t]*/, ""); $0 = w " " $0 } print }' "$tmp/text" >"$tmp/findings"
    bad="$({ grep -vE '^(important|minor) [^[:space:]]' "$tmp/findings"; grep -iE '[;|,][[:space:]]*[*_]*(important|minor)[*_:]* [^[:space:]]+:[0-9]' "$tmp/findings"; } | head -n1)"
    [ -z "$bad" ] || die "$review has a finding that is not 'important|minor <file>:<line> <what> - <why>', one per line: $bad; $ask"
  fi
  imp="$(grep -c '^important ' "$tmp/findings")"; min="$(grep -c '^minor ' "$tmp/findings")"
  said="$(sed -nE 's/^.* review: ([0-9]+) important.*$/\1/p' "$tmp/review" | head -n1)"
  [ -z "$said" ] || [ "$said" -eq "$imp" ] || die "$review counts $said important findings in its first line but lists $imp: correct the one that is wrong"
  # The commits the reviewers were given; empty: not known, every --commits one counts.
  seen="${review%.md}.seen" known="$tmp/known"; : >"$known"
  if [ ! -f "$seen" ]; then why="no $seen"
  elif why="$(grep -xE 'unknown|uncommitted' "$seen" | head -n1)"; [ -n "$why" ]; then
    case "$why" in unknown) why="a review was saved with --handback" ;; *) why="an uncommitted change was reviewed" ;; esac
  else
    while read -r kind a b; do
      if [ "$kind" = range ]; then git -C "$dir" rev-list "${a%$'\r'}..${b%$'\r'}" 2>/dev/null   # words that are no commit are skipped
      else git -C "$dir" rev-parse -q --verify "${a%$'\r'}^{commit}" 2>/dev/null; fi
    done <"$seen" | tr -d '\r' | sort -u >"$known"
    [ -s "$known" ] || why="$seen names no commit of $dir"
  fi
  [ -z "$why" ] || echo "optivem: which commits were reviewed is not known ($why): every one of --commits is listed as reviewed" >&2
  ids="" shorts="" unseen="" pids=""
  for c in ${commits//,/ }; do
    sha="$(git -C "$dir" rev-parse -q --verify "$c^{commit}" | tr -d '\r')" || die "no commit $c in $dir"
    pid="$(patch_of "$sha")" || die "could not read the change of $c"
    [ -n "$pid" ] || die "$c has no change of its own (a merge or an empty commit): name the ticket's own commits"
    if [ -z "$why" ] && ! grep -qx "$sha" "$known"; then
      # Rebased or picked since the review: the same change under another SHA.
      [ -n "$pids" ] || pids="$(while read -r k; do patch_of "$k"; done <"$known")"
      grep -qx "$pid" <<<"$pids" || { unseen+="${unseen:+, }${sha:0:7}"; continue; }
    fi
    ids+="${ids:+,}$sha:$pid" shorts+="${shorts:+, }${sha:0:7}"
  done
  body="$(ghs api "repos/${ref%%#*}/issues/${ref##*#}" --jq '.body // ""')" || die "could not read $ref"
  done_when <<<"$body" >"$tmp/lines"; drc=$?
  [ "$drc" -eq 0 ] || [ "$drc" -eq 3 ] || die "could not read the Done when of $ref"
  [ -s "$tmp/lines" ] || die "$ref has no Done when section, so there is nothing to record: post the plain review summary instead (implement/review.md)"
  compare "$tmp/lines" "$tmp/verdicts" >"$tmp/cmp" || die "could not compare the review with the Done when"
  {
    echo "<!-- optivem-review ref=$ref important=$imp commits=$ids -->"
    echo "Review: $imp important, $min minor. Reviewed: ${shorts:-none}${unseen:+. Not reviewed: $unseen}"
    grep '^important ' "$tmp/findings" || true
    echo; echo "Done when:"
    sed 's/^[[:space:]]*//' "$tmp/verdicts"
  } >"$out" || die "could not write $out"
  echo "recorded $ref: $(grep -c '^met ' "$tmp/cmp") of $(wc -l <"$tmp/lines" | tr -d ' ') Done-when lines met"
  grep '^open ' "$tmp/cmp" || true
  [ -z "$unseen" ] || for c in ${unseen//,/ }; do echo "not reviewed $c"; done
  sed -n 's/^stray //p' "$tmp/cmp" | sed 's/^/open the whole ticket | the review has a line that is not in the Done when: /'
  [ "$drc" -eq 0 ] || echo "open the whole ticket | it states a Done when outside its Done when section"
  exit 0
fi

[ -n "$list" ] && [ -z "$ref$review$commits$out" ] || usage
[ -r "$list" ] || die "cannot read the issue list $list"
repo="$(repo_of "$dir")" || die "could not resolve the repo of $dir from its origin remote"
bash "$here/commit-map.sh" -C "$dir" --repo "$repo" | tr -d '\r' >"$tmp/map" || die "commit-map.sh failed"
# A failed fetch: a later commit may exist unseen, so no record proves anything, whatever the map says.
current=true; ! head -n1 "$tmp/map" | grep -q 'behind=unknown' || current=false
jq -r 'select((.outside // false) | not) | [.number, (.comments // 0), ((.body // "") | @base64)] | @tsv' "$list" 2>"$tmp/err" | tr -d '\r' >"$tmp/issues" \
  || die "cannot read the issue list $list: $(head -n1 "$tmp/err")"
[ "$(grep -c . "$tmp/issues")" -le 1 ] || gh_pace   # a per-ticket batch: slowed down when the allowance is low (#1106)
rc=0
while IFS=$'\t' read -r n ncom body64; do
  [ -z "$only" ] || [[ "$only" == *" $n "* ]] || continue
  $current || { echo "unreviewed #$n origin could not be fetched, so a later commit may be missing"; rc=1; continue; }
  # The commits naming it: "<sha> <subject>[; <sha> <subject>]" (a word after "; " in a subject is only a sha if git knows it).
  shas=()
  row="$(awk -F'\t' -v k="#$n" '$1 == k { print $2 }' "$tmp/map")"
  [ -n "$row" ] || continue
  while read -r w _; do
    [[ "$w" =~ ^[0-9a-f]{7,40}$ ]] && s="$(git -C "$dir" rev-parse -q --verify "$w^{commit}" 2>/dev/null | tr -d '\r')" && [ -n "$s" ] && shas+=("$s")
  done <<<"${row//; /$'\n'}"
  [ ${#shas[@]} -gt 0 ] || die "could not read the commits of #$n from commit-map.sh"
  base64 -d <<<"$body64" >"$tmp/body" || die "could not read the body of #$n"
  # Its work may be (partly) in another repo, whose commits are not looked at: the same names as prework.sh's other_repos.
  other="$(tr -d '\r' <"$tmp/body" | grep -oE '([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+|github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)' \
    | sed -E 's/^github\.com\///; s/#.*$//; s/\.git$//' | awk -v own="$repo" 'tolower($0) != tolower(own) { print; exit }')"
  [ -z "$other" ] || { echo "unreviewed #$n it names another repo ($other), whose commits are not checked"; continue; }
  [ "$ncom" -gt 0 ] || { echo "unreviewed #$n no review record"; continue; }
  if ! bash "$here/comments.sh" "$repo#$n" >"$tmp/comments" 2>"$tmp/err"; then
    echo "unreviewed #$n its comments could not be read ($(head -n1 "$tmp/err" | tr -d '\r'))"; rc=1; continue
  fi
  # The newest record: its marker is the comment's first line and names this ticket.
  grep '^{' "$tmp/comments" | jq -rs --arg r "$repo#$n" '[.[].body | gsub("\r"; "")
    | select(startswith("<!-- optivem-review ref=" + $r + " "))] | last // ""' | tr -d '\r' >"$tmp/record"
  grep -q . "$tmp/record" || { echo "unreviewed #$n no review record"; continue; }
  mark="$(head -n1 "$tmp/record")"
  if ! [[ "$mark" =~ ^\<!--\ optivem-review\ ref=[^\ ]+\ important=([0-9]+)\ commits=([0-9a-f:,]*)\ --\>$ ]]; then
    echo "unreviewed #$n its review record is malformed"; continue
  fi
  imp="${BASH_REMATCH[1]}" ids=",${BASH_REMATCH[2]},"
  if [ "$imp" -ne 0 ]; then
    echo "unreviewed #$n its last review has $imp important findings"
    # What is left, as `write` listed it above "Done when:". Comment text: printed on one line, never evaluated (#1018).
    awk -v n="$n" '/^Done when:/ { exit } /^important / { sub(/^important /, ""); gsub(/[[:cntrl:]]/, " "); print "finding #" n " " $0 }' "$tmp/record"
    continue
  fi
  missing="" shorts=""
  for s in "${shas[@]}"; do
    shorts+="${shorts:+,}${s:0:7}"
    [[ "$ids" != *",$s:"* ]] || continue
    pid="$(patch_of "$s")" || die "could not read the change of $s in $dir"
    [ -n "$pid" ] && [[ "$ids" == *":$pid,"* ]] || missing+="${missing:+, }${s:0:7}"
  done
  [ -z "$missing" ] || { echo "unreviewed #$n a commit naming it was not reviewed: $missing"; continue; }
  done_when <"$tmp/body" >"$tmp/lines"; drc=$?
  case "$drc" in 0) ;; 3) echo "unreviewed #$n it states a Done when outside its Done when section"; continue ;; *) die "could not read the Done when of #$n" ;; esac
  [ -s "$tmp/lines" ] || { echo "unreviewed #$n it has no Done when"; continue; }
  compare "$tmp/lines" "$tmp/record" >"$tmp/cmp" || die "could not compare the record of #$n with its Done when"
  stray="$(sed -n 's/^stray //p' "$tmp/cmp" | head -n1)"
  [ -z "$stray" ] || { echo "unreviewed #$n its review has a line that is not in the Done when: $stray"; continue; }
  echo "reviewed #$n $shorts $(grep -c '^met ' "$tmp/cmp")/$(wc -l <"$tmp/lines" | tr -d ' ')"
  sed -E "s/^(met|open) /\1 #$n /" "$tmp/cmp"
done <"$tmp/issues"
exit "$rc"
