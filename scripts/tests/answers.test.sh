#!/usr/bin/env bash
# Tests for scripts/answers.sh with `gh` stubbed (optivem/claude-skills#1008): an answer is stored before any GitHub call,
# a run killed after storing it is replayed once and only once, a failed write is kept and reported.
# No network. Run: bash scripts/tests/answers.test.sh
# Covers: scripts/answers.sh scripts/issue-body.sh scripts/fingerprints.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -f "$tmp/stub/hold"; rm -rf "$tmp"' EXIT
pass=0; fail=0
export STUB_DIR="$tmp/stub" OPTIVEM_ANSWERS_DIR="$tmp/answers"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export OPTIVEM_BODY_SETTLE=0
export OPTIVEM_SEEN_DIR="$tmp/seen"
unset CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID OPTIVEM_SEEN_SCOPE

# gh stub for one issue body. $STUB_DIR/hold: every call waits while it is there (GitHub is slow). STUB_KILL=before|after:
# kill the writing answers.sh before or after the PATCH lands. STUB_FAIL: the PATCH fails.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
for _ in $(seq 600); do [ -e "$STUB_DIR/hold" ] || break; sleep 0.1; done
patch=false file="" jq=""
while [ $# -gt 0 ]; do
  case "$1" in
    -X) patch=true; shift 2 ;;
    -F) file="${2#body=@}"; shift 2 ;;
    --jq) jq="$2"; shift 2 ;;
    *) shift ;;
  esac
done
if $patch; then
  [ -z "${STUB_FAIL:-}" ] || exit 1
  if [ "${STUB_KILL:-}" = before ]; then kill -9 "$(cat "$OPTIVEM_ANSWERS_DIR/lock/pid")"; exit 1; fi
  cp "$file" "$STUB_DIR/body"; echo x >> "$STUB_DIR/patches"
  if [ "${STUB_KILL:-}" = after ]; then kill -9 "$(cat "$OPTIVEM_ANSWERS_DIR/lock/pid")"; exit 1; fi
  exit 0
fi
case "$jq" in *state_reason*) echo '{"state":"open","reason":"","title":"T","body":"","comments":0}'; exit 0 ;; esac
case "$jq" in *html_url*) echo "https://github.com/o/r/issues/5"; exit 0 ;; esac
cat "$STUB_DIR/body"
SH
chmod +x "$tmp/bin/gh"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n%s\n' "$case" "$1" "${out:-}"; fi; }
start() {
  case="$1"; rm -rf "$OPTIVEM_ANSWERS_DIR"; rm -f "$STUB_DIR/patches" "$STUB_DIR/hold"; unset STUB_KILL STUB_FAIL
  printf '## Open questions\n- [ ] Pick A or B? - Recommended: A\n- [ ] Name it?\n\n## Decisions\n' > "$STUB_DIR/body"
  export OPTIVEM_ANSWERS_NO_BACKGROUND=1
}
run() { out="$(bash "$scripts/answers.sh" "$@" 2>&1)"; rc=$?; }
said() { grep -qF -- "$1" <<<"$out"; ok "says: $1" $?; }
lines() { [ "$(grep -cxF -- "$1" "$STUB_DIR/body")" -eq "$2" ]; ok "body has $2 x: $1" $?; }
patches() { [ "$(cat "$STUB_DIR/patches" 2>/dev/null | wc -l | tr -d ' ')" -eq "$1" ]; ok "$1 write(s) reached GitHub" $?; }
pending() { [ "$(bash "$scripts/answers.sh" pending | wc -l | tr -d ' ')" -eq "$1" ]; ok "$1 pending" $?; }
A="- Pick A or B?: A (d)"

start mockup-comment
run add o/r#5 --mockup-comment "bigger"; run send
ok "sent (rc $rc)" "$rc"; lines "- [ ] Mockup comment ($(date +%F)): bigger" 1; pending 0

start no-wait; unset OPTIVEM_ANSWERS_NO_BACKGROUND; touch "$STUB_DIR/hold"
run add o/r#5 --decision "$A" --tick "Pick A or B?"
ok "add returns while GitHub hangs (rc $rc)" "$rc"; said "stored: o/r#5"; patches 0; pending 1
rm "$STUB_DIR/hold"
run send
ok "send waits for the background write (rc $rc)" "$rc"; lines "$A" 1; lines "- [x] Pick A or B? - Recommended: A" 1; patches 1; pending 0

for when in before after; do
  start "killed-$when-the-write"
  run add o/r#5 --decision "$A" --tick "Pick A or B?"
  export STUB_KILL=$when; run send
  ok "the run was killed" "$([ "$rc" -ne 0 ]; echo $?)"; pending 1
  run pending; said "$A"; said "Pick A or B?"
  unset STUB_KILL; run send
  ok "the next run writes it (rc $rc)" "$rc"; lines "$A" 1; lines "- [x] Pick A or B? - Recommended: A" 1; patches 1; pending 0
  [ "$when" = before ] || said "already on the ticket: o/r#5"
done

start failed-write
run add o/r#5 --decision "$A"
run add o/r#5 --decision "- Name it?: x (d)"
export STUB_FAIL=1; run send
ok "send fails (rc $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
said "not on the ticket yet: o/r#5"; said "could not write the body of o/r#5"; said "waits for the ticket's earlier answer"; pending 2
run add o/r#5 --tick "Name it?"; said "stored: o/r#5"; pending 3
unset STUB_FAIL; run send
ok "kept and written later (rc $rc: $out)" "$rc"; lines "$A" 1; lines "- Name it?: x (d)" 1; lines "- [x] Name it?" 1; pending 0
ok "in the order answered" "$([ "$(grep -n -- '^- .*(d)' "$STUB_DIR/body" | cut -d: -f2 | head -n1)" = "- Pick A or B?" ]; echo $?)"

start failed-in-the-background; unset OPTIVEM_ANSWERS_NO_BACKGROUND; export STUB_FAIL=1
run add o/r#5 --decision "$A"
for _ in $(seq 300); do ! grep -q 'not on the ticket yet' "$OPTIVEM_ANSWERS_DIR/report" 2>/dev/null || [ -e "$OPTIVEM_ANSWERS_DIR/lock" ] || break; sleep 0.1; done
export OPTIVEM_ANSWERS_NO_BACKGROUND=1
run add o/r#5 --decision "- Name it?: x (d)"; said "not on the ticket yet: o/r#5"; pending 2

start decided-elsewhere
sed -i 's/- \[ \] Pick A or B?/- [x] Pick A or B?/' "$STUB_DIR/body"; echo "- Pick A or B?: B (other)" >> "$STUB_DIR/body"
run add o/r#5 --decision "$A" --tick "Pick A or B?"
run send
ok "exit 0 (got $rc)" "$rc"; said "already decided elsewhere on o/r#5:"; said "their answer: - Pick A or B?: B (other)"; lines "$A" 0

start section
printf '## Design\n\nDesign status: approved (d)\n' > "$tmp/design"
run add o/r#5 --append-section "$tmp/design"; rm "$tmp/design"
run send
ok "the section is stored with the answer (rc $rc)" "$rc"; lines "Design status: approved (d)" 1

start drop
run add o/r#5 --decision "$A"
id="$(bash "$scripts/answers.sh" pending | cut -f1)"
run drop "$id"; said "dropped: o/r#5: $A"; pending 0
run drop "$id"; ok "unknown id fails" "$([ "$rc" -eq 1 ]; echo $?)"
run add o/r#5; ok "no answer is bad arguments" "$([ "$rc" -eq 2 ]; echo $?)"

# What another session did between the read and the write (optivem/claude-skills#1032): a stub that serves the issue
# as GitHub does, from $STUB_DIR/body, $STUB_DIR/state-<N> and $STUB_DIR/comments.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
method=GET file="" filter="" path="" paginate=false
while [ $# -gt 0 ]; do
  case "$1" in
    -X) method="$2"; shift 2 ;; -F) file="${2#body=@}"; shift 2 ;; --jq) filter="$2"; shift 2 ;;
    api) shift ;; --paginate) paginate=true; shift ;; *) path="$1"; shift ;;
  esac
done
if [ "$method" = PATCH ]; then cp "$file" "$STUB_DIR/body"; echo x >> "$STUB_DIR/patches"; exit 0; fi
state() { cat "$STUB_DIR/state-$1" 2>/dev/null || echo open; }
case "$path" in
  *"/issues?state=closed"*)
    for f in "$STUB_DIR"/state-*; do [ -e "$f" ] && printf '{"number":%s,"state_reason":"duplicate"}\n' "${f##*-}"; done \
      | jq -s . | jq -r "$filter"
    # A second page, as GitHub gives it: only to a call that asks for every page.
    ! $paginate || [ ! -f "$STUB_DIR/page2" ] || jq -r "$filter" < "$STUB_DIR/page2" ;;
  */comments) jq -r "$filter" <"$STUB_DIR/comments" ;;
  *) n="${path##*/}"
    jq -n --rawfile b "$STUB_DIR/body" --arg s "$(state "$n")" --argjson c "$(jq length "$STUB_DIR/comments")" \
      --arg u "https://github.com/o/r/issues/$n" '{html_url: $u, title: "T", body: $b, state: $s, comments: $c,
        state_reason: (if $s == "closed" then "duplicate" else null end)}' | jq -r "$filter" ;;
esac
SH
fp() { out="$(bash "$scripts/fingerprints.sh" "$@" 2>&1)"; rc=$?; }
reread() { start "$1"; rm -rf "$OPTIVEM_SEEN_DIR" "$STUB_DIR"/state-* "$STUB_DIR/page2"; unset OPTIVEM_SEEN_SCOPE; echo '[]' > "$STUB_DIR/comments"; }

reread changed-between-read-and-write
fp note o/r#5; said "noted o/r#5"
printf 'Another session replaced the body.\n- [ ] Pick A or B?\n\n## Decisions\n' > "$STUB_DIR/body"
run add o/r#5 --decision "$A" --tick "Pick A or B?"; run send
ok "send fails: the answer waits (rc $rc)" "$([ "$rc" = 1 ]; echo $?)"; said "changed since it was read"
patches 0; pending 1; lines "$A" 0
fp note o/r#5; run send
ok "written once the ticket is read again (rc $rc)" "$rc"; lines "$A" 1; pending 0

reread own-writes-are-no-change
fp note o/r#5
echo '[{"id":1,"body":"In run o/home#9"}]' > "$STUB_DIR/comments"
run add o/r#5 --decision "$A" --tick "Pick A or B?"; run add o/r#5 --decision "- Name it?: x (d)" --tick "Name it?"; run send
ok "both written: the In run comment and our first write are no change (rc $rc)" "$rc"; patches 2; pending 0
fp check o/r#5; ok "same after our writes (rc $rc: $out)" "$([ "$rc" = 0 ] && [ "$out" = "same o/r#5" ]; echo $?)"
echo '[{"id":2,"body":"I disagree"}]' > "$STUB_DIR/comments"
fp check o/r#5; ok "a person's comment is a change (rc $rc: $out)" "$([ "$rc" = 3 ] && [ "$out" = "changed o/r#5" ]; echo $?)"

reread closed-elsewhere
fp note o/r#5; echo closed > "$STUB_DIR/state-5"
run add o/r#5 --decision "$A" --tick "Pick A or B?"; run send
ok "nothing left to send (rc $rc)" "$rc"; said "closed elsewhere: o/r#5 (duplicate): answer not written: $A"; patches 0; pending 0

reread another-ticket-closed-elsewhere
fp note o/r#5; fp note o/r#6; echo closed > "$STUB_DIR/state-6"
run add o/r#5 --decision "$A" --tick "Pick A or B?"; run send
said "closed elsewhere: o/r#6 (duplicate): drop its remaining questions"
run send; ok "said once" "$([[ "$out" != *"o/r#6"* ]]; echo $?)"

reread never-noted-and-open
run add o/r#5 --decision "$A"; run send
ok "written (rc $rc)" "$rc"; said "o/r#5 was written without comparing: it was never noted"; lines "$A" 1; pending 0

reread never-noted-and-closed
echo closed > "$STUB_DIR/state-5"
run add o/r#5 --decision "$A"; run send
ok "nothing left to send (rc $rc)" "$rc"; said "closed elsewhere: o/r#5 (duplicate): answer not written: $A"; patches 0; pending 0

reread closed-on-the-second-page
fp note o/r#6; echo '[{"number":6,"state_reason":"completed"}]' > "$STUB_DIR/page2"
fp gone; ok "found on page 2 (rc $rc: $out)" "$([ "$out" = "closed o/r#6 completed" ]; echo $?)"

reread each-session-is-told-itself
export OPTIVEM_SEEN_SCOPE=s1; fp note o/r#6; export OPTIVEM_SEEN_SCOPE=s2; fp note o/r#6
echo closed > "$STUB_DIR/state-6"
export OPTIVEM_SEEN_SCOPE=s1; run add o/r#5 --decision "$A"; run send --background
export OPTIVEM_SEEN_SCOPE=s2; run send
said "closed elsewhere: o/r#6 (duplicate): drop its remaining questions"
# The other session may be over (a /clear, a crash) with nobody else to say it: shown here too, as another session's,
# once, and still there for that session if it lives.
said "from another session on this computer: note: o/r#5 was written without comparing"
run send; ok "another session's line is said once" "$([[ "$out" != *"o/r#5"* ]]; echo $?)"
export OPTIVEM_SEEN_SCOPE=s1; run add o/r#5 --decision "- Name it?: x (d)"
said "closed elsewhere: o/r#6"; said "o/r#5 was written without comparing"

reread the-answer-of-a-cleared-session-is-not-lost-silently
export OPTIVEM_SEEN_SCOPE=s1; fp note o/r#5; echo closed > "$STUB_DIR/state-5"
run add o/r#5 --decision "$A"; run send --background
export OPTIVEM_SEEN_SCOPE=s3; run send
said "from another session on this computer: closed elsewhere: o/r#5 (duplicate): answer not written: $A"
export OPTIVEM_SEEN_SCOPE=; run send
said "from another session on this computer: closed elsewhere: o/r#5 (duplicate): answer not written: $A"
touch -d '-2 days' "$OPTIVEM_ANSWERS_DIR/report-s1"; export OPTIVEM_SEEN_SCOPE=s4; run send; said "answer not written: $A"
export OPTIVEM_SEEN_SCOPE=s5; run send; ok "a day old and shown: cleared" "$([[ "$out" != *"o/r#5"* ]]; echo $?)"

reread an-answer-is-compared-with-its-own-session
export OPTIVEM_SEEN_SCOPE=s1; fp note o/r#5; run add o/r#5 --decision "$A" --tick "Pick A or B?"
printf 'Changed.\n- [ ] Pick A or B?\n\n## Decisions\n' > "$STUB_DIR/body"
export OPTIVEM_SEEN_SCOPE=s2; fp note o/r#5; run send
ok "not written on the other session's read (rc $rc)" "$([ "$rc" = 1 ]; echo $?)"; said "fingerprints.sh note --scope s1 o/r#5"; patches 0
fp note --scope s1 o/r#5; run send
ok "written once noted for it (rc $rc: $out)" "$rc"; lines "$A" 1; pending 0

reread unreadable
fp check o/r#5; ok "never noted is not 'same' (rc $rc)" "$([ "$rc" = 1 ]; echo $?)"
fp note o/r#5; printf '#!/usr/bin/env bash\necho "gh: HTTP 500" >&2; exit 1\n' > "$tmp/bin/gh"
fp check o/r#5; ok "a failed read is an error (rc $rc)" "$([ "$rc" = 1 ] && [[ "$out" != *same* ]]; echo $?)"
run add o/r#5 --decision "$A"; run send
ok "the answer is kept (rc $rc)" "$([ "$rc" = 1 ]; echo $?)"; pending 1

echo "answers: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
