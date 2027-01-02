#!/usr/bin/env bash
# Tests for scripts/pick.sh (optivem/claude-skills#1085): two computers on one ready queue, with run-clash.sh and
# similar.sh real and GitHub stubbed: `gh`, gh-optivem.sh, priority.sh, prework.sh, run-ticket.sh, and ticket-lock.sh
# by one file per lock (its own atomicity: ticket-lock.test.sh). Cases: no overlap, a shared file, a blocker, a missing
# `Touches:` line, an ignored path, a ticket added between two rounds, similar ones first, --check, the choosing lock
# held and released on a failure. --one (optivem/claude-skills#1143): the next and a named ticket, its brief, each skip
# reason, two runs at the same moment and a failed read.
# Local git repos only, no network. Run: bash scripts/tests/pick.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0; out="" rc=0
export HOME="$tmp/home"; mkdir -p "$HOME/.claude" "$tmp/bin" "$tmp/stub" "$tmp/locks"
export STUB="$tmp/stub" LOCKS="$tmp/locks" PATH="$tmp/bin:$PATH"
export OPTIVEM_GHO_SH="$tmp/bin/gho.sh" OPTIVEM_PRIORITY_SH="$tmp/bin/priority.sh" OPTIVEM_PREWORK_SH="$tmp/bin/prework.sh" \
  OPTIVEM_RUN_TICKET_SH="$tmp/bin/run-ticket.sh" OPTIVEM_TICKET_LOCK_SH="$tmp/bin/lock.sh" OPTIVEM_PICK_WAIT_SECONDS=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# Two computers, each with its own clone of o/r.
git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/a" 2>/dev/null
echo seed > "$tmp/a/seed" && git -C "$tmp/a" add seed && git -C "$tmp/a" commit -q -m init && git -C "$tmp/a" push -q origin HEAD:main 2>/dev/null
git clone -q "$tmp/origin.git" "$tmp/b" 2>/dev/null

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
if [ "$1 $2" = "repo view" ]; then echo o/r; exit 0; fi
filter="" path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac; done
n="${path#repos/o/r/issues/}"
case "$n" in
  */comments) echo -n; exit 0 ;;
  *) [ ! -f "$STUB/updated-$n" ] || [ "$filter" != '.updated_at // ""' ] || { cat "$STUB/updated-$n"; exit 0; }
     [ -f "$STUB/issue-$n" ] || { echo "HTTP 502" >&2; exit 1; }
     jq -r "$filter" "$STUB/issue-$n" ;;
esac
SH
cat > "$OPTIVEM_GHO_SH" <<'SH'
#!/usr/bin/env bash
[ "$5" = ready ] || exit 0
[ ! -f "$STUB/down" ] || { echo "HTTP 502" >&2; exit 1; }
cat "$STUB/ready"
SH
cat > "$OPTIVEM_PRIORITY_SH" <<'SH'
#!/usr/bin/env bash
cat "$STUB/open"
SH
cat > "$OPTIVEM_PREWORK_SH" <<'SH'
#!/usr/bin/env bash
ref="$3"
[ ! -f "$STUB/pre-${ref#*#}" ] || { cat "$STUB/pre-${ref#*#}"; exit 0; }
printf '{"ref":"%s","state":"open","parent":false,"ignored":null,"autonomous":null,"not_before":{"verdict":"none"},"blocker_kinds":[]}\n' "$ref"
SH
cat > "$OPTIVEM_RUN_TICKET_SH" <<'SH'
#!/usr/bin/env bash
echo "live $4"
SH
# <take|release|list|read> <target> [--run <id>]: $LOCKS/<N|choose> holds the run.
cat > "$OPTIVEM_TICKET_LOCK_SH" <<'SH'
#!/usr/bin/env bash
cmd="$1" t="$2" run=""; shift 2
while [ $# -gt 0 ]; do case "$1" in --run) run="$2"; shift 2 ;; *) shift ;; esac; done
f="$LOCKS/${t##*#}"; now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
case "$cmd" in
  take) (set -C; echo "$run" > "$f") 2>/dev/null || [ "$(cat "$f")" = "$run" ] || { echo "optivem: $t is locked by run $(cat "$f")" >&2; exit 4; }
    [ ! -f "$STUB/takefail-${t##*#}" ] || exit 1 ;;
  release) [ ! -f "$f" ] || [ "$(cat "$f")" != "$run" ] || rm -f "$f" ;;
  list) for f in "$LOCKS"/*; do [ -f "$f" ] || continue; echo "$t#${f##*/} $now $now me pc $(cat "$f")"; done ;;
  read) if [ -f "$f" ]; then echo "held $t $now $now me pc $(cat "$f")"; else echo "free $t"; fi ;;
esac
SH
chmod +x "$tmp/bin/"*

# ticket <N> <priority> <Touches, or -> [labels JSON]: a ready, open ticket.
ticket() {
  local body="## Why"
  [ "$3" = - ] || body="## Why\n\nTouches: $3"
  printf '{"ref":"o/r#%s","number":%s,"workable":true,"labels":[]}\n' "$1" "$1" >> "$STUB/ready"
  printf '{"number":%s,"priority":"%s","labels":%s,"parent_issue_url":null,"body":"%s"}\n' "$1" "$2" "${4:-[]}" "$body" >> "$STUB/open"
  printf '{"state":"open","labels":[],"body":"%s"}\n' "$body" > "$STUB/issue-$1"
}
reset() { rm -f "$STUB"/* "$LOCKS"/* "$tmp/a/.git/optivem-last-round" "$tmp/b/.git/optivem-last-round" "$HOME/.claude/optivem.json"; : > "$STUB/ready"; : > "$STUB/open"; }
run_a() { pick a --run o/h#1 "$@"; }
run_b() { pick b --run o/h#2 "$@"; }
pick() { local c="$1"; shift; out="$(bash "$scripts/pick.sh" -C "$tmp/$c" "$@" 2>"$tmp/err")"; rc=$?; out="${out//$'\t'/ }"; }
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (exit %s, out: %s, err: %s)\n' "$1" "$rc" "$out" "$(cat "$tmp/err")"; fi; }
is() { [ "$rc" -eq "$1" ] && [ "$out" = "$2" ]; echo $?; }
locks() { ls "$LOCKS" | paste -sd ' ' -; }

# No overlap: each computer takes its own.
reset; ticket 1 P1 a.sh; ticket 2 P1 b.sh
run_a --count 1
ok "the first computer takes its next ticket and leaves the rest" "$(is 0 "pick o/r#1"$'\n'"left 1")"
ok "it locks what it takes and frees the choosing lock" "$([ "$(locks)" = 1 ]; echo $?)"
run_b
ok "the second takes the other one, the first's is held" "$(is 0 "held o/r#1 o/r#1 is locked by run o/h#1"$'\n'"pick o/r#2")"

# A shared file, a missing Touches line, then an ignored path.
reset; ticket 1 P1 "a.sh"; ticket 2 P1 "a.sh"; ticket 3 P1 -; ticket 4 P1 "d.sh"
run_a --count 1
run_b
ok "a shared file waits for the ticket and file; no Touches line is unknown" \
  "$([ "$rc" -eq 0 ] && grep -qx "waiting o/r#2 o/r#1 a.sh" <<<"$out" && grep -qx "waiting o/r#3 o/r#1 - o/r#3" <<<"$out" && grep -qx "pick o/r#4" <<<"$out"; echo $?)"
ok "a waiting ticket is not locked" "$([ "$(locks)" = "1 4" ]; echo $?)"
rm -f "$LOCKS/4"; echo '{"implement":{"overlapIgnorePaths":["a.sh"]}}' > "$HOME/.claude/optivem.json"
run_b --count 1
ok "a path of implement.overlapIgnorePaths never counts as overlap" "$(is 0 "held o/r#1 o/r#1 is locked by run o/h#1"$'\n'"pick o/r#2"$'\n'"left 2")"

# A blocker; a live check never blocks, and a blocker taken in the same round frees its dependent.
reset; ticket 1 P1 a.sh; ticket 2 P1 b.sh; ticket 3 P1 c.sh
printf '{"ref":"o/r#1","state":"open","not_before":{"verdict":"none"},"blocker_kinds":[{"ref":"o/r#9","kind":"queue-wait"}]}\n' > "$STUB/pre-1"
printf '{"ref":"o/r#2","state":"open","not_before":{"verdict":"none"},"blocker_kinds":[{"ref":"o/r#8","kind":"live-check"}]}\n' > "$STUB/pre-2"
printf '{"ref":"o/r#3","state":"open","not_before":{"verdict":"none"},"blocker_kinds":[{"ref":"o/r#2","kind":"queue-wait"}]}\n' > "$STUB/pre-3"
run_a
ok "an open blocker leaves a ticket out" "$(is 0 "blocked o/r#1 o/r#9"$'\n'"pick o/r#2"$'\n'"pick o/r#3")"

# A ticket added between two rounds is taken by the next one; similar ones first among the same priority.
reset; ticket 1 P1 a.sh '["board"]'
run_a
ok "one ticket, one pick" "$(is 0 "pick o/r#1")"
echo '{"state":"closed","labels":[{"name":"board"}],"body":"Touches: a.sh"}' > "$STUB/issue-1"
rm -f "$LOCKS/1"; : > "$STUB/ready"; : > "$STUB/open"
ticket 4 P0 d.sh; ticket 2 P1 b.sh; ticket 3 P1 c.sh '["board"]'
run_a --count 2
ok "a ticket added between rounds is taken: priority first, then like the last round's" "$(is 0 "pick o/r#4"$'\n'"pick o/r#3"$'\n'"left 1")"

# Nothing to take, --check, the choosing lock, and a failure.
reset; ticket 1 P1 a.sh; echo o/h#1 > "$LOCKS/1"; ticket 2 P1 a.sh
pick b --check
ok "--check: every ticket waits, nothing to take" "$([ "$rc" -eq 1 ] && grep -q "^none " <<<"$out" && [ "$(locks)" = 1 ]; echo $?)"
rm -f "$LOCKS/1"; pick b --check
ok "--check: a round would take one, nothing locked" "$([ "$rc" -eq 0 ] && grep -qx "pick o/r#1" <<<"$out" && [ -z "$(locks)" ]; echo $?)"
echo o/h#1 > "$LOCKS/choose"
run_b
ok "another computer's choosing lock: nothing picked, a clear line" "$([ "$rc" -eq 4 ] && grep -q "^none another computer is choosing" <<<"$out" && [ "$(locks)" = choose ]; echo $?)"
rm -f "$LOCKS/choose"; touch "$STUB/down"
run_b
ok "a queue that can't be read is an error, the choosing lock released" "$([ "$rc" -eq 3 ] && [ -z "$out" ] && [ -z "$(locks)" ]; echo $?)"
rm -f "$STUB/down"; printf '{"ref":"o/r#2","error":"HTTP 502"}\n' > "$STUB/pre-2"; : > "$STUB/ready"; : > "$STUB/open"; ticket 1 P1 a.sh; ticket 2 P1 b.sh
run_b
ok "an unreadable ticket stops the round and frees what it locked" "$([ "$rc" -eq 3 ] && [ -z "$(locks)" ]; echo $?)"

# Any shared code file is an overlap; shared docs and two different parts of one file are not.
reset; ticket 1 P1 "a.sh, b.sh::one, docs/x.md"; echo o/h#1 > "$LOCKS/1"
ticket 2 P1 "a.sh, c.sh, d.sh"; ticket 3 P1 "b.sh::two, docs/x.md"; ticket 4 P1 "b.sh, e.sh, f.sh"
run_b
ok "one shared file of several waits; docs and another part don't count" "$([ "$rc" -eq 0 ] \
  && grep -qx "waiting o/r#2 o/r#1 a.sh" <<<"$out" && grep -qx "waiting o/r#4 o/r#1 b.sh" <<<"$out" && grep -qx "pick o/r#3" <<<"$out"; echo $?)"

# A ticket pre-work skips but leaves in Ready is remembered until it changes.
reset; ticket 1 P1 a.sh
printf '{"ref":"o/r#1","number":1,"priority":"P1","labels":[],"updated_at":"2027-01-01T00:00:00Z","body":"Touches: a.sh"}\n' > "$STUB/open"
echo 2027-01-01T00:00:00Z > "$STUB/updated-1"
run_a --count 1
run_a --leave o/r#1 --why "not code"
ok "--leave frees the lock and remembers the ticket" "$([ "$rc" -eq 0 ] && [ -z "$(locks)" ]; echo $?)"
run_a
ok "an unchanged skipped ticket is not picked again" "$([ "$rc" -eq 1 ] && grep -qx "skip o/r#1 not code" <<<"$out" && [ -z "$(locks)" ]; echo $?)"
out="$(bash "$scripts/gate.sh" implement -C "$tmp/a" --round 2>"$tmp/err")"; rc=$?
ok "gate.sh --round: nothing to take when only skipped ones are left" "$([ "$rc" -eq 1 ]; echo $?)"
# The reason may lie outside the ticket (a missing tool, a spike closed since): after 4 hours it is tried again.
skips="$(git -C "$tmp/a" rev-parse --absolute-git-dir)/optivem-round-skips"; cp "$skips" "$tmp/skips.keep"
awk -F'\t' -v OFS='\t' '{ $4 -= 4 * 3600 + 60 } 1' "$tmp/skips.keep" > "$skips"
pick a --check
ok "a ticket skipped more than 4 hours ago is tried again" "$([ "$rc" -eq 0 ] && grep -qx "pick o/r#1" <<<"$out"; echo $?)"
cut -f1-3 "$tmp/skips.keep" > "$skips"; pick a --check
ok "a line with no time is tried again, never kept for ever" "$([ "$rc" -eq 0 ] && grep -qx "pick o/r#1" <<<"$out"; echo $?)"
cp "$tmp/skips.keep" "$skips"
sed -i 's/2027-01-01/2027-01-02/' "$STUB/open"
run_a
ok "a changed ticket is picked again" "$([ "$rc" -eq 0 ] && grep -qx "pick o/r#1" <<<"$out"; echo $?)"

# A take that fails after it wrote the lock leaves nothing locked.
reset; ticket 1 P1 a.sh; ticket 2 P1 b.sh; touch "$STUB/takefail-2"
run_a
ok "a failed take frees the ticket it may have locked" "$([ "$rc" -eq 3 ] && [ -z "$(locks)" ]; echo $?)"
reset; ticket 1 P1 a.sh; touch "$STUB/takefail-choose"
run_a
ok "a failed take frees the choosing lock it may have written" "$([ "$rc" -eq 3 ] && [ -z "$(locks)" ]; echo $?)"

# A finished ticket that can't be read only loses its say in the order.
reset; ticket 1 P1 a.sh; printf 'o/r#99\n' > "$tmp/a/.git/optivem-last-round"
run_a
ok "an unreadable ref of the last round is named and the pick goes on" \
  "$([ "$rc" -eq 0 ] && grep -qx "pick o/r#1" <<<"$out" && grep -q "o/r#99.*skipped" "$tmp/err"; echo $?)"

# A warn verdict (run-clash.sh prints it for a --named clash) is a clash for a pick: nobody named it.
reset; ticket 1 P1 a.sh
printf '#!/usr/bin/env bash\nprintf "warn\\to/r#1\\to/r#9\\ta.sh\\n"\n' > "$tmp/bin/clash.sh"
OPTIVEM_CLASH_SH="$tmp/bin/clash.sh" run_a
ok "warn waits like a clash" "$([ "$rc" -eq 1 ] && grep -qx "waiting o/r#1 o/r#9 a.sh" <<<"$out"; echo $?)"

# --one (optivem/claude-skills#1143): one ticket, its brief, every skipped one with its reason.
# pre <N> <JSON of the fields that differ>: the ticket's prework.sh line.
pre() {
  jq -nc --arg r "o/r#$1" --argjson o "$2" '{ref: $r, title: "T", state: "open", kind: "Feature", status: "Todo", labels: [], assignees: [],
    parent: false, ignored: null, autonomous: null, not_before: {version: null, verdict: "none"}, blocker_kinds: [], refined: true,
    done_when: true, open_questions: 0, decisions: true, design: null, mockup: null, done_when_text: ["- the check passes"],
    decisions_text: ["- Which?: this one"], touches: "a.sh", shipped: [], body: "## Why"} + $o' > "$STUB/pre-$1"
}
has() { grep -qF -- "$1" <<<"$out"; }
reset; ticket 1 P1 a.sh; ticket 2 P1 b.sh; pre 1 '{}'
run_a --one
ok "--one locks the next ready ticket alone" "$([ "$rc" -eq 0 ] && [ "$(head -n1 <<<"$out")" = "pick o/r#1" ] && [ "$(locks)" = 1 ] && has "left 1"; echo $?)"
ok "--one prints the brief: run, files, Done when, decisions, the judgment checks and the claim"   "$(has "Run: o/h#1" && has "Files: a.sh" && has "- the check passes" && has "- Which?: this one" && has "already done? grep"     && has "is the Done when testable?" && has "issue.sh claim o/r#1 --run o/h#1" && ! has "Do first:" && ! has "Skipped:" || has "Skipped:"; echo $?)"
ok "--one keeps no last round" "$([ ! -f "$tmp/a/.git/optivem-last-round" ]; echo $?)"

reset; ticket 1 P1 a.sh; pre 1 '{}'
pick a --one
ok "--one without --run makes a run id and locks with it" "$([ "$rc" -eq 0 ] && has "Run: $(cat "$LOCKS/1")"; echo $?)"

# One queue holds a ticket per skip reason and a last one that passes: one call lists them all.
# skipped <JSON of the ticket's line> <reason> [blocked]
n=0 wanted=()
reset
skipped() { n=$((n + 1)); ticket "$n" P1 "f$n.sh"; pre "$n" "$1"; wanted+=("${3:-skip} o/r#$n $2"); }
skipped '{"state":"closed"}' "closed"
skipped '{"parent":true}' "a parent"
skipped '{"ignored":"later"}' "carries ignored label later"
skipped '{"autonomous":"handled by gh optivem orchestrate"}' "handled by gh optivem orchestrate"
skipped '{"not_before":{"version":"1.2.0","verdict":"waiting"}}' "waiting on release 1.2.0"
skipped '{"not_before":{"version":"1.2.0","verdict":"unknown"}}' "its Not before: wait can not be read"
skipped '{"blocker_kinds":[{"ref":"o/r#9","kind":"needs-you"}],"blocked_kind":"needs-you"}' "o/r#9 needs-you" blocked
skipped '{"labels":["stuck"]}' "labelled stuck"
skipped '{"labels":["deferred"]}' "labelled deferred"
skipped '{"labels":["human"]}' "labelled human"
skipped '{"labels":["decision"]}' "labelled decision"
skipped '{"labels":["pending-verification"]}' "labelled pending-verification: waits for its reporter"
skipped '{"assignees":["you"]}' "assigned to you"
skipped '{"outside":true}' "opened by an outside account"
skipped '{"unlinked_spike":"a spike first"}' "unlinked spike"
skipped '{"restuck":true}' "came back unchanged"
skipped '{"refined":false,"done_when":false}' "not refined: no Done when"
skipped '{"refined":false,"open_questions":2,"decisions":false}' "not refined: 2 open questions"
skipped '{"refined":false,"design":"draft"}' "not refined: design not approved"
skipped '{"refined":false,"mockup":"draft"}' "not refined: mockup not accepted"
ticket $((n + 1)) P1 last.sh
run_a --one
ok "--one picks and locks only the one that passes" "$([ "$rc" -eq 0 ] && has "pick o/r#$((n + 1))" && [ "$(locks)" = "$((n + 1))" ]; echo $?)"
for w in "${wanted[@]}"; do ok "--one skips: $w" "$(grep -qF -- "$w" <<<"$out"; echo $?)"; done

reset; ticket 1 P1 a.sh
pre 1 '{"refined":false,"open_questions":1,"not_before":{"version":null,"verdict":"unknown"},"assignees":["me"],"own_free":true,"kind":"Bug","shipped":["abc123"],"stale_blockers":[{"blocker":"o/r#9","line":"no longer waits on #9"}],"blocker_kinds":[{"ref":"o/r#9","kind":"needs-you"}],"stale_claim":"o/h#9","comments":3,"resume_notes":true,"stuck_branch":"stuck/r-1","other_repos":["o/s"]}'
run_a --one
ok "--one: what needs judgment or work first is in the brief, not a skip" "$([ "$rc" -eq 0 ] && has "pick o/r#1" && has "Do first:"   && has "in-progress.sh" && has "unlink it" && has "Resume notes" && has "stuck-branch.sh resume" && has "commits name it (abc123)"   && has "1 unticked open questions" && has "names no version" && has "a Bug also needs What happens" && has "3 comments" && has "it names o/s"; echo $?)"

reset; ticket 1 P1 a.sh; ticket 2 P1 b.sh; pre 1 '{}'
echo "fix for o/r#1" >> "$tmp/a/seed"
run_a --one
ok "--one skips a ticket another session works on locally" "$([ "$rc" -eq 0 ] && has "pick o/r#2" && grep -q "^held o/r#1 " <<<"$out" && [ "$(locks)" = 2 ]; echo $?)"
git -C "$tmp/a" checkout -q -- seed

# The list's own rules are reported, never silently gone.
reset; ticket 1 P1 a.sh; ticket 2 P1 b.sh
sed -i '1s/"workable":true,"labels":\[\]/"workable":false,"labels":["stuck"]/' "$STUB/ready"
run_a --one
ok "--one lists a ready ticket the list rules out, with its reason" "$([ "$rc" -eq 0 ] && has "pick o/r#2" && has "skip o/r#1 labelled stuck"; echo $?)"
sed -i 's/"workable":true/"workable":false/' "$STUB/ready"; rm -f "$LOCKS/2"
run_a --one
ok "--one: nothing workable still lists the skipped" "$([ "$rc" -eq 1 ] && has "skip o/r#1 labelled stuck" && grep -q "^none " <<<"$out" && [ -z "$(locks)" ]; echo $?)"

# A named ticket: no queue, a deferred or stuck one is worked, the first that passes.
reset; ticket 1 P1 a.sh; ticket 2 P1 b.sh; ticket 3 P1 c.sh; pre 3 '{"labels":["deferred","stuck"]}'; pre 2 '{"labels":["human"]}'; touch "$STUB/down"
run_a --one 'r#2' '#3'
ok "--one with refs takes the first that passes, never reading the queue"   "$([ "$rc" -eq 0 ] && has "pick o/r#3" && has "skip o/r#2 labelled human" && has "labelled deferred" && [ "$(locks)" = 3 ]; echo $?)"
run_b --one o/r#3
ok "--one with a locked named ticket: held, nothing taken" "$([ "$rc" -eq 1 ] && grep -q "^held o/r#3 " <<<"$out" && grep -q "no named ticket passes" <<<"$out"; echo $?)"

# Clashes: the lane rule; unknown is picked for judgment, a named clash is worked.
reset; ticket 1 P1 a.sh; echo o/h#1 > "$LOCKS/1"; ticket 2 P1 a.sh; ticket 3 P1 -; ticket 4 P1 d.sh
run_b --one
ok "--one: a clash waits; no known files is picked for you to judge" "$([ "$rc" -eq 0 ] && has "waiting o/r#2 o/r#1 a.sh" && has "pick o/r#3"   && has "clash not known" && has "held o/r#1 o/h#1"; echo $?)"
rm -f "$LOCKS/3"; run_b --one --from "o/r#2, o/r#4"
ok "--one --from: a listed ticket that clashes waits, the next of the list is taken" "$([ "$rc" -eq 0 ] && has "waiting o/r#2 o/r#1 a.sh" && has "pick o/r#4" && ! has "o/r#3"; echo $?)"
echo 2027-01-01T00:00:00Z > "$STUB/updated-4"; jq -c '.updated_at = "2027-01-01T00:00:00Z"' "$STUB/open" > "$tmp/o" && mv "$tmp/o" "$STUB/open"
run_b --leave o/r#4 --why "not now"; run_b --one --from o/r#4
ok "--one --from: one just left is not taken again" "$([ "$rc" -eq 1 ] && has "skip o/r#4 not now"; echo $?)"
run_b --one --from x/y#4; ok "--one --from: a ref of another repo is an error" "$([ "$rc" -eq 3 ] && [ -z "$out" ]; echo $?)"
run_b --from o/r#4; ok "--from needs --one" "$([ "$rc" -eq 2 ]; echo $?)"
rm -f "$tmp/b/.git/optivem-round-skips"; run_b --one o/r#2
ok "--one: a named ticket that clashes is worked, said" "$([ "$rc" -eq 0 ] && has "pick o/r#2" && has "clashes with o/r#1 in progress; named"; echo $?)"

# Two runs at the same moment never get the same ticket.
reset; ticket 1 P1 a.sh; ticket 2 P1 b.sh
for c in a b; do
  OPTIVEM_PICK_WAIT_SECONDS=200 OPTIVEM_PICK_RETRY_SECONDS=1 bash "$scripts/pick.sh" -C "$tmp/$c" --run "o/h#$c" --one >"$tmp/out-$c" 2>&1 &
done
wait
got="$(grep -h '^pick' "$tmp/out-a" "$tmp/out-b" | tr '\t' ' ' | sort | paste -sd , -)"
ok "two runs at the same moment take different tickets ($got)" "$([ "$got" = "pick o/r#1,pick o/r#2" ] && [ "$(locks)" = "1 2" ]; echo $?)"

reset; ticket 1 P1 a.sh; touch "$STUB/down"
run_a --one
ok "--one: a queue that can't be read is an error, never empty" "$([ "$rc" -eq 3 ] && [ -z "$out" ] && [ -z "$(locks)" ]; echo $?)"
rm -f "$STUB/down"; printf '{"ref":"o/r#1","error":"HTTP 502"}\n' > "$STUB/pre-1"
run_a --one
ok "--one: a ticket that can't be read is an error" "$([ "$rc" -eq 3 ] && [ -z "$(locks)" ]; echo $?)"

echo "pick: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
