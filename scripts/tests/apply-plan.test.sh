#!/usr/bin/env bash
# Tests for scripts/apply-plan.sh with `gh` and the scripts it calls stubbed (optivem/claude-skills#1138): one call
# applies the plan, a second one writes nothing twice and never creates a ticket twice, and a ticket that is not held,
# changed or refused is left as it is. No network. Run: bash scripts/tests/apply-plan.test.sh
# Covers: scripts/apply-plan.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export S="$tmp/stub" OPTIVEM_APPLY_SCRIPTS="$tmp/sd"; mkdir -p "$tmp/bin" "$tmp/sd" "$tmp/clone"
export PATH="$tmp/bin:$PATH" OPTIVEM_GH_WAIT_LOG="$tmp/waits.log"
unset OPTIVEM_GH_PACE

# One stand-in for every script: it notes the call and fails as $S/fail.<script>.<command> says.
cat > "$tmp/sd/stub" <<'SH'
#!/usr/bin/env bash
me="$(basename "$0")" me="${me%.sh}"
case "$me" in answers) cat "$S/pending" 2>/dev/null; exit 0 ;; esac
case "$me $*" in
  "ticket-lock read "*) n="${2##*#}"; if [ -e "$S/free.$n" ]; then echo "free $2"; else echo "held $2 t t me pc o/home#1"; fi; exit 0 ;;
  "fingerprints check "*) n="${2##*#}"; if [ -e "$S/changed.$n" ]; then echo "changed $2"; exit 3; fi; echo "same $2"; exit 0 ;;
  "fingerprints note "*) exit 0 ;;
esac
case "$me" in close) cmd=run ;; run-ticket) cmd="$3" ;; gh-optivem) cmd="$6" ;; *) cmd="$1" ;; esac
echo "$me $*" >> "$S/calls"
[ ! -e "$S/slow.$me.$cmd" ] || { echo start >> "$S/spans"; sleep "$(cat "$S/slow.$me.$cmd")"; echo end >> "$S/spans"; }
if [ -e "$S/fail.$me.$cmd" ]; then echo "optivem: $me $cmd refused" >&2; exit "$(cat "$S/fail.$me.$cmd")"; fi
if [ "$me $cmd" = "issue create" ]; then
  k="$(( $(cat "$S/next" 2>/dev/null || echo 100) + 1 ))"; echo "$k" > "$S/next"
  printf '%s\t%s\n' "$k" "$3" >> "$S/made"
  # cut: the ticket is made, and the call fails all the same.
  if [ -e "$S/cut" ]; then rm "$S/cut"; echo "optivem: gh timed out" >&2; exit 124; fi
  echo "$k https://github.com/$2/issues/$k"
fi
[ "$me $cmd" != "issue set-body" ] || cp "$3" "$S/body.${2##*#}"
exit 0
SH
for f in answers ticket-lock fingerprints issue issue-type gh-optivem close run-ticket; do cp "$tmp/sd/stub" "$tmp/sd/$f.sh"; done

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
all="$*"
case "$all" in
  *rate_limit*) echo "${STUB_ALLOWANCE:-5000} 9999999999" ;;
  *"-X PATCH"*milestone=*) echo "gh $all" >> "$S/calls"; echo 5 ;;
  */milestones*) printf '7\tM one\n' ;;
  *state=all*) cat "$S/made" 2>/dev/null ;;
  */comments*) : ;;
  *) n="$(grep -o 'issues/[0-9]*' <<<"$all" | head -n1)"; cat "$S/body.${n##*/}" ;;
esac
SH
chmod +x "$tmp/bin/gh"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n%s\n' "$case" "$1" "${out:-}"; fi; }
said() { grep -qF -- "$1" <<<"$out"; ok "says: $1" $?; }
called() { [ "$(cat "$S/calls" 2>/dev/null | grep -cF -- "$1")" -eq "$2" ]; ok "$2 call(s): $1" $?; }
rc_is() { [ "$rc" -eq "$1" ]; ok "exit $1 (got $rc)" $?; }
before() { local a b; a="$(grep -nF -- "$1" "$S/calls" | head -n1)"; b="$(grep -nF -- "$2" "$S/calls" | head -n1)"
  [ -n "$a" ] && [ -n "$b" ] && [ "${a%%:*}" -lt "${b%%:*}" ]; ok "$1 before $2" $?; }
apply() { out="$(bash "$scripts/apply-plan.sh" --run o/home#1 -C "$tmp/clone" "$@" "$tmp/p/plan.jsonl" 2>&1)"; rc=$?; }
start() {
  case="$1"; out=""; rm -rf "$S" "$tmp/p"; mkdir -p "$S" "$tmp/p"; unset STUB_ALLOWANCE
  printf 'old body\n' > "$S/body.5"
  out="$(bash "$scripts/apply-plan.sh" fetch --dir "$tmp/p" o/r#5 2>&1)"
  printf 'new body\n' > "$tmp/p/o-r-5.md"
  echo "text" > "$tmp/p/a.md"; echo "done" > "$tmp/p/c.md"
}
plan() { printf '%s\n' "$@" > "$tmp/p/plan.jsonl"; }
A='{"new":"a","repo":"o/r","title":"First","body":"a.md","type":"Task","milestone":"M one","parent":"o/r#5","ready":true}'
B='{"new":"b","repo":"o/r","title":"Second","body":"a.md","labels":["x y"],"blockedBy":["@a"]}'
C='{"ref":"o/r#5","body":"o-r-5.md","comment":"c.md","tick":"left in backlog"}'
D='{"ref":"o/r#6","close":{"comment":"c.md","reason":"not_planned"},"tick":"closed"}'
E='{"ref":"o/r#7","ready":true,"tick":"moved to ready"}'

start fetch
[ "$(cat "$tmp/p/o-r-5.md.base")" = "old body" ]; ok "base kept" $?

start whole-plan; plan "$A" "$B" "$C" "$D" "$E"; apply
rc_is 0; said "applied: 5 of 5 tickets, 2 created, 0 left"; said "created @a o/r#10"
called "issue create" 2; called "issue set-body o/r#5" 1; called "issue comment o/r#5" 1; called "milestone=7" 1
called "issue-type o/r#" 1; called "--parent o/r#5" 1; called "--blocked-by o/r#10" 1; called "move o/r#" 2
called "issue ready o/r#" 2; called "close o/r#6" 1; called "--reason not_planned" 1; called "run-ticket -C" 3
before "issue create o/r Second" "--blocked-by"; before "close o/r#6" "issue ready"; before "issue ready o/r#7" "tick o/home#1"
cp "$S/calls" "$tmp/first"; apply
rc_is 0; cmp -s "$S/calls" "$tmp/first"; ok "a second call writes nothing" $?

start create-cut-off; plan "$A" "$B"; : > "$S/cut"; apply --jobs 1
rc_is 1; said "failed @a create"; said "failed o/r#102 link:--blocked-by:@a"
apply --jobs 1
rc_is 0; said "made by an earlier call"; called "issue create o/r First" 1; called "issue create o/r Second" 1

start left-alone; : > "$S/free.6"; : > "$S/changed.7"; plan "$D" "$E"; apply
rc_is 1; said "skipped o/r#6: not locked by run o/home#1"; said "skipped o/r#7: changed o/r#7"
[ ! -s "$S/calls" ]; ok "nothing written" $?

start changed-body; plan "$C"; printf 'someone else\n' > "$S/body.5"; apply
rc_is 1; said "the body changed since it was fetched"; called "issue set-body" 0; called "issue comment" 0; called "tick" 0

start refused; echo 3 > "$S/fail.close.run"; echo 1 > "$S/fail.issue.ready"; plan "$D" "$E"; apply
rc_is 1; said "failed o/r#6 close"; said "failed o/r#7 ready"; called "tick" 0
rm "$S"/fail.*; apply
rc_is 0; called "close o/r#6" 2; called "issue ready o/r#7" 2; called "tick o/home#1" 2

start bad-plan; plan "$E" '{"ref":"o/r#8","redy":true}' '{"ref":"o/r#9","body":"a.md"}'; apply
rc_is 2; said "unknown field(s): redy"; said "has no .base"; [ ! -e "$S/calls" ]; ok "nothing called" $?

start pending-answer; printf '1\to/r#7\tyes\t\n' > "$S/pending"; plan "$E"; apply
rc_is 1; said "run answers.sh send"; [ ! -e "$S/calls" ]; ok "nothing called" $?

# The most moves to ready running at once.
most() { awk '/start/ { c++ } /end/ { c-- } c > m { m = c } END { print m + 0 }' "$S/spans"; }
many=(); for k in 11 12 13 14 15 16; do many+=("{\"ref\":\"o/r#$k\",\"ready\":true}"); done
start side-by-side; echo 1 > "$S/slow.issue.ready"; plan "${many[@]}"; apply --jobs 3
rc_is 0; m="$(most)"; [ "$m" -ge 2 ] && [ "$m" -le 3 ]; ok "2 or 3 at once (got $m)" $?
start low-allowance; export STUB_ALLOWANCE=10; echo 0.2 > "$S/slow.issue.ready"; plan "${many[@]}"; apply
unset STUB_ALLOWANCE; rc_is 0; [ "$(most)" -eq 1 ]; ok "one at a time when the allowance is low" $?

echo "apply-plan: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
