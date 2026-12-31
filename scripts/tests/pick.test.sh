#!/usr/bin/env bash
# Tests for scripts/pick.sh (optivem/claude-skills#1085): two computers on one ready queue, with run-clash.sh and
# similar.sh real and GitHub stubbed: `gh`, gh-optivem.sh, priority.sh, prework.sh, run-ticket.sh, and ticket-lock.sh
# by one file per lock (its own atomicity: ticket-lock.test.sh). Cases: no overlap, a shared file, a blocker, a missing
# `Touches:` line, an ignored path, a ticket added between two rounds, similar ones first, --check, the choosing lock
# held and released on a failure.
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
  take) [ ! -f "$f" ] || [ "$(cat "$f")" = "$run" ] || { echo "optivem: $t is locked by run $(cat "$f")" >&2; exit 4; }
    echo "$run" > "$f"; [ ! -f "$STUB/takefail-${t##*#}" ] || exit 1 ;;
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

echo "pick: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
