#!/usr/bin/env bash
# Tests for triage-set.sh (optivem/claude-skills#420) with `gh` stubbed: the anchor is the last triage pass, whatever
# implement run started since (optivem/claude-skills#950); a full pass when the last full pass is over 7 days old, never recorded, or the
# variable is unreadable; `record` writes the variable (create, then update). No network.
# Run: bash scripts/tests/triage-set.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin" "$tmp/clone"
export HOME="$tmp/home"; mkdir -p "$HOME"
git -C "$tmp/clone" init -q && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

# gh stub: $STUB_VAR the variable's value (empty: 404; "ERR": HTTP 500), $STUB_IMPL the newest Implement run's
# created_at (empty: none); writes are logged to $tmp/writes.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"actions/variables/OPTIVEM_LAST_TRIAGE"*"--jq"*)
    [ "${STUB_VAR:-}" != ERR ] || { echo "gh: boom (HTTP 500)" >&2; exit 1; }
    [ -n "${STUB_VAR:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    echo "$STUB_VAR" ;;
  *"-X PATCH"*|*"-X POST"*) echo "$args" >> "$TMP_WRITES" ;;
  *"search/issues"*) [ -z "${STUB_IMPL:-}" ] || echo "$STUB_IMPL" ;;
  *) echo "gh stub: unexpected: $args" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"; export TMP_WRITES="$tmp/writes"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
anchor() { out="$(bash "$scripts/triage-set.sh" anchor -C "$tmp/clone" --now 2026-12-08T12:00:00Z "$@" 2>"$tmp/err")"; rc=$?; }
has() { grep -qxF "$1" <<<"$out"; }

export STUB_VAR="" STUB_IMPL=""
anchor; ok "never recorded: full ($out)" "$(has mode=full; echo $?)"
export STUB_VAR=ERR
anchor; ok "unreadable: full, exit 0 ($rc $out)" "$([ "$rc" -eq 0 ] && has mode=full; echo $?)"
export STUB_VAR="garbage,x"
anchor; ok "malformed: full" "$(has mode=full; echo $?)"
export STUB_VAR="2026-12-08T09:00:00Z,"
anchor; ok "no full pass recorded: full" "$(has mode=full; echo $?)"
export STUB_VAR="2026-12-08T09:00:00Z,2026-11-20T09:00:00Z"
anchor; ok "full pass over 7 days old: full" "$(has mode=full; echo $?)"
export STUB_VAR="2026-12-08T09:00:00Z,2026-12-03T09:00:00Z" STUB_IMPL=""
anchor; ok "recent full pass, no implement run: incremental since the last pass" "$(has mode=incremental && has 'anchor=last triage pass' && has since=2026-12-08T09:00:00Z; echo $?)"
export STUB_IMPL="2026-12-08T06:00:00Z"
anchor; ok "older implement run: the triage pass stays the anchor" "$(has 'anchor=last triage pass'; echo $?)"
export STUB_IMPL="2026-12-08T10:30:00Z"
anchor; ok "newer implement run: the last triage pass stays the anchor (optivem/claude-skills#950) ($out)" "$(has 'anchor=last triage pass' && has since=2026-12-08T09:00:00Z; echo $?)"
anchor --tracking o/h; ok "--tracking is gone (optivem/claude-skills#967) ($rc)" "$([ "$rc" -eq 2 ]; echo $?)"

# triage.fullPassDays (optivem/claude-skills#548): the setting moves the weekly full pass
mkdir -p "$tmp/clone/.claude"
export STUB_VAR="2026-12-08T09:00:00Z,2026-12-03T09:00:00Z" STUB_IMPL=""
echo '{"triage":{"fullPassDays":3}}' > "$tmp/clone/.claude/optivem.json"
anchor; ok "fullPassDays 3: a full pass 5 days old is due ($out)" "$(has mode=full && grep -q 'over 3 days old' <<<"$out"; echo $?)"
echo '{"triage":{"fullPassDays":30}}' > "$tmp/clone/.claude/optivem.json"
export STUB_VAR="2026-12-08T09:00:00Z,2026-11-20T09:00:00Z"
anchor; ok "fullPassDays 30: a full pass 18 days old is not due yet" "$(has mode=incremental; echo $?)"
echo '{"triage":{"fullPassDays":"often"}}' > "$tmp/clone/.claude/optivem.json"
anchor; ok "a bad fullPassDays is an error naming the setting (rc $rc)" "$([ "$rc" -ne 0 ] && grep -q 'fullPassDays' "$tmp/err"; echo $?)"
rm "$tmp/clone/.claude/optivem.json"

: > "$tmp/writes"; export STUB_VAR=""
out="$(bash "$scripts/triage-set.sh" record -C "$tmp/clone" --full --listed 2026-12-08T12:00:00Z 2>&1)"
ok "record --full, none yet: POST with both times ($out)" "$(grep -q -- '-X POST' "$tmp/writes" && has recorded=2026-12-08T12:00:00Z,2026-12-08T12:00:00Z; echo $?)"
: > "$tmp/writes"; export STUB_VAR="2026-12-08T09:00:00Z,2026-12-03T09:00:00Z"
out="$(bash "$scripts/triage-set.sh" record -C "$tmp/clone" --pass --listed 2026-12-08T12:00:00Z 2>&1)"
ok "record --pass: PATCH, the full time kept ($out)" "$(grep -q -- '-X PATCH' "$tmp/writes" && has recorded=2026-12-08T12:00:00Z,2026-12-03T09:00:00Z; echo $?)"

# The pass time is when the issues were listed, not when the pass ended (optivem/claude-skills#967): a ticket changed
# while the pass ran (10:30, between the listing at 10:00 and the record at 12:00) is in the next triage set.
export STUB_VAR="2026-12-08T09:00:00Z,2026-12-03T09:00:00Z"
listed="$(bash "$scripts/triage-set.sh" anchor -C "$tmp/clone" --now 2026-12-08T10:00:00Z | sed -n 's/^listed=//p')"
ok "anchor prints the listing time ($listed)" "$([ "$listed" = 2026-12-08T10:00:00Z ]; echo $?)"
: > "$tmp/writes"
out="$(bash "$scripts/triage-set.sh" record -C "$tmp/clone" --pass --listed 2026-12-08T10:00:00Z --now 2026-12-08T12:00:00Z 2>&1)"
ok "record --pass stores the listing time ($out)" "$(has recorded=2026-12-08T10:00:00Z,2026-12-03T09:00:00Z; echo $?)"
export STUB_VAR="${out#recorded=}"
anchor; since="$(sed -n 's/^since=//p' <<<"$out")"
ok "a ticket changed during the pass is after the next since ($since)" "$([ -n "$since" ] && [[ 2026-12-08T10:30:00Z > "$since" ]]; echo $?)"
out="$(bash "$scripts/triage-set.sh" record -C "$tmp/clone" --pass 2>&1)"; rc=$?
ok "record without --listed is refused ($rc: $out)" "$([ "$rc" -eq 2 ] && grep -q -- '--listed' <<<"$out"; echo $?)"

# fresh (optivem/claude-skills#848): a ticket no commit since its filing touches (its named files, or any commit when it
# names none) is printed; one a later commit touched is not. Local git only: the gh stub fails on any call.
f="$tmp/fresh"; mkdir -p "$f"; git -C "$f" init -q
gc() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git -C "$f" -c user.name=t -c user.email=t@t commit -q -m "$2"; }
mkdir -p "$f/scripts" "$f/docs"; echo a > "$f/scripts/a.sh"; echo b > "$f/docs/b.md"
git -C "$f" add -A; gc 2026-12-01T10:00:00Z base
echo a2 > "$f/scripts/a.sh"; git -C "$f" add -A; gc 2026-12-05T10:00:00Z "touch a"
git -C "$f" update-ref refs/remotes/origin/main HEAD
jq -nc '{number:1, created_at:"2026-12-03T00:00:00Z", body:"Touches: scripts/a.sh."}' > "$tmp/list"
jq -nc '{number:2, created_at:"2026-12-03T00:00:00Z", body:"Touches: docs/b.md, see https://github.com/o/r/blob/main/scripts/a.sh"}' >> "$tmp/list"
jq -nc '{number:3, created_at:"2026-12-03T00:00:00Z", body:"No paths here, see o/r#4."}' >> "$tmp/list"
jq -nc '{number:4, created_at:"2026-12-06T00:00:00Z", body:"Nothing named."}' >> "$tmp/list"
jq -nc '{number:5, created_at:"2026-12-03T00:00:00Z", body:"Touches: scripts/*.sh"}' >> "$tmp/list"
jq -nc '{number:6, created_at:"2026-12-06T00:00:00Z", body:"x", outside:true}' >> "$tmp/list"
out="$(bash "$scripts/triage-set.sh" fresh -C "$f" --list "$tmp/list" --ref origin/main 2>&1)"; rc=$?
nums="$(grep -oE '^fresh #[0-9]+' <<<"$out" | tr '\n' ' ')"
ok "fresh: #2 (its file untouched) and #4 (no commit since) only ($rc: $out)" "$([ "$rc" -eq 0 ] && [ "$nums" = "fresh #2 fresh #4 " ]; echo $?)"
out="$(bash "$scripts/triage-set.sh" fresh -C "$f" --list "$tmp/list" --ref origin/main --only "1,2" 2>&1)"
ok "fresh --only: just the named numbers ($out)" "$([ "$(grep -c '^fresh' <<<"$out")" -eq 1 ] && grep -q '^fresh #2 ' <<<"$out"; echo $?)"
out="$(bash "$scripts/triage-set.sh" fresh -C "$f" --list "$tmp/list" --ref origin/nope 2>&1)"; rc=$?
ok "fresh: a missing ref fails ($rc)" "$([ "$rc" -eq 1 ]; echo $?)"

# cost (optivem/claude-skills#946): said only for 10 or more In review tickets; one with an open line needs a code read.
for i in $(seq 1 12); do jq -nc --argjson n "$i" '{number: $n}'; done > "$tmp/inrev"
{ echo "reviewed #1 abc1234 2/2"; echo "met #1 a | evidence: b"; echo "reviewed #2 abc1234 1/2"; echo "unreviewed #3 no review record"; } > "$tmp/checked"
cost() { out="$(bash "$scripts/triage-set.sh" cost -C "$f" --in-review "$tmp/inrev" --checked "$tmp/checked" "$@" 2>&1)"; rc=$?; }
cost; ok "cost: 12 In review, 1 from its record, 11 to read ($rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = "cost: 12 In review tickets: 1 close from their recorded review, 11 need a code read, about 121k tokens" ]; echo $?)"
cost --only "1 2 3"; ok "cost: fewer than 10 of the set: no output ($rc: $out)" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"
mkdir -p "$f/.github/workflows"; echo 'run: gh optivem tickets acceptance --done' > "$f/.github/workflows/deploy.yml"; git -C "$f" add -A; gc 2026-12-07T10:00:00Z deploy
cost; ok "cost: names the repo's own step that closes tickets ($out)" "$(grep -qx 'close-step: .github/workflows/deploy.yml' <<<"$out"; echo $?)"

# set (optivem/claude-skills#1042): the triage set of a repo, each ticket marked. The other scripts are stubs that end
# every line with CR LF (as jq does on Windows); fresh runs for real on a local repo.
s="$tmp/set"; mkdir -p "$s/stub"; git -C "$s" init -q; git -C "$s" remote add origin https://github.com/o/r.git
sc() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git -C "$s" -c user.name=t -c user.email=t@t commit -q -m "$2"; }
mkdir -p "$s/src" "$s/docs"; echo a > "$s/src/a.sh"; echo b > "$s/docs/b.md"; git -C "$s" add src docs; sc 2026-12-01T10:00:00Z base
echo a2 > "$s/src/a.sh"; git -C "$s" add src; sc 2026-12-07T10:00:00Z "touch a"
git -C "$s" update-ref refs/remotes/origin/main HEAD
t() { jq -nc --argjson n "$1" --arg u "$2" --arg b "$3" --argjson o "${4:-false}" '{number: $n, created_at: "2026-12-03T00:00:00Z", updated_at: $u, body: $b, outside: $o}'; }
new=2026-12-08T10:00:00Z old=2026-12-04T00:00:00Z
{ t 1 $new "Touches: src/a.sh"; t 2 $new "Touches: docs/b.md"; t 3 $new x true; t 4 $new "Touches: docs/b.md"
  t 5 $old "Touches: docs/b.md"; t 6 $old "Touches: docs/b.md"; t 7 $new "Touches: docs/b.md"; t 8 $new "Touches: docs/b.md"; } > "$s/issues"
cat > "$s/stub/priority" <<'SH'
[ -z "${STUB_FAIL_LIST:-}" ] || { echo "boom" >&2; exit 1; }
while [ "$1" != --out ]; do shift; done
cp "$STUB_ISSUES" "$2"
SH
printf '%s\n' 'printf "ref=origin/main behind=%s\r\n#6\tabc1234 x\r\n#8\tabc1234 y\r\n" "${STUB_BEHIND:-0}"' > "$s/stub/map"
printf '%s\n' 'printf "{\"number\":7,\"questions\":[]}\r\n{\"number\":8,\"questions\":[]}\r\n"' > "$s/stub/prints"
printf '%s\n' '[ -z "${STUB_FAIL_PROG:-}" ] || exit 1; printf "live o/r#4 - held by a run - t\r\n"' > "$s/stub/prog"
export STUB_ISSUES="$s/issues" OPTIVEM_PRIORITY_SH="$s/stub/priority" OPTIVEM_COMMIT_MAP_SH="$s/stub/map"
export OPTIVEM_FINGERPRINTS_SH="$s/stub/prints" OPTIVEM_IN_PROGRESS_SH="$s/stub/prog"
export STUB_VAR="2026-12-05T00:00:00Z,2026-12-03T09:00:00Z"
tset() { bash "$scripts/triage-set.sh" set -C "$s" --scratch "$s/scratch" --now 2026-12-08T12:00:00Z >"$s/out" 2>"$tmp/err"; rc=$?; out="$(cat "$s/out")"; }
tset
got="$(grep '^ticket ' <<<"$out" | sed 's/^ticket //' | tr '\n' ';')"
want="#1 read;#2 fresh;#3 outside;#4 in-flight;#6 read;#8 read;"
ok "set: changed, less unchanged, plus named by a commit, each marked ($rc: $got $(cat "$tmp/err"))" "$([ "$rc" -eq 0 ] && [ "$got" = "$want" ]; echo $?)"
ok "set: counts ($out)" "$(has 'set=6 read=3 fresh=1 outside=1 in-flight=1 unchanged=1 labels-only=1' && has 'numbers=1 2 3 4 6 8' && has 'classify=1 2 6 8'; echo $?)"
ok "set: anchor, list and map lines" "$(has mode=incremental && has since=2026-12-05T00:00:00Z && has "list=$s/scratch/o-r.list.jsonl" && [ -s "$s/scratch/o-r.map.txt" ]; echo $?)"
ok "set: no CR in the output or the map" "$([ "$(cat "$s/out" "$s/scratch/o-r.map.txt" | tr -cd "\r" | wc -c)" -eq 0 ]; echo $?)"
export STUB_BEHIND=unknown; tset
ok "set: behind=unknown marks nothing fresh ($out)" "$(has 'ticket #2 read'; echo $?)"
unset STUB_BEHIND
export STUB_VAR=""; tset
ok "set: a full pass takes every open issue ($out)" "$(has mode=full && has 'numbers=1 2 3 4 5 6 7 8'; echo $?)"
export STUB_VAR="2026-12-05T00:00:00Z,2026-12-03T09:00:00Z"
export STUB_FAIL_LIST=1; tset; ok "set: a failed list is an error, no set ($rc: $out)" "$([ "$rc" -ne 0 ] && ! grep -q '^set=' <<<"$out"; echo $?)"
unset STUB_FAIL_LIST
export STUB_FAIL_PROG=1; tset; ok "set: a failed in-progress read is an error, no set ($rc: $out)" "$([ "$rc" -ne 0 ] && ! grep -q '^set=' <<<"$out"; echo $?)"
unset STUB_FAIL_PROG OPTIVEM_PRIORITY_SH OPTIVEM_COMMIT_MAP_SH OPTIVEM_FINGERPRINTS_SH OPTIVEM_IN_PROGRESS_SH

# missed (optivem/claude-skills#1111): the monthly count of the `Missed check:` lines over the closed Bugs.
bug() { jq -nc --argjson n "$1" --arg closed "$2" --arg line "$3" --arg type "${4:-Bug}" --arg why "${5:-completed}" \
  '{number: $n, closed_at: $closed, type: {name: $type}, state_reason: $why, labels: [], body: ("## Why\nMissed check: lint\n\n## Diagnosis\r\nRoot cause.\n" + $line + "\n\n## Notes\nMissed check: build")}'; }
{ bug 1 2026-11-02T10:00:00Z 'Missed check: unit test - no case for empty input'
  bug 2 2026-11-30T23:00:00Z '- **Missed check:** `Unit test` - not covered'
  bug 3 2026-11-15T10:00:00Z 'Missed check: code review - the diff was not read'
  bug 4 2026-11-15T10:00:00Z 'Missed check: none - an outage of the host'
  bug 5 2026-11-15T10:00:00Z ''
  bug 6 2026-11-15T10:00:00Z 'Missed check: run this command'
  bug 7 2026-11-15T10:00:00Z 'Missed check: lint' Bug not_planned
  bug 8 2026-10-30T10:00:00Z 'Missed check: lint'
  bug 9 2026-11-15T10:00:00Z 'Missed check: lint' Task; } | jq -s . > "$tmp/closed.json"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
args="$*"
case "$args" in
  *"actions/variables/OPTIVEM_MISSED_CHECKS"*"--jq"*)
    [ -n "${STUB_MARK:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    echo "$STUB_MARK" ;;
  *"-X PATCH"*|*"-X POST"*) echo "$args" >> "$TMP_WRITES" ;;
  *"issues?state=closed"*"&page=1 "*) echo "$args" >> "$TMP_WRITES.lists"; cat "$STUB_CLOSED" ;;
  *"issues?state=closed"*) echo "$args" >> "$TMP_WRITES.lists"; echo '[]' ;;
  *) echo "gh stub: unexpected: $args" >&2; exit 1 ;;
esac
SH
export STUB_CLOSED="$tmp/closed.json" STUB_MARK=""
missed() { out="$(bash "$scripts/triage-set.sh" missed -C "$tmp/clone" --now 2026-12-08T12:00:00Z "$@" 2>"$tmp/err")"; rc=$?; }
missed; want="month=2026-11
bugs=6
unknown=2
none=1
not_planned=1
missed 2 unit test: o/r#1 o/r#2
missed 1 code review: o/r#3
weakest=unit test"
ok "missed: counts last month's Bugs, unknown named ($rc: $out $(cat "$tmp/err"))" "$([ "$rc" -eq 0 ] && [ "$out" = "$want" ]; echo $?)"
ok "missed: one wave of 12 pages a repo" "$([ "$(wc -l < "$TMP_WRITES.lists")" -eq 12 ]; echo $?)"
export STUB_MARK=2026-11; : > "$TMP_WRITES.lists"
missed; ok "missed: month already counted: no list call ($out)" "$([ "$out" = done=2026-11 ] && [ ! -s "$TMP_WRITES.lists" ]; echo $?)"
export STUB_MARK=2026-10; missed; ok "missed: a month has passed: counted again" "$(has month=2026-11; echo $?)"
: > "$TMP_WRITES"; missed --record 2026-11
ok "missed: --record updates the variable ($out)" "$([ "$out" = recorded=2026-11 ] && grep -q 'PATCH.*OPTIVEM_MISSED_CHECKS.*value=2026-11' "$TMP_WRITES"; echo $?)"
export STUB_MARK=""; : > "$TMP_WRITES"; missed --record 2026-11
ok "missed: --record creates the variable" "$(grep -q 'POST.*OPTIVEM_MISSED_CHECKS' "$TMP_WRITES"; echo $?)"
missed --record november; ok "missed: a bad month is refused ($rc)" "$([ "$rc" -eq 2 ]; echo $?)"

printf 'triage-set.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
