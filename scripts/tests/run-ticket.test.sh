#!/usr/bin/env bash
# Tests for scripts/run-ticket.sh (optivem/claude-skills#597) with `gh` stubbed: open (label created when missing,
# body, repo choice), add, comment (with the heartbeat), tick, close with a summary or left open when the run failed,
# runs, and dead runs whose tickets are returned (optivem/claude-skills#602).
# Throwaway git clone, no network. Run: bash scripts/tests/run-ticket.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
unset CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID CLAUDE_PID
export OPTIVEM_SCRATCH_ROOT="$tmp/scratch"; mkdir -p "$OPTIVEM_SCRATCH_ROOT"   # no real lane clone is read
# gh stub: logs each call; a created issue is number 77; a read of an issue prints $STUB_DIR/body; the label list
# prints $STUB_DIR/labels; a PATCH body is saved to $STUB_DIR/patched.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" | head -n1 >> "$STUB_DIR/calls"
[ -z "${STUB_LIMIT:-}" ] || { echo 'gh: API rate limit exceeded (HTTP 403)' >&2; exit 1; }
# STUB_PRIVATE=<owner/repo>: o/r is public and that repo is the account's one private repo.
case "${STUB_PRIVATE:+$*}" in *"repos/o/r --jq .visibility") echo public; exit 0 ;; *user/repos*) echo "$STUB_PRIVATE"; exit 0 ;; esac
case "$*" in *" --jq .visibility") echo private; exit 0 ;; esac   # the public-text check: a private target (#973)
filter="" path="" method=GET declare_f=() gn="" paginate=0

while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; -X) method="$2"; shift 2 ;; -f|-F) declare_f+=("$2"); shift 2 ;; api) shift ;; --paginate) paginate=1; shift ;; *) path="$1"; shift ;; esac
done
for f in ${declare_f[@]+"${declare_f[@]}"}; do
  case "$f" in
    n=*) gn="${f#n=}" ;;
    body=*) printf '%s' "${f#body=}" > "$STUB_DIR/lastbody"; [ "$method" != PATCH ] || printf '%s' "${f#body=}" > "$STUB_DIR/patched" ;;
    labels\[\]=*|title=*|name=*|state=*|state_reason=*) printf '%s\n' "$f" >> "$STUB_DIR/fields" ;;
  esac
done
[ "$method" != GET ] || [ ${#declare_f[@]} -eq 0 ] || method=POST
case "$method $path" in
  "POST graphql") echo "HTTP 403: GraphQL is not available in this session" >&2; exit 1 ;;  # a cloud session (#753)
  "GET repos/"*/issues/[0-9]*"/comments?per_page=100")  # comments-<N>-<page>.json: page 1 only, every page with --paginate
    n="${path%/comments*}"; n="${n##*/}"; pages=("$STUB_DIR"/comments-"$n"-*.json)
    if [ ! -f "${pages[0]}" ]; then jq -r "$filter" <<<'[]'
    elif [ "$paginate" = 1 ]; then for p in "${pages[@]}"; do jq -r "$filter" "$p"; done; else jq -r "$filter" "${pages[0]}"; fi ;;
  "GET user") jq -r "$filter" <<<'{"login":"me"}' ;;
  "GET repos/"*/issues/[0-9]*)  # issue-<N>.json, with created_at from created-<N>; else the body file
    n="${path##*/}"
    if [ -f "$STUB_DIR/fail-$n" ]; then echo "HTTP 500: server error" >&2; exit 1; fi
    if [ -f "$STUB_DIR/issue-$n.json" ] || [ -f "$STUB_DIR/created-$n" ]; then
      jq -r "$filter" <<<"$(jq -n --argjson i "$(cat "$STUB_DIR/issue-$n.json" 2>/dev/null || echo '{}')" --arg c "$(cat "$STUB_DIR/created-$n" 2>/dev/null)" '$i + (if $c == "" then {} else {created_at: $c} end)')"
    else jq -r "$filter" <<<"$(jq -n --rawfile b "$STUB_DIR/body" '{body: $b}')"; fi ;;
  "GET repos/"*/issues\?state=open*) jq -c "$filter" <<<"$(cat "$STUB_DIR/runs.json")" ;;
  "GET repos/"*/labels\?*) cat "$STUB_DIR/labels" ;;
  "POST repos/"*/labels) ;;
  "POST repos/"*/issues) echo 77 ;;
  "GET repos/"*/issues/*) jq -r "$filter" <<<"$(jq -n --rawfile b "$STUB_DIR/body" '{body: $b}')" ;;
  *) ;;
esac
SH
chmod +x "$tmp/bin/gh"
git init -q "$tmp/clone" && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

# A run ticket's own writes over REST: writes <N> <created> [<comment time>...] (created-<N>, comments-<N>-1.json).
writes() { local n="$1" c="$2"; shift 2; printf '%s' "$c" > "$STUB_DIR/created-$n"
  printf '%s\n' "$@" | jq -R 'select(. != "") | {created_at: ., updated_at: .}' | jq -s . > "$STUB_DIR/comments-$n-1.json"; }
nogql() { grep -q graphql "$STUB_DIR/calls" 2>/dev/null; [ $? = 1 ]; echo $?; }
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { rm -f "$STUB_DIR/calls" "$STUB_DIR/fields" "$STUB_DIR/patched" "$STUB_DIR/lastbody"; out="$(bash "$scripts/run-ticket.sh" -C "$tmp/clone" "$@" 2>"$tmp/err")"; rc=$?; }
called() { grep -qF -- "$1" "$STUB_DIR/calls" 2>/dev/null; echo $?; }
field() { grep -qxF -- "$1" "$STUB_DIR/fields" 2>/dev/null; echo $?; }
bodyhas() { grep -qF -- "$1" "$STUB_DIR/$2" 2>/dev/null; echo $?; }

case="open: the session id from CLAUDE_CODE_SESSION_ID (optivem/claude-skills#1060)"
printf 'run\n' > "$STUB_DIR/labels"
export CLAUDE_CODE_SESSION_ID=real-1
run open refine --computer pc-1
unset CLAUDE_CODE_SESSION_ID
ok "the body names it (got $rc: $(cat "$tmp/err"))" "$(bodyhas 'Session: real-1' lastbody)"

case="open: CLAUDE_SESSION_ID is the fallback, CLAUDE_CODE_SESSION_ID wins (optivem/claude-skills#1024)"
export CLAUDE_SESSION_ID=old-1
run open refine --computer pc-1
ok "the fallback: the body names it (got $rc: $(cat "$tmp/err"))" "$(bodyhas 'Session: old-1' lastbody)"
export CLAUDE_CODE_SESSION_ID=real-1
run open refine --computer pc-1
unset CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID
ok "both set: CLAUDE_CODE_SESSION_ID (got $rc: $(cat "$tmp/err"))" "$(bodyhas 'Session: real-1' lastbody)"

case="open: neither session variable (optivem/claude-skills#1024)"
run open refine --computer pc-1
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "session says not known" "$(bodyhas 'Session: not known' lastbody)"

case="open: label missing, created"
printf 'bug\nP1\n' > "$STUB_DIR/labels"
run open refine --session s-1 --computer pc-1 --item "o/r#5 Export retry" --item "o/r#6 Import"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "prints the run ref in the clone's repo (got $out)" "$([ "$out" = "o/r#77" ]; echo $?)"
ok "label created" "$(called 'api -X POST repos/o/r/labels')"
ok "issue created" "$(called 'api repos/o/r/issues -f title=Refine run')"
ok "labelled run" "$(field 'labels[]=run')"
ok "body: kind" "$(bodyhas 'Run kind: refine' lastbody)"
ok "body: session" "$(bodyhas 'Session: s-1' lastbody)"
ok "body: computer" "$(bodyhas 'Computer: pc-1' lastbody)"
ok "body: start time" "$(bodyhas 'Started: 20' lastbody)"
ok "body: checklist item" "$(bodyhas '- [ ] o/r#5 Export retry' lastbody)"
ok "body: second item" "$(bodyhas '- [ ] o/r#6 Import' lastbody)"

case="open: grep itself errors (optivem/claude-skills#840)"
printf 'bug\nrun\n' > "$STUB_DIR/labels"
mkdir -p "$tmp/badgrep"; realgrep="$(command -v grep)"
printf '#!/usr/bin/env bash\ncase "$1" in -qxF) echo "grep: aborted" >&2; exit 134 ;; esac\nexec "%s" "$@"\n' "$realgrep" > "$tmp/badgrep/grep"; chmod +x "$tmp/badgrep/grep"
PATH="$tmp/badgrep:$PATH" run open implement
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "says grep failed, not 'no write access' (got $(cat "$tmp/err"))" "$(grep -q 'grep failed (exit 134)' "$tmp/err"; echo $?)"
ok "label not created" "$([ "$(called 'POST repos/o/r/labels')" -ne 0 ]; echo $?)"

case="open: label there, homeRepo, no session"
printf 'Run\n' > "$STUB_DIR/labels"
printf '{"homeRepo":"o/hq"}' > "$HOME/.claude/optivem.json"
run open implement
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "in the home repo (got $out)" "$([ "$out" = "o/hq#77" ]; echo $?)"
ok "label not created again (case-insensitive)" "$([ "$(called 'POST repos/o/hq/labels')" -ne 0 ]; echo $?)"
ok "session says not known" "$(bodyhas 'Session: not known' lastbody)"
ok "title" "$(called 'title=Implement run')"

case="open: homeRepo none"
printf '{"homeRepo":"none"}' > "$HOME/.claude/optivem.json"
run open unblock
ok "exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"
ok "nothing created" "$([ "$(called 'issues')" -ne 0 ]; echo $?)"
rm -f "$HOME/.claude/optivem.json"

case="open: bad kind and bad item"
run open frob; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
run open refine --item "nope title"; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

case="comment"
run comment o/hq#77 o/r#5
ok "exit 0" "$rc"
ok "In run comment on the ticket" "$(called 'api repos/o/r/issues/5/comments -f body=In run o/hq#77')"
ok "heartbeat on the run ticket (optivem/claude-skills#602)" "$(called 'api repos/o/hq/issues/77/comments -f body=Started o/r#5')"

printf 'Run kind: refine\n\n## Tickets\n- [ ] o/r#5 Export retry\n- [ ] o/r#55 Other\n- [x] o/r#6 Import - done\n' > "$STUB_DIR/body"
case="tick"
run tick o/hq#77 o/r#5 "moved to ready"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "ticked with the outcome" "$(bodyhas '- [x] o/r#5 Export retry - moved to ready' patched)"
ok "o/r#55 untouched (prefix of #5 must not match)" "$(bodyhas '- [ ] o/r#55 Other' patched)"
ok "PATCH to the run" "$(called 'api -X PATCH repos/o/hq/issues/77')"

case="tick: already ticked, not listed"
run tick o/hq#77 o/r#6 x; ok "already ticked: exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "says so" "$(grep -q 'already ticked' "$tmp/err"; echo $?)"
run tick o/hq#77 o/r#9 x; ok "not listed: exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "says so" "$(grep -q 'not on the checklist' "$tmp/err"; echo $?)"
ok "no PATCH" "$([ ! -f "$STUB_DIR/patched" ]; echo $?)"

case="add"
run add o/hq#77 "o/r#9 New one"
ok "exit 0 (got $rc)" "$rc"
ok "appended" "$(bodyhas '- [ ] o/r#9 New one' patched)"

# The item goes at the end of the `## Tickets` checklist, not after the sections that follow it, which the next write
# replaces (optivem/claude-skills#966).
case="add before a Progress section"
printf 'Run kind: implement\r\n\r\n## Tickets\r\n- [ ] o/r#5 Export retry\r\n\r\n## Progress\r\n\r\nold table\r\n' > "$STUB_DIR/body"
run add o/hq#77 'o/r#9 New \one'
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "at the end of the checklist" "$([ "$(tr -d '\r' < "$STUB_DIR/patched")" = "$(printf '%s\n' 'Run kind: implement' '' '## Tickets' '- [ ] o/r#5 Export retry' '- [ ] o/r#9 New \one' '' '## Progress' '' 'old table')" ]; echo $?)"
# The next progress write replaces the section; the item is still there and can be ticked.
awk '/^## Progress/ { print; print ""; print "new table"; exit } { print }' "$STUB_DIR/patched" > "$STUB_DIR/body"
run tick o/hq#77 o/r#9 done
ok "ticked after the section was replaced (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the ticked item" "$(bodyhas '- [x] o/r#9 New \one - done' patched)"
case="add to an empty checklist"
printf '## Tickets\n\n## Run log\nx\n' > "$STUB_DIR/body"
run add o/hq#77 "o/r#9 New one"
ok "under the heading" "$([ "$(tr -d '\r' < "$STUB_DIR/patched")" = "$(printf '%s\n' '## Tickets' '- [ ] o/r#9 New one' '' '## Run log' 'x')" ]; echo $?)"
case="add without a Tickets section"
printf 'Run kind: implement\n\n## Progress\nx\n' > "$STUB_DIR/body"
run add o/hq#77 "o/r#9 New one"
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "says why" "$(grep -q '## Tickets' "$tmp/err"; echo $?)"
ok "no PATCH" "$([ ! -f "$STUB_DIR/patched" ]; echo $?)"
printf 'Run kind: refine\n\n## Tickets\n- [ ] o/r#5 Export retry\n' > "$STUB_DIR/body"

case="close with summary"
run close o/hq#77 --summary "3 of 4 done"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "summary comment" "$(called 'repos/o/hq/issues/77/comments -f body=Run finished: 3 of 4 done')"
ok "closed" "$(field 'state=closed')"

case="close failed run stays open"
run close o/hq#77 --failed "gate failed on o/r#5"
ok "exit 0 (got $rc)" "$rc"
ok "says what failed" "$(called 'body=Run failed or cut off, left open: gate failed on o/r#5')"
ok "not closed" "$([ "$(field 'state=closed')" -ne 0 ]; echo $?)"

case="bad arguments"
run close o/hq#77 --frob x; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
run tick nope o/r#1 x; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
run frob; ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

case="runs"
body1='Run kind: refine
Session: s
Computer: pc
Started: 2026-12-09T08:00:00Z

## Tickets
- [x] o/r#5 Export retry - moved to ready
- [ ] o/r#6 Import'
b2='Run kind: implement\n- [ ] o/r#1 One'
jq -n --arg b1 "$(printf '%b' "$body1")" --arg b2 "$(printf '%b' "$b2")" '[{number:70,title:"Refine run 2026-12-09",updated_at:"2026-12-09T09:00:00Z",body:$b1},{number:71,title:"Implement run 2026-12-08",updated_at:"2026-12-09T09:30:00Z",body:$b2},{number:72,title:"a PR",pull_request:{},updated_at:"2026-12-09T01:00:00Z",body:""}]' > "$STUB_DIR/runs.json"
# Own writes: #70 commented at 09:00 (fresh); #71 last commented at 01:00 while its updated_at is bumped to 09:30 by a label
# (optivem/claude-skills#686), so it is stale.
writes 70 2026-12-09T08:00:00Z 2026-12-09T09:00:00Z
writes 71 2026-12-08T22:00:00Z 2026-12-09T01:00:00Z
export RUN_TICKET_NOW="$(date -u -d 2026-12-09T10:00:00Z +%s)"
run runs --json
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "REST only: no GraphQL call (optivem/claude-skills#753)" "$(nogql)"
ok "one query for the list" "$([ "$(grep -c 'state=open&labels=run' "$STUB_DIR/calls")" -eq 1 ]; echo $?)"
ok "two runs, the PR dropped" "$([ "$(wc -l <<<"$out")" -eq 2 ]; echo $?)"
ok "no progress report: no rows" "$(jq -e -s 'all(.report == [])' <<<"$out" >/dev/null; echo $?)"
ok "fresh run (1h, default 2h): not stale, with its checklist" "$(jq -e -s '.[0] | .ref == "o/r#70" and .kind == "refine" and .session == "s" and .computer == "pc" and .age_hours == 1 and .stale == false and .ticked == 1 and .total == 2 and .items[0].outcome == "moved to ready" and .items[0].done == true and .items[1].done == false' <<<"$out" >/dev/null; echo $?)"
ok "run with no own write for 9h (updated_at bumped by a label to 30 min ago): stale" "$(jq -e -s '.[1] | .ref == "o/r#71" and .stale == true and .age_hours == 9 and .updated_at == "2026-12-09T09:30:00Z" and .last_write == "2026-12-09T01:00:00Z"' <<<"$out" >/dev/null; echo $?)"
run runs --json --stale-hours 0
ok "--stale-hours 0: the 1h run is stale too" "$(jq -e -s 'all(.stale)' <<<"$out" >/dev/null; echo $?)"
printf '{"runStaleHours":24}' > "$HOME/.claude/optivem.json"
run runs --json
ok "runStaleHours setting 24: none stale" "$(jq -e -s 'all(.stale | not)' <<<"$out" >/dev/null; echo $?)"
rm -f "$HOME/.claude/optivem.json"
run runs
ok "text: run line" "$(grep -qP '^run	o/r#70	1/2	ok	refine	1h	Refine run' <<<"$out"; echo $?)"
ok "text: stale flag" "$(grep -qP '^run	o/r#71	0/1	stale	implement	9h' <<<"$out"; echo $?)"
ok "text: item lines" "$(grep -qP '^item	o/r#70	done	o/r#5	Export retry - moved to ready$' <<<"$out" && grep -qP '^item	o/r#70	open	o/r#6	Import$' <<<"$out"; echo $?)"
case="runs: the rows of the progress report (optivem/claude-skills#1082)"
b3='## Tickets\n- [ ] o/r#1 One\n\n| Worker (lane) | Model | Tickets | Size | Estimate | Elapsed | Status |\n|---|---|---|---|---|---|---|\n| a | m | o/r#1 | 1 small | ~9m | 4m | running |\n\n| Lane | Ticket | Title | Status | Estimate | Elapsed | Tokens | Commit |\n|---|---|---|---|---|---|---|---|\n| a | o/r#1 | a | b pipe | waiting (after #2) | ~9m | 1h 5m |  |  |'
jq -n --arg b "$(printf '%b' "$b3")" '[{number:73,title:"Implement run",updated_at:"2026-12-09T09:00:00Z",body:$b}]' > "$STUB_DIR/runs.json"
writes 73 2026-12-09T08:00:00Z
run runs --json
ok "the ticket table only, a pipe in a title skipped over (got $out)" "$(jq -e '.report == [{ref: "o/r#1", status: "waiting (after #2)", elapsed: "1h 5m"}]' <<<"$out" >/dev/null; echo $?)"

printf '' > "$STUB_DIR/runs.json"
run runs; ok "no open runs: empty, exit 0 (got $rc)" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"

case="dead runs (optivem/claude-skills#602)"
# o/r#80: last own write 4h ago (its updated_at is fresh: a transfer), so dead past the 2h default. Its unticked tickets:
# #11 in progress with a Done when (back to ready), #12 in progress without (back to backlog), #13 in progress with a
# pushed commit (shipped, left), #15 in Todo (left), #17 closed (left); #14 is ticked. o/r#81 wrote 30 minutes ago: live.
export RUN_TICKET_NOW="$(date -u -d 2026-12-09T12:00:00Z +%s)"
b80='Run kind: implement\n\n## Tickets\n- [ ] o/r#11 A\n- [ ] o/r#12 \xf0\x9f\x93\x85 B\n- [ ] o/r#13 C\n- [x] o/r#14 D - done abc\n- [ ] o/r#15 E\n- [ ] o/r#17 G'
jq -n --arg b80 "$(printf '%b' "$b80")" '[{number:80,title:"Implement run 2026-12-08",updated_at:"2026-12-09T11:59:00Z",body:$b80},{number:81,title:"Refine run 2026-12-09",updated_at:"2026-12-09T01:00:00Z",body:"- [ ] o/r#16 F"}]' > "$STUB_DIR/runs.json"
writes 80 2026-12-08T00:00:00Z 2026-12-09T07:00:00Z 2026-12-09T08:00:00Z
writes 81 2026-12-09T01:00:00Z 2026-12-09T11:30:00Z
for n in 11 13 15; do printf '{"state":"open","body":"## Done when\\n- ok","assignees":[{"login":"me"}]}' > "$STUB_DIR/issue-$n.json"; done
printf '{"state":"open","body":"just an idea","assignees":[{"login":"me"}]}' > "$STUB_DIR/issue-12.json"
printf '{"state":"closed","body":"x","assignees":[]}' > "$STUB_DIR/issue-17.json"
printf '{"state":"open","body":"x","assignees":[]}' > "$STUB_DIR/issue-16.json"
cat > "$tmp/bin/gho.sh" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = tickets ] || exit 9; shift
while [ $# -gt 0 ]; do case "$1" in -C) shift 2 ;; *) break ;; esac; done
case "$1" in
  status) if [ "$2" = o/r#15 ]; then echo Todo; else echo "In progress"; fi ;;
  move) echo "$2 $3" >> "$STUB_DIR/moves"; echo "$2 $3" ;;
  link) echo "$*" >> "$STUB_DIR/links"; [ "$2" != o/r#846 ] || { echo "HTTP 422: link refused" >&2; exit 1; } ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gho.sh"; export OPTIVEM_GHO_SH="$tmp/bin/gho.sh"
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "Add C (o/r#13)"
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
s13="$(git -C "$tmp/clone" log --format=%h -n1)"
has() { grep -qxF -- "$1" <<<"$out"; echo $?; }
run dead --repo o/hq
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the quiet run is dead, from its own writes, not updated_at" "$(has 'dead o/hq#80 2026-12-09T08:00:00Z')"
ok "REST only: no GraphQL call (optivem/claude-skills#753)" "$(nogql)"
ok "the run that wrote 30 minutes ago is not" "$(grep -q 'o/hq#81' <<<"$out"; [ $? = 1 ]; echo $?)"
ok "in progress with a Done when: back to ready" "$(has 'return o/hq#80 o/r#11 ready')"
ok "in progress without one: back to backlog" "$(has 'return o/hq#80 o/r#12 backlog')"
ok "a shipped ticket is not returned" "$(has "shipped o/hq#80 o/r#13 $s13")"
ok "a ticket not in progress is left" "$(has 'left o/hq#80 o/r#15 - status Todo, not in progress')"
ok "a closed ticket is left" "$(has 'left o/hq#80 o/r#17 - closed')"
ok "a ticked ticket is not listed" "$(grep -q 'o/r#14' <<<"$out"; [ $? = 1 ]; echo $?)"
ok "nothing changed without --apply" "$([ ! -f "$STUB_DIR/moves" ] && [ ! -f "$STUB_DIR/fields" ]; echo $?)"
run dead --repo o/hq --apply
ok "--apply: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "--apply: moves only the returned tickets" "$([ "$(cat "$STUB_DIR/moves")" = "$(printf '%s\n' 'o/r#11 ready' 'o/r#12 backlog')" ]; echo $?)"
ok "--apply: unassigns them" "$(called 'api -X DELETE repos/o/r/issues/11/assignees' ; )"
ok "--apply: comments on each returned ticket" "$(called 'repos/o/r/issues/12/comments -f body=Run o/hq#80 ended without finishing; returned to backlog')"
ok "--apply: the shipped ticket is not touched" "$([ "$(called 'repos/o/r/issues/13/')" -ne 0 ] || ! grep -q 'issues/13/comments\|issues/13/assignees' "$STUB_DIR/calls"; echo $?)"
ok "--apply: the run gets the cut-off note" "$(called 'repos/o/hq/issues/80/comments -f body=Run cut off: no write since 2026-12-09T08:00:00Z (more than 2 hours), closed as not completed. Returned: o/r#11 (ready), o/r#12 (backlog). Left: o/r#13 (shipped in')"
ok "--apply: closed as not completed" "$(field 'state_reason=not_planned')"
ok "--apply: the live run is not closed" "$(grep -qE 'repos/o/hq/issues/81(/comments)? -f' "$STUB_DIR/calls"; [ $? = 1 ]; echo $?)"
rm -f "$STUB_DIR/moves"

case="dead: a stuck ticket goes back to backlog, never ready (optivem/claude-skills#1095)"
cp "$STUB_DIR/issue-11.json" "$tmp/issue-11.bak"
printf '{"state":"open","body":"## Done when\\n- ok","assignees":[{"login":"me"}],"labels":[{"name":"Stuck"}]}' > "$STUB_DIR/issue-11.json"
run dead --repo o/hq --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "returned to backlog despite its Done when" "$(has 'return o/hq#80 o/r#11 backlog')"
ok "moved there" "$([ "$(has 'returned o/r#11 backlog')" = 0 ] && grep -qx 'o/r#11 backlog' "$STUB_DIR/moves" && ! grep -qx 'o/r#11 ready' "$STUB_DIR/moves"; echo $?)"
ok "the label is not removed" "$([ "$(called 'issues/11/labels')" -ne 0 ]; echo $?)"
cp "$tmp/issue-11.bak" "$STUB_DIR/issue-11.json"; rm -f "$STUB_DIR/moves"

case="dead: a deferred ticket goes back to backlog, never ready (optivem/claude-skills#1131)"
printf '{"state":"open","body":"## Done when\\n- ok","assignees":[{"login":"me"}],"labels":[{"name":"deferred"}]}' > "$STUB_DIR/issue-11.json"
run dead --repo o/hq --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "moved to backlog despite its Done when (got $out)" "$([ "$(has 'returned o/r#11 backlog')" = 0 ] && grep -qx 'o/r#11 backlog' "$STUB_DIR/moves" && ! grep -qx 'o/r#11 ready' "$STUB_DIR/moves"; echo $?)"
ok "the label is not removed" "$([ "$(called 'issues/11/labels')" -ne 0 ]; echo $?)"
cp "$tmp/issue-11.bak" "$STUB_DIR/issue-11.json"; rm -f "$STUB_DIR/moves"

case="dead: a human or decision ticket, or another person's, never goes back to ready (optivem/claude-skills#1103)"
for who in '"assignees":[{"login":"me"}],"labels":[{"name":"human"}]' '"assignees":[{"login":"me"}],"labels":[{"name":"Decision"}]' \
           '"assignees":[{"login":"me"},{"login":"sam"}]' '"assignees":[{"login":"sam"}]'; do
  printf '{"state":"open","body":"## Done when\\n- ok",%s}' "$who" > "$STUB_DIR/issue-11.json"
  run dead --repo o/hq
  ok "backlog despite its Done when: $who (got $out)" "$(has 'return o/hq#80 o/r#11 backlog')"
done
cp "$tmp/issue-11.bak" "$STUB_DIR/issue-11.json"

case="alive (optivem/claude-skills#681)"
printf '{"state":"open"}' > "$STUB_DIR/issue-80.json"; printf '{"state":"open"}' > "$STUB_DIR/issue-81.json"
printf '{"state":"closed"}' > "$STUB_DIR/issue-82.json"
run alive o/r#81; ok "a run that wrote 30 minutes ago: live (got $out)" "$([ "$out" = 'live o/r#81 2026-12-09T11:30:00Z' ]; echo $?)"
run alive o/r#80; ok "a run quiet for 4 hours: dead, its tickets can be taken over (got $out)" "$([ "$out" = 'dead o/r#80 2026-12-09T08:00:00Z' ]; echo $?)"
run alive o/r#80 --stale-hours 5; ok "--stale-hours 5: live (got $out)" "$([ "$out" = 'live o/r#80 2026-12-09T08:00:00Z' ]; echo $?)"
run alive o/r#82; ok "a closed run (got $out)" "$([ "$out" = 'closed o/r#82' ]; echo $?)"
run alive nope; ok "bad ref: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

case="dead --run: one run, dead at once with --stale-hours 0 (optivem/claude-skills#719)"
run dead --repo o/hq --run o/hq#81 --stale-hours 0
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the named run is dead though it wrote 30 minutes ago" "$(has 'dead o/hq#81 2026-12-09T11:30:00Z')"
ok "the other run is not looked at" "$(grep -q 'o/hq#80' <<<"$out"; [ $? = 1 ]; echo $?)"

case="orphans: this computer's quiet runs, or live ones of this session's lineage (optivem/claude-skills#719)"
# o/hq#90 (s-old) wrote 10 minutes ago: live; o/hq#93 (s-older) last wrote 4 hours ago: stale; #91 is this session's; #92
# another computer's.
jq -n '[{number:90,body:"Run kind: implement\nSession: s-old\nComputer: PC-1\nStarted: x\n"},{number:91,body:"Run kind: refine\nSession: s-now\nComputer: pc-1\n"},{number:92,body:"Run kind: implement\nSession: s-x\nComputer: other\n"},{number:93,body:"Run kind: implement\nSession: not known\nComputer: pc-1\n"},{number:94,body:"Run kind: refine\nSession: s-other\nComputer: pc-1\n"},{number:95,body:"Run kind: implement\nSession: not known\nComputer: pc-1\n"}]' > "$STUB_DIR/runs.json"
writes 90 2026-12-09T10:00:00Z 2026-12-09T11:50:00Z
writes 93 2026-12-09T07:00:00Z 2026-12-09T08:00:00Z
writes 91 2026-12-09T10:00:00Z 2026-12-09T11:52:00Z
writes 94 2026-12-09T10:00:00Z 2026-12-09T11:55:00Z
writes 95 2026-12-09T10:00:00Z 2026-12-09T11:58:00Z
run orphans --repo o/hq --computer pc-1 --session s-now
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "a quiet run of this computer is listed; a live run of another session is not (got $out)" "$([ "$out" = 'orphan o/hq#93 implement not_known 2026-12-09T08:00:00Z stale' ]; echo $?)"
run orphans --repo o/hq --computer pc-1 --session s-now --lineage
ok "--lineage (a cleared session): the live run is listed too, marked live" "$([ "$(has 'orphan o/hq#90 implement s-old 2026-12-09T11:50:00Z live')" = 0 ] && [ "$(has 'orphan o/hq#93 implement not_known 2026-12-09T08:00:00Z stale')" = 0 ]; echo $?)"
# This session's own run (o/hq#91, s-now) is left out; with --lineage every other run of this computer is listed.
names() { local r got; got="$(awk '{print $2}' <<<"$out" | sort | tr '\n' ' ')"; r="$(printf 'o/hq#%s ' "$@")"; [ "$rc" -eq 0 ] && [ "$got" = "$r" ]; echo $?; }
case="orphans: this session from the environment (optivem/claude-skills#1024)"
export CLAUDE_CODE_SESSION_ID=s-now
run orphans --repo o/hq --computer pc-1 --lineage
ok "CLAUDE_CODE_SESSION_ID: own run left out (got $rc '$out': $(cat "$tmp/err"))" "$(names 90 93 94 95)"
export CLAUDE_SESSION_ID=s-old
run orphans --repo o/hq --computer pc-1 --lineage
ok "both set: CLAUDE_CODE_SESSION_ID (got $rc '$out': $(cat "$tmp/err"))" "$(names 90 93 94 95)"
unset CLAUDE_CODE_SESSION_ID
export CLAUDE_SESSION_ID=s-now
run orphans --repo o/hq --computer pc-1 --lineage
ok "CLAUDE_SESSION_ID, the fallback: own run left out (got $rc '$out': $(cat "$tmp/err"))" "$(names 90 93 94 95)"
unset CLAUDE_SESSION_ID
run orphans --repo o/hq --computer pc-1 --lineage
ok "neither: no run is taken for this session's (got $rc '$out': $(cat "$tmp/err"))" "$(names 90 91 93 94 95)"
# The hooks as the CLI runs them: one Claude process (CLAUDE_PID) keeps its id over /clear while the session id changes.
# hook <pid> <event> <session> <source or reason> [computer]
hook() { local f=source RUN_TICKET_HOOK_TIMEOUT=120; export RUN_TICKET_HOOK_TIMEOUT; [ "$2" != SessionEnd ] || f=reason
  hook_out="$(printf '{"hook_event_name":"%s","session_id":"%s","%s":"%s","cwd":"%s"}' "$2" "$3" "$f" "$4" "$tmp/clone" \
    | CLAUDE_PID="$1" bash "$scripts/run-ticket.sh" orphans --hook --repo o/hq --computer "${5:-pc-1}" 2>"$tmp/err")"; rc=$?; }
msg() { jq -r '.systemMessage // empty' <<<"$hook_out" | tr -d '\r'; }
silent() { [ "$rc" -eq 0 ] && [ -z "$hook_out" ]; echo $?; }
# One line, naming o/hq#90 and no other run.
only90() { local m; m="$(msg)"; [ "$rc" -eq 0 ] && [ "$(grep -c . <<<"$m")" = 1 ] && [ "${#m}" -le 250 ] \
  && grep -qF -- '--finish o/hq#90 --lineage' <<<"$m" && grep -qF -- '--abandon o/hq#90 --lineage' <<<"$m" && ! grep -qE 'o/hq#9[1-9]' <<<"$m"; echo $?; }

hook 111 SessionStart s-old startup
m="$(msg)"
ok "--hook at startup: the quiet run in one short line, no live run (got '$m')" "$([ "$(grep -c . <<<"$m")" = 1 ] && [ "${#m}" -le 200 ] && grep -q 'o/hq#93' <<<"$m" && ! grep -qE 'o/hq#9[01245]' <<<"$m"; echo $?)"
ok "--hook: the message is in additionalContext too" "$(jq -e '.hookSpecificOutput.hookEventName == "SessionStart" and .hookSpecificOutput.additionalContext == .systemMessage' <<<"$hook_out" >/dev/null; echo $?)"
hook 111 SessionEnd s-old clear
ok "--hook at SessionEnd: nothing printed (got '$hook_out')" "$(silent)"
hook 111 SessionStart s-mid clear
ok "after /clear: the one run this session led, one line (#719; got '$(msg)')" "$(only90)"
hook 111 SessionEnd s-mid clear; hook 111 SessionStart s-third clear
ok "after a second /clear: still named (got '$(msg)')" "$(only90)"
hook 111 SessionStart s-third compact
ok "on compact: nothing (got '$hook_out')" "$(silent)"
hook 222 SessionStart s-z startup; hook 222 SessionEnd s-z clear; hook 222 SessionStart s-z2 clear
ok "after /clear of a session that led no run: nothing, neither live, unknown nor quiet (got '$hook_out')" "$(silent)"
hook 333 SessionStart s-old startup; hook 333 SessionStart s-q clear
ok "SessionStart before SessionEnd: the run is still named (got '$(msg)')" "$(only90)"
hook 444 SessionEnd s-old clear; hook 444 SessionStart s-r clear
ok "no SessionStart noted before (plugin loaded mid-session): SessionEnd's note is enough (got '$(msg)')" "$(only90)"
hook 111 SessionStart s-new startup; hook 111 SessionEnd s-new clear; hook 111 SessionStart s-new2 clear
ok "a new process with a reused pid starts a new chain (got '$hook_out')" "$(silent)"
writes 95 2026-12-09T07:00:00Z 2026-12-09T08:30:00Z
hook 555 SessionStart s-y startup
m="$(msg)"
ok "two quiet runs: one line together (got '$m')" "$([ "$(grep -c . <<<"$m")" = 1 ] && grep -q 'o/hq#93' <<<"$m" && grep -q 'o/hq#95' <<<"$m"; echo $?)"
hook 555 SessionStart s-y startup nobody
ok "--hook: no orphan of this computer: nothing printed (got '$hook_out')" "$(silent)"
hook '' SessionStart s-n clear
ok "no CLAUDE_PID on a clear: said, not guessed (got '$hook_out')" "$([ "$rc" -eq 0 ] && msg | grep -q 'CLAUDE_PID' && ! msg | grep -q 'o/hq#'; echo $?)"
ok "hooks.json runs it at SessionEnd on clear" "$(jq -e '.hooks.SessionEnd[] | select(.matcher == "clear") | .hooks[].command | test("run-ticket.sh. orphans --hook")' "$scripts/../hooks/hooks.json" >/dev/null 2>&1; echo $?)"
echo 'not json' > "$STUB_DIR/runs.json"   # the run list read fails
hook_out="$(printf '{"session_id":"s-now"}' | bash "$scripts/run-ticket.sh" -C "$tmp/clone" orphans --hook --repo o/hq --computer pc-1 2>"$tmp/err")"; rc=$?
ok "--hook: a failed read is said, never taken as no orphan, exit 0 (got $rc '$hook_out')" "$([ "$rc" -eq 0 ] && jq -e '.systemMessage | startswith("optivem: could not check for orphaned implement runs: ")' <<<"$hook_out" >/dev/null; echo $?)"
printf '#!/usr/bin/env bash\necho "$1" >>"%s"\n' "$tmp/naps" > "$tmp/bin/nap"; chmod +x "$tmp/bin/nap"
hook_out="$(printf '{"session_id":"s-now"}' | STUB_LIMIT=1 OPTIVEM_GH_SLEEP="$tmp/bin/nap" bash "$scripts/run-ticket.sh" -C "$tmp/clone" orphans --hook --repo o/hq --computer pc-1 2>"$tmp/err")"; rc=$?
ok "--hook at a rate limit: says so at once, never waits (got $rc '$hook_out')" "$([ "$rc" -eq 0 ] && [ ! -f "$tmp/naps" ] && jq -e '.systemMessage | test("rate limit")' <<<"$hook_out" >/dev/null; echo $?)"

case="dead --finish: a live run is refused unless it is this session's lineage (optivem/claude-skills#719)"
jq -n '[{number:90,body:"Run kind: implement\n\n## Tickets\n"},{number:93,body:"Run kind: implement\n\n## Tickets\n"}]' > "$STUB_DIR/runs.json"
run dead --repo o/hq --run o/hq#90 --finish --apply
ok "a run that wrote 10 minutes ago: exit 4, named, nothing closed (got $rc)" "$([ "$rc" -eq 4 ] && grep -q '^live o/hq#90 ' "$tmp/err" && [ "$(field 'state=closed')" -ne 0 ]; echo $?)"
run dead --repo o/hq --run o/hq#90 --finish --lineage --apply
ok "--lineage: ended at once (got $rc: $(cat "$tmp/err"))" "$([ "$rc" -eq 0 ] && grep -q '^closed o/hq#90$' <<<"$out"; echo $?)"
run dead --repo o/hq --run o/hq#93 --finish --apply
ok "a quiet run: ended without --lineage" "$([ "$rc" -eq 0 ] && grep -q '^closed o/hq#93$' <<<"$out"; echo $?)"
run dead --repo o/hq --finish
ok "--finish needs --run (exit 2)" "$([ "$rc" -eq 2 ]; echo $?)"

case="dead --abandon: every in-progress ticket returned, shipped ones too (optivem/claude-skills#825)"
jq -n --arg b80 "$(printf '%b' "$b80")" '[{number:80,body:$b80},{number:90,body:"Run kind: implement\n\n## Tickets\n"}]' > "$STUB_DIR/runs.json"
rm -f "$STUB_DIR/moves"
run dead --repo o/hq --run o/hq#80 --abandon
ok "dry run: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "the shipped ticket is returned, with its commit" "$(has "return o/hq#80 o/r#13 ready $s13")"
ok "the others are returned as before" "$([ "$(has 'return o/hq#80 o/r#11 ready')" = 0 ] && [ "$(has 'return o/hq#80 o/r#12 backlog')" = 0 ]; echo $?)"
ok "no shipped line" "$(grep -q '^shipped ' <<<"$out"; [ $? = 1 ]; echo $?)"
ok "a ticket not in progress is still left" "$(has 'left o/hq#80 o/r#15 - status Todo, not in progress')"
run dead --repo o/hq --run o/hq#80 --abandon --apply
ok "--apply: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "--apply: moves the shipped ticket too" "$([ "$(cat "$STUB_DIR/moves")" = "$(printf '%s\n' 'o/r#11 ready' 'o/r#12 backlog' 'o/r#13 ready')" ]; echo $?)"
ok "--apply: the shipped ticket's comment names its commit" "$(called "repos/o/r/issues/13/comments -f body=Run o/hq#80 was abandoned; returned to ready (its commit $s13 stays")"
ok "--apply: the run gets the abandoned note" "$(called 'repos/o/hq/issues/80/comments -f body=Run abandoned (last write 2026-12-09T08:00:00Z), closed as not completed. Returned: o/r#11 (ready), o/r#12 (backlog), o/r#13 (ready, commit')"
ok "--apply: closed as not completed" "$(field 'state_reason=not_planned')"
rm -f "$STUB_DIR/moves"
# The comment names the run's repo: refused before the ticket is unassigned or moved (optivem/claude-skills#973).
: > "$STUB_DIR/calls"; export STUB_PRIVATE=o/hq
run dead --repo o/hq --run o/hq#80 --abandon --apply
unset STUB_PRIVATE
ok "refused comment: each ticket failed (got $rc: $out)" "$([ "$rc" -eq 1 ] && has 'failed o/r#11 its comment was refused' >/dev/null && grep -q '^failed o/r#12 ' <<<"$out"; echo $?)"
ok "refused comment: nothing unassigned or moved" "$([ ! -f "$STUB_DIR/moves" ] && ! grep -q 'DELETE\|issues/1./comments' "$STUB_DIR/calls"; echo $?)"
rm -f "$STUB_DIR/moves"
run dead --repo o/hq --run o/hq#90 --abandon --apply
ok "a live run is refused like --finish: exit 4 (got $rc)" "$([ "$rc" -eq 4 ] && grep -q '^live o/hq#90 ' "$tmp/err" && grep -q 'abandon only a run' "$tmp/err"; echo $?)"
run dead --repo o/hq --abandon
ok "--abandon needs --run (exit 2)" "$([ "$rc" -eq 2 ] && grep -q 'dead --abandon needs --run' "$tmp/err"; echo $?)"

case="last write over REST reads every comment page (optivem/claude-skills#719)"
# o/r#95's newest comment is on page 2: alive must see it, not only page 1.
printf '{"state":"open","created_at":"2026-12-08T00:00:00Z"}' > "$STUB_DIR/issue-95.json"
echo '[{"created_at":"2026-12-09T01:00:00Z","updated_at":"2026-12-09T01:00:00Z"}]' > "$STUB_DIR/comments-95-1.json"
echo '[{"created_at":"2026-12-09T11:40:00Z","updated_at":"2026-12-09T11:40:00Z"}]' > "$STUB_DIR/comments-95-2.json"
run alive o/r#95
ok "the newest write on page 2 keeps the run live (got $out)" "$([ "$out" = 'live o/r#95 2026-12-09T11:40:00Z' ]; echo $?)"
ok "REST only: no GraphQL call (optivem/claude-skills#753)" "$(nogql)"
case="a young run with an unknown session is kept (optivem/claude-skills#816)"
# o/hq#96 started 8 minutes ago, Session: not known, no comment yet: never dead, `dead --apply` returns nothing of it.
jq -n '[{number:96,title:"Implement run 2026-12-09",updated_at:"2026-12-09T11:52:00Z",body:"Run kind: implement\nSession: not known\nComputer: pc\n\n## Tickets\n- [ ] o/r#11 A"}]' > "$STUB_DIR/runs.json"
writes 96 2026-12-09T11:52:00Z; printf '{"state":"open"}' > "$STUB_DIR/issue-96.json"
run dead --repo o/hq --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "not reported dead, nothing returned (got: $out)" "$([ -z "$out" ]; echo $?)"
ok "no ticket touched" "$([ ! -f "$STUB_DIR/moves" ] && ! grep -q 'issues/11' "$STUB_DIR/calls"; echo $?)"
run alive o/hq#96
ok "alive says live (got $out)" "$([ "$out" = 'live o/hq#96 2026-12-09T11:52:00Z' ]; echo $?)"
printf '{"runStaleHours":0}' > "$HOME/.claude/optivem.json"
run dead --repo o/hq --apply
ok "runStaleHours 0 is refused, nothing declared dead (got rc $rc: $(cat "$tmp/err"))" "$([ "$rc" -ne 0 ] && [ -z "$out" ] && grep -q 'runStaleHours setting' "$tmp/err"; echo $?)"
rm -f "$HOME/.claude/optivem.json"

case="a paused run is not dead by the timeout alone (optivem/claude-skills#850)"
# o/hq#97 last wrote 5 hours ago with a pause comment and a push hold: its tickets stay held, nothing is returned or closed.
jq -n '[{number:97,body:"Run kind: implement\nSession: s\nComputer: pc-9\n\n## Tickets\n- [ ] o/r#11 A"}]' > "$STUB_DIR/runs.json"
printf '2026-12-09T07:00:00Z' > "$STUB_DIR/created-97"
echo '[{"created_at":"2026-12-09T07:00:00Z","updated_at":"2026-12-09T07:00:00Z","body":"Paused for the night: 14 unpushed commits under a push hold"}]' > "$STUB_DIR/comments-97-1.json"
rm -f "$STUB_DIR/moves"
run dead --repo o/hq --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "reported paused, with its computer (got: $out)" "$(grep -q '^paused o/hq#97 2026-12-09T07:00:00Z - .*computer pc-9' <<<"$out"; echo $?)"
ok "not reported dead, nothing returned or closed" "$(! grep -qE '^(dead|return|closed) ' <<<"$out" && [ ! -f "$STUB_DIR/moves" ] && [ "$(field 'state=closed')" -ne 0 ]; echo $?)"
echo '[{"created_at":"2026-12-09T07:00:00Z","updated_at":"2026-12-09T07:00:00Z","body":"Paused for the night"},{"created_at":"2026-12-09T07:30:00Z","updated_at":"2026-12-09T07:30:00Z","body":"Heartbeat 07:30"}]' > "$STUB_DIR/comments-97-1.json"
run dead --repo o/hq
ok "a later heartbeat does not hide the pause (got: $out)" "$(grep -q '^paused o/hq#97 2026-12-09T07:30:00Z' <<<"$out"; echo $?)"
echo '[{"created_at":"2026-12-09T07:00:00Z","updated_at":"2026-12-09T07:00:00Z","body":"Paused for the night"}]' > "$STUB_DIR/comments-97-1.json"
run dead --repo o/hq --run o/hq#97 --abandon
ok "--abandon still ends a paused run (got: $out)" "$(grep -q '^dead o/hq#97 ' <<<"$out" && grep -q '^return o/hq#97 o/r#11 ready' <<<"$out"; echo $?)"

# Only the explicit pause wording counts: a later "resumed after the pause", "push hold released" or "unpaused" does not.
for t in "Resumed after the pause" "The push hold released, all pushed" "Unpaused and working again" "Pausing is not needed here"; do
  jq -n --arg b "$t" '[{created_at:"2026-12-09T07:00:00Z",updated_at:"2026-12-09T07:00:00Z",body:$b}]' > "$STUB_DIR/comments-97-1.json"
  run dead --repo o/hq
  ok "'$t' is not a pause: the run is dead (got: $out)" "$(grep -q '^dead o/hq#97 ' <<<"$out" && ! grep -q '^paused' <<<"$out"; echo $?)"
done
echo '[{"created_at":"2026-12-09T07:00:00Z","updated_at":"2026-12-09T07:00:00Z","body":"Run optivem/home#224: 14 unpushed commits under a push hold"}]' > "$STUB_DIR/comments-97-1.json"
run dead --repo o/hq; ok "'under a push hold' is a pause (got: $out)" "$(grep -q '^paused o/hq#97 ' <<<"$out"; echo $?)"
printf '{"state":"open"}' > "$STUB_DIR/issue-97.json"
run alive o/hq#97; ok "alive: a paused run is paused, not dead (got: $out)" "$([ "$out" = 'paused o/hq#97 2026-12-09T07:00:00Z' ]; echo $?)"
echo '[{"created_at":"2026-12-09T07:00:00Z","updated_at":"2026-12-09T07:00:00Z","body":"Resumed"}]' > "$STUB_DIR/comments-97-1.json"
run alive o/hq#97; ok "alive: not paused, quiet 5 hours: dead (got: $out)" "$([ "$out" = 'dead o/hq#97 2026-12-09T07:00:00Z' ]; echo $?)"

case="follow-ups of a dead run are linked to the tickets it returns (optivem/claude-skills#849)"
# o/hq#98 filed o/r#843 (names o/r#11), o/r#844 (names nothing returned) and o/r#846 (names o/r#11, the link fails).
jq -n '[{number:98,body:"Run kind: implement\n\n## Tickets\n- [ ] o/r#11 A"}]' > "$STUB_DIR/runs.json"
printf '2026-12-09T07:00:00Z' > "$STUB_DIR/created-98"
echo '[{"created_at":"2026-12-09T07:00:00Z","updated_at":"2026-12-09T07:00:00Z","body":"Filed o/r#843, o/r#844, o/r#846 and o/r#847 as follow-ups"}]' > "$STUB_DIR/comments-98-1.json"
printf '{"state":"open","body":"Builds on o/r#11","assignees":[]}' > "$STUB_DIR/issue-843.json"
printf '{"state":"open","body":"unrelated","assignees":[]}' > "$STUB_DIR/issue-844.json"
printf '{"state":"open","body":"Follows #11 in the same files","assignees":[]}' > "$STUB_DIR/issue-846.json"
touch "$STUB_DIR/fail-847"
rm -f "$STUB_DIR/links"
run dead --repo o/hq --apply
ok "exit 1: a follow-up could not be linked or read (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "a failed read of a follow-up is an attention line with the error, not a skip (got: $out)" "$(grep -q '^attention o/r#847 could not be read.*HTTP 500' <<<"$out"; echo $?)"
ok "a failed link keeps its error in the attention line" "$(grep -q '^attention o/r#846 names o/r#11.*HTTP 422: link refused' <<<"$out"; echo $?)"
ok "the follow-up naming the returned ticket is linked (got: $out)" "$(has 'linked o/r#843 blocked-by o/r#11')"
ok "linked as blocked by the returned ticket" "$(grep -qx 'link o/r#843 --blocked-by o/r#11' "$STUB_DIR/links"; echo $?)"
ok "a failed link goes to attention" "$(grep -q '^attention o/r#846 names o/r#11' <<<"$out"; echo $?)"
ok "the unrelated one is not touched" "$(! grep -q '844' "$STUB_DIR/links" && ! grep -q '844' <<<"$out"; echo $?)"
ok "the run note names the follow-ups" "$(called 'Follow-ups linked: o/r#843 (blocked by o/r#11), o/r#846 (needs your attention')"
rm -f "$STUB_DIR/moves"

case="heartbeat (optivem/claude-skills#816)"
run heartbeat o/hq#96
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "a Heartbeat comment on the run ticket" "$(called 'api repos/o/hq/issues/96/comments -f body=Heartbeat ')"
run heartbeat
ok "needs the run (exit 2)" "$([ "$rc" -eq 2 ]; echo $?)"
case="a run still working in its lane clones is not dead (optivem/claude-skills#1091)"
# o/hq#99 last wrote 5 hours ago; its lane clone (marker: run hq-99) is what says whether it still works.
. "$scripts/tests/lane-fixture.sh"
export RUN_TICKET_NOW="$(date -u -d 2026-12-09T12:00:00Z +%s)"
jq -n '[{number:99,body:"Run kind: implement\nSession: s\nComputer: pc\n\n## Tickets\n- [ ] o/r#11 A"}]' > "$STUB_DIR/runs.json"
writes 99 2026-12-09T07:00:00Z; printf '{"state":"open"}' > "$STUB_DIR/issue-99.json"
lane_fixture "$tmp/lanes" hq-99
age_tree "$lane" 2026-12-01T00:00:00Z
run alive o/hq#99; ok "an old clone, nothing unpushed: dead (got: $out $(cat "$tmp/err"))" "$([ "$out" = 'dead o/hq#99 2026-12-09T07:00:00Z' ]; echo $?)"
touch -d 2026-12-09T11:00:00Z "$lane/file"
run alive o/hq#99; ok "a file changed an hour ago: live (got: $out $(cat "$tmp/err"))" "$([ "$out" = 'live o/hq#99 2026-12-09T07:00:00Z' ]; echo $?)"
rm -f "$STUB_DIR/moves"
run dead --repo o/hq --apply
ok "dead does not list it, nothing returned or closed (got: $out)" "$([ "$rc" -eq 0 ] && [ -z "$out" ] && [ ! -f "$STUB_DIR/moves" ] && [ "$(field 'state=closed')" -ne 0 ]; echo $?)"
run runs --repo o/hq; ok "runs does not call it stale (got: $out)" "$(grep -qP '^run\to/hq#99\t0/1\tok\t' <<<"$out"; echo $?)"
run dead --repo o/hq --run o/hq#99 --finish --apply
ok "--finish refuses it (exit 4, got $rc)" "$([ "$rc" -eq 4 ]; echo $?)"
run orphans --repo o/hq --computer pc --session other --lineage
ok "orphans calls it live (got: $out)" "$(grep -q '^orphan o/hq#99 .* live$' <<<"$out"; echo $?)"
# A commit not pushed, then quiet for days: held.
echo more > "$lane/file"; git -C "$lane" -c user.name=t -c user.email=t@t commit -q -am "Lane work (o/r#11)"
sha="$(git -C "$lane" log --format=%h -n1)"; age_tree "$lane" 2026-12-01T00:00:00Z
run dead --repo o/hq --apply
ok "dead names the unpushed commit (got: $out $(cat "$tmp/err"))" "$(grep -q "^unpushed o/hq#99 .*r-1 $sha Lane work" <<<"$out"; echo $?)"
ok "--apply neither returns its tickets nor closes it" "$([ ! -f "$STUB_DIR/moves" ] && ! grep -qE '^(return|closed) ' <<<"$out" && [ "$(field 'state=closed')" -ne 0 ]; echo $?)"
run alive o/hq#99; ok "alive: held (paused), so no other run takes it (got: $out)" "$([ "$out" = 'paused o/hq#99 2026-12-09T07:00:00Z' ]; echo $?)"
run dead --repo o/hq --run o/hq#99 --abandon --apply
ok "--abandon still closes it, naming the commit (got: $out)" "$(has 'closed o/hq#99')"
ok "the closing note names the sha" "$(called "Unpushed commits left in lane clones: $sha")"
# A check that cannot be made holds the run, it never reads as nothing unpushed.
printf 'path\t%s\nmain\t%s\nrun\thq-99\n' "$lane" "$tmp/gone" > "$lane/.git/optivem-lane"; age_tree "$lane" 2026-12-01T00:00:00Z
rm -f "$STUB_DIR/moves"
run dead --repo o/hq --apply
ok "an unreadable clone is named and holds the run (got: $out)" "$(grep -q '^unpushed o/hq#99 .*r-1 check failed' <<<"$out" && [ ! -f "$STUB_DIR/moves" ]; echo $?)"
rm -rf "$OPTIVEM_SCRATCH_ROOT/p"

unset RUN_TICKET_NOW

echo "run-ticket: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
