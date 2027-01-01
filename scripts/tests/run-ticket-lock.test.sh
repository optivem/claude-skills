#!/usr/bin/env bash
# Tests for the ticket locks of refine and triage runs (optivem/claude-skills#1032): `run-ticket.sh lock`, `release`,
# `others`, `waiting` and `resumed`, and the release at tick, close and dead. No network.
# Run: bash scripts/tests/run-ticket-lock.test.sh
# Covers: scripts/run-ticket.sh scripts/ticket-lock.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME/.claude" "$tmp/bin"
export PATH="$tmp/bin:$PATH" OPTIVEM_GHO_SH="$tmp/gho.sh"
unset CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID CLAUDE_PID
printf 'case "$*" in *" status "*) echo Backlog ;; esac\n' > "$tmp/gho.sh"
git init -q "$tmp/clone" && git -C "$tmp/clone" remote add origin https://github.com/o/r.git
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { out="$(bash "$scripts/run-ticket.sh" -C "$tmp/clone" "$@" 2>"$tmp/err")"; rc=$?; }

# The ticket locks of refine and triage runs (optivem/claude-skills#1032): the real ticket-lock.sh over a local bare
# repo (ticket-lock-stub.sh), and a gh stub with one JSON file per issue.
export I="$tmp/issues" LOCK_GIT="$tmp/locks.git" LOCK_STUB="$scripts/tests/ticket-lock-stub.sh" OPTIVEM_SEEN_DIR="$tmp/seen"
export OPTIVEM_ANSWERS_DIR="$tmp/answers"
unset OPTIVEM_SEEN_SCOPE
mkdir -p "$I"; printf '{"homeRepo":"o/hq"}' > "$HOME/.claude/optivem.json"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac
method=GET filter="" path="" body="" state=""
while [ $# -gt 0 ]; do
  case "$1" in
    -X) method="$2"; shift 2 ;; --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;;
    -f) case "$2" in body=*) body="${2#body=}"; [ "$method" != GET ] || method=POST ;; state=*) state="${2#state=}" ;; esac; shift 2 ;;
    *) path="$1"; shift ;;
  esac
done
out() { jq -r "$filter"; }
file() { local p="${path#repos/}"; p="${p%%/comments*}"; echo "$I/$(sed 's|/issues/|_|; s|/|_|' <<<"$p").json"; }
edit() { local f; f="$(file)"; jq "$@" "$f" > "$f.new" && mv "$f.new" "$f"; }
now="${STUB_NOW:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
case "$method $path" in
  "GET user") echo me ;;
  "GET repos/o/hq/issues?state=open"*)
    for f in "$I"/o_hq_*.json; do jq -c 'select(.state == "open")' "$f"; done | jq -s . | jq -c "$filter" ;;
  "GET repos/"*"/comments"*) jq '.comments' "$(file)" | out ;;
  "POST repos/"*"/comments") edit --arg b "$body" --arg t "$now" '.comments += [{body: $b, created_at: $t, updated_at: $t}]' ;;
  "PATCH repos/"*) [ -z "${STUB_PATCH_FAIL:-}" ] || { echo "gh: HTTP 500" >&2; exit 1; }
    [ -z "$body" ] || edit --arg b "$body" '.body = $b'; [ -z "$state" ] || edit --arg s "$state" '.state = $s' ;;
  "GET repos/"*/issues/*) [ -z "${STUB_NOTE_FAIL:-}" ] || [[ "$filter" != *state_reason* ]] || { echo "gh: HTTP 500" >&2; exit 1; }
    jq '.comments = (.comments | length)' "$(file)" | out ;;
  "GET repos/"*) echo private ;;
  *) echo "gh stub: unexpected $method $path" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
issue() { jq -n --arg b "${3:-}" --arg c "${4:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" --argjson n "$2" \
  '{number: $n, title: "T", state: "open", body: $b, comments: [], created_at: $c}' > "$I/${1/\//_}_$2.json"; }
runs() { rm -rf "$I" "$LOCK_GIT" "$OPTIVEM_SEEN_DIR"; mkdir -p "$I"; git init -q --bare "$LOCK_GIT"
  for n in 1 2 3; do issue o/r "$n"; done
  issue o/hq 100 $'Run kind: refine\nComputer: pc-a\nStarted: 2026-12-09T10:00:00Z\n\n## Tickets\n'
  issue o/hq 101 $'Run kind: triage\nComputer: pc-b\nStarted: 2026-12-09T11:00:00Z\nRepos: o/r\n\n## Tickets\n'; }
old=2020-01-01T00:00:00Z
# A lock of run $2 on o/r#$1, last renewed long ago.
plant() {
  local tree sha blob
  blob="$(printf optivem-lock | git --git-dir="$LOCK_GIT" hash-object -w --stdin)"
  tree="$(printf '100644 blob %s\tlock\n' "$blob" | git --git-dir="$LOCK_GIT" mktree)"
  sha="$(printf 'tree %s\nauthor t <t@t> 0 +0000\ncommitter t <t@t> 0 +0000\n\noptivem-lock\nrun: %s\ncomputer: pc-a\nlogin: me\ntaken: %s\nrenewed: %s\n' "$tree" "$2" "$old" "$old" \
    | git --git-dir="$LOCK_GIT" hash-object -t commit -w --stdin)"
  git --git-dir="$LOCK_GIT" update-ref "refs/optivem/locks/ticket-$1/1" "$sha"
}
holder() { bash "$scripts/ticket-lock.sh" read "o/r#$1" | awk '$1 == "held" { print $NF }'; }

case="two runs with overlapping tickets"; runs
run lock o/hq#100 o/r#1 o/r#2
ok "both locked (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ "$out" = $'locked o/r#1\nlocked o/r#2' ]; echo $?)"
ok "on the run's checklist" "$(jq -r .body "$I/o_hq_100.json" | grep -qx -- '- \[ \] o/r#2'; echo $?)"
run lock o/hq#101 o/r#2 o/r#3
ok "the shared one is held, the other locked (got $rc: $out)" "$([ "$rc" = 0 ] && grep -q '^held o/r#2 by o/hq#100 (me on .*) since 2' <<<"$out" && grep -qx 'locked o/r#3' <<<"$out"; echo $?)"
ok "the holder keeps it" "$([ "$(holder 2)" = o/hq#100 ]; echo $?)"
run others --self o/hq#101 --repos o/r
ok "names the other run, computer and start (got $out)" "$([ "$out" = 'other o/hq#100 refine live 2026-12-09T10:00:00Z pc-a' ]; echo $?)"
run others --self o/hq#100 --repos o/r
ok "a run with no ticket yet is found by its repos (got $out)" "$([[ "$out" == 'other o/hq#101 triage live '* ]]; echo $?)"
run others --self o/hq#100 --repos o/elsewhere; ok "another repo's run is not named (got $out)" "$([ -z "$out" ]; echo $?)"
run tick o/hq#100 o/r#1 "moved to ready"
ok "tick releases the lock (got $rc: $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 1)" ] && [ "$(holder 2)" = o/hq#100 ]; echo $?)"
run close o/hq#100 --failed "stopped"
ok "a run that stopped releases the rest (got $rc: $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 2)" ]; echo $?)"
run close o/hq#101 --summary done
ok "a finished run releases them (got $rc: $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 3)" ]; echo $?)"

case="a dead run holds nothing"; runs
issue o/hq 100 $'Run kind: refine\nComputer: pc-a\n\n## Tickets\n' "$old"; plant 2 o/hq#100
run others --self o/hq#101 --repos o/r; ok "not named (got $out)" "$([ -z "$out" ]; echo $?)"
run lock o/hq#101 o/r#2
ok "its ticket is taken (got $rc: $out)" "$([ "$out" = 'locked o/r#2' ] && [ "$(holder 2)" = o/hq#101 ]; echo $?)"

case="waiting for the user keeps the lock"; runs
issue o/hq 100 $'Run kind: refine\nComputer: pc-a\n\n## Tickets\n- [ ] o/r#2\n' "$old"; plant 2 o/hq#100
STUB_NOW="$old" run waiting o/hq#100
run lock o/hq#101 o/r#2
ok "held past runStaleHours (got $out)" "$([[ "$out" == 'held o/r#2 by o/hq#100 '* ]]; echo $?)"
run dead
ok "dead says it waits (got $out)" "$(grep -q '^paused o/hq#100 .*waits for the user' <<<"$out"; echo $?)"
run dead --run o/hq#100 --abandon --apply
ok "abandoned: closed, lock released (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && grep -qx 'closed o/hq#100' <<<"$out" && [ -z "$(holder 2)" ]; echo $?)"
runs; run waiting o/hq#100; run resumed o/hq#100
ok "resumed: no longer paused" "$(jq -r '.comments[-1].body' "$I/o_hq_100.json" | grep -q '^Resumed: '; echo $?)"

case="an unreadable lock is never free"; runs
STUB_LOCK_FAIL=read run lock o/hq#100 o/r#1
ok "exit 1, failed, not locked (got $rc: $out)" "$([ "$rc" = 1 ] && [[ "$out" == 'failed o/r#1 '* ]] && [ -z "$(holder 1)" ]; echo $?)"
case="a closed ticket is not locked"; runs
jq '.state = "closed"' "$I/o_r_1.json" > "$I/x" && mv "$I/x" "$I/o_r_1.json"
run lock o/hq#100 o/r#1; ok "says closed (got $out)" "$([ "$out" = 'closed o/r#1' ] && [ -z "$(holder 1)" ]; echo $?)"
case="run tickets off: a run id that is no ref"; runs
run lock refine-s1 o/r#1; ok "locked (got $rc: $out $(cat "$tmp/err"))" "$([ "$out" = 'locked o/r#1' ]; echo $?)"
run release refine-s1 o/r#1; ok "released (got $rc: $out)" "$([ "$rc" = 0 ] && [ -z "$(holder 1)" ]; echo $?)"

body() { jq -r .body "$I/o_hq_$1.json"; }
case="a resumed session takes its run over"; runs
issue o/hq 100 $'Run kind: refine\nSession: s1\nComputer: pc-a\n\n## Tickets\n'
run lock o/hq#100 o/r#1 o/r#2
run lock o/hq#101 o/r#1
ok "held, with the command that takes it over (got $out)" "$([[ "$out" == 'held o/r#1 by o/hq#100 '*'/optivem:triage --run o/hq#100'* ]] && [ "$(holder 1)" = o/hq#100 ]; echo $?)"
run takeover o/hq#100 --session s2 --computer pc-b
ok "taken over, its open tickets listed (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && grep -qx 'ticket o/r#2' <<<"$out"; echo $?)"
ok "this session leads it" "$(body 100 | grep -qx 'Session: s2' && body 100 | grep -qx 'Computer: pc-b'; echo $?)"
run lock o/hq#100 o/r#1; ok "its tickets are its own again (got $out)" "$([ "$out" = 'locked o/r#1' ]; echo $?)"
run lock o/hq#101 o/r#2; ok "another session stays locked out (got $out)" "$([[ "$out" == 'held o/r#2 by o/hq#100 '* ]]; echo $?)"
run waiting o/hq#100
ok "the paused note names the command" "$(jq -r '.comments[-1].body' "$I/o_hq_100.json" | grep -q '/optivem:refine --run o/hq#100'; echo $?)"
run close o/hq#100 --summary done; run takeover o/hq#100
ok "a closed run is not taken over (got $rc)" "$([ "$rc" = 4 ] && grep -q 'is closed' "$tmp/err"; echo $?)"
issue o/hq 102 $'Run kind: implement\n\n## Tickets\n'
run takeover o/hq#102; ok "an implement run is not (got $rc)" "$([ "$rc" = 1 ] && grep -q 'not a refine or triage run' "$tmp/err"; echo $?)"
plant 3 o/hq#102; run lock o/hq#101 o/r#3
ok "no command for an implement run's lock (got $out)" "$([[ "$out" == 'held o/r#3 by o/hq#102 '* && "$out" != *--run* ]]; echo $?)"

case="a 4-byte character in a title (optivem/claude-skills#1078)"
export LC_ALL=C.UTF-8
titled() { issue o/hq 100 $'Run kind: refine\nSession: s1\nComputer: pc-a\n\n## Tickets\n- [ ] o/r#1 \xf0\x9f\x93\x85 Date\n- [ ] o/r#2 Due \xf0\x9f\x93\x85\n'; }
runs; titled; plant 1 o/hq#100; plant 2 o/hq#100
run takeover o/hq#100 --session s2 --computer pc-b
ok "takeover lists the refs alone (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ "$(grep '^ticket ' <<<"$out")" = $'ticket o/r#1\nticket o/r#2' ]; echo $?)"
run release o/hq#100
ok "release frees every lock (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 1)" ] && [ -z "$(holder 2)" ]; echo $?)"
runs; titled; plant 1 o/hq#100; plant 2 o/hq#100
run close o/hq#100 --summary done
ok "close frees every lock (got $rc: $out $(cat "$tmp/err"))" "$([ "$rc" = 0 ] && [ -z "$(holder 1)" ] && [ -z "$(holder 2)" ]; echo $?)"
unset LC_ALL

case="a note that fails frees the lock"; runs
STUB_NOTE_FAIL=1 run lock o/hq#100 o/r#1
ok "failed, not held (got $rc: $out)" "$([ "$rc" = 1 ] && [[ "$out" == 'failed o/r#1 '* ]] && [ -z "$(holder 1)" ]; echo $?)"
STUB_PATCH_FAIL=1 run lock o/hq#100 o/r#2
ok "a failed add too (got $rc: $out)" "$([ "$rc" = 1 ] && [[ "$out" == 'failed o/r#2 '* ]] && [ -z "$(holder 2)" ]; echo $?)"
printf 'case "$1" in release) echo "optivem: no release" >&2; exit 1 ;; esac\nexec bash "%s" "$@"\n' "$scripts/ticket-lock.sh" > "$tmp/lock.sh"
STUB_NOTE_FAIL=1 OPTIVEM_TICKET_LOCK_SH="$tmp/lock.sh" run lock o/hq#100 o/r#3
ok "a release that fails is named (got $out)" "$(grep -q '^failed o/r#3 .*its lock stays.*release o/hq#100 o/r#3' <<<"$out"; echo $?)"
rm -f "$HOME/.claude/optivem.json"

echo "run-ticket-lock: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
