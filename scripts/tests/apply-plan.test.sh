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
  "ticket-lock read "*) n="${2##*#}"; if [ -e "$S/other.$n" ]; then echo "held $2 t t you pc o/home#2"; elif [ -e "$S/free.$n" ]; then echo "free $2"; else echo "held $2 t t me pc o/home#1"; fi; exit 0 ;;
  "fingerprints check "*) n="${2##*#}"; if grep -qs ^closed "$S/state.$n"; then echo "closed $2 x"; exit 3; fi; if [ -e "$S/changed.$n" ]; then echo "changed $2"; exit 3; fi; echo "same $2"; exit 0 ;;
  "fingerprints note "*) exit 0 ;;
esac
case "$me" in close) cmd=run ;; issue-type) cmd=set ;; run-ticket) cmd="$3" ;; gh-optivem) cmd="$6" ;; *) cmd="$1" ;; esac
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
# As close.sh does it: comment, close, release. cut-close.<N> stops it after the comment, or after all three.
if [ "$me" = close ]; then
  n="${1##*#}"; cut="$(cat "$S/cut-close.$n" 2>/dev/null)"; reason=completed
  [[ " $* " != *" --reason not_planned "* ]] || reason=not_planned
  grep -qs ^closed "$S/state.$n" || [[ " $* " == *" --commented "* ]] || echo "$RANDOM$RANDOM $(base64 -w0 < "$2")" >> "$S/comments.$n"
  if [ "$cut" = commented ]; then rm "$S/cut-close.$n"; : > "$S/changed.$n"; exit 124; fi
  echo "closed $reason" > "$S/state.$n"; : > "$S/free.$n"
  if [ "$cut" = closed ]; then rm "$S/cut-close.$n"; exit 124; fi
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
  *state=all*) [ ! -f "$S/made" ] || cat "$S/made" ;;
  *'(.id)'*) n="$(grep -o 'issues/[0-9]*' <<<"$all" | head -n1)"; [ ! -f "$S/comments.${n##*/}" ] || cat "$S/comments.${n##*/}" ;;
  */comments*) : ;;
  *'state_reason // "none"'*) n="$(grep -o 'issues/[0-9]*' <<<"$all" | head -n1)"; n="${n##*/}"
    echo "$(cat "$S/state.$n" 2>/dev/null || echo open none) $(cat "$S/text.$n" 2>/dev/null || echo dGV4dA==)" ;;
  *author_association*) n="$(grep -o 'issues/[0-9]*' <<<"$all" | head -n1)"; n="${n##*/}"
    jq -Rs --arg a "$(cat "$S/assoc.$n" 2>/dev/null || echo OWNER)" --arg u "$(cat "$S/user.$n" 2>/dev/null || echo me)" \
      '{body: ., author_association: $a, user: $u}' < "$S/body.$n" ;;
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

# --- the review's findings ---------------------------------------------------
not_said() { ! grep -qF -- "$1" <<<"$out"; ok "does not say: $1" $?; }
comments() { [ "$(grep -c . "$S/comments.$1")" -eq "$2" ]; ok "$2 comment(s) on #$1" $?; }

start unlabel-fails; echo 1 > "$S/fail.issue.unlabel"
plan '{"ref":"o/r#5","unlabel":["stuck","x"],"title":"T","body":"o-r-5.md","comment":"c.md"}'; apply
rc_is 1; called "issue unlabel" 1; called "issue title" 0; called "issue set-body" 0; called "issue comment" 0

for code in 3 5; do
  start "type-exit-$code"; echo "$code" > "$S/fail.issue-type.set"
  plan '{"ref":"o/r#5","type":"Tsak","comment":"c.md"}'; apply
  rc_is 0; said "not set o/r#5 type 'Tsak':"; said "1 type(s) not set"; not_said "done o/r#5: type"; called "issue comment" 1
  apply; called "issue-type o/r#5" 2; called "issue comment" 1
done

start second-plan; plan '{"ref":"o/r#5","title":"One","body":"o-r-5.md","comment":"c.md","ready":true}' \
  '{"new":"a","repo":"o/r","title":"First","body":"a.md"}'; apply
rc_is 0
cp "$S/body.5" "$tmp/p/o-r-5.md.base"; echo newer > "$tmp/p/o-r-5.md"; echo "another comment" > "$tmp/p/c.md"
plan '{"ref":"o/r#5","title":"Two","body":"o-r-5.md","comment":"c.md","ready":true}' \
  '{"new":"a","repo":"o/r","title":"Third","body":"a.md"}'; apply
rc_is 0; said "created @a o/r#102"; called "issue create" 2; called "issue title" 2; called "issue set-body" 2
called "issue comment" 2; called "issue ready" 2
echo "edited" > "$tmp/p/a.md"; apply
rc_is 1; said "skipped o/r#102: created by an earlier call with another body or labels"; called "issue create" 2

start labels-back; plan '{"ref":"o/r#5","labels":["x"]}'; apply; plan '{"ref":"o/r#5","unlabel":["x"]}'; apply
plan '{"ref":"o/r#5","labels":["x"]}'; apply; rc_is 0; called "issue label o/r#5 x" 2

# The same line in a later run of the same session: the ticket went back to the backlog in between.
start second-run; plan '{"ref":"o/r#5","labels":["x"],"comment":"c.md","ready":true,"tick":"moved to ready"}' \
  '{"new":"a","repo":"o/r","title":"First","body":"a.md"}'; apply; rc_is 0
sed -i.bak 's#pc o/home\#1#pc o/home\#3#' "$tmp/sd/ticket-lock.sh"
out="$(bash "$scripts/apply-plan.sh" --run o/home#3 -C "$tmp/clone" "$tmp/p/plan.jsonl" 2>&1)"; rc=$?
rc_is 0; called "issue ready" 2; called "issue comment" 2; called "issue label o/r#5 x" 2; called "tick o/home#3" 1; called "issue create" 1
mv "$tmp/sd/ticket-lock.sh.bak" "$tmp/sd/ticket-lock.sh"

start outside-fetch; printf 'SECRET\n' > "$S/body.8"; echo NONE > "$S/assoc.8"
out="$(bash "$scripts/apply-plan.sh" fetch --dir "$tmp/p" o/r#8 2>&1)"; rc=$?
rc_is 1; said "o/r#8 was opened by an outside account"; said "issue-body.sh o/r#8 --append-section"; not_said "SECRET"
[ ! -e "$tmp/p/o-r-8.md" ] && [ ! -e "$tmp/p/o-r-8.md.base" ]; ok "the body is not saved" $?
printf '<!-- pipeline-bug state=x -->\n' > "$S/body.8"; echo "github-actions[bot]" > "$S/user.8"
out="$(bash "$scripts/apply-plan.sh" fetch --dir "$tmp/p" o/r#8 2>&1)"; rc=$?
rc_is 0; [ -s "$tmp/p/o-r-8.md" ]; ok "a pipeline Bug is fetched" $?

for where in commented closed; do
  start "close-cut-$where"; echo "$where" > "$S/cut-close.6"; plan "$D"; apply
  rc_is 1; said "failed o/r#6 close"
  apply; rc_is 0; comments 6 1; called "close o/r#6" 2; called "tick o/home#1" 1
  apply; called "close o/r#6" 2
done
start close-cut-other-lock; echo commented > "$S/cut-close.6"; plan "$D"; apply; : > "$S/other.6"; apply
rc_is 1; said "skipped o/r#6: not locked by run o/home#1"; called "close o/r#6" 1
start close-cut-lock-gone; echo commented > "$S/cut-close.6"; plan "$D"; apply; : > "$S/free.6"; apply
rc_is 1; said "skipped o/r#6: not locked by run o/home#1"; called "close o/r#6" 1
start close-cut-then-commented; echo commented > "$S/cut-close.6"; plan "$D"; apply; echo "9 aGk=" >> "$S/comments.6"; apply
rc_is 1; said "skipped o/r#6: changed"; called "close o/r#6" 1
rm "$S/changed.6"; apply; rc_is 0; said "done o/r#6: close"; comments 6 2
start close-cut-then-edited; echo commented > "$S/cut-close.6"; plan "$D"; apply; echo bmV3 > "$S/text.6"; apply
rc_is 1; called "close o/r#6" 1
for had in none reopened; do  # reopened by someone after the cut-off close, also when it had been reopened before
  start "close-cut-then-reopened-$had"; echo "open $had" > "$S/state.6"; echo closed > "$S/cut-close.6"; plan "$D"; apply
  echo "open reopened" > "$S/state.6"; rm -f "$S/free.6"; : > "$S/changed.6"; apply
  rc_is 1; called "close o/r#6" 1; called "tick" 0
  if [ "$had" = none ]; then said "skipped o/r#6: it was reopened"; else said "skipped o/r#6: changed"; fi
done
start closed-by-another; echo "closed completed" > "$S/state.6"; plan "$D"; apply
rc_is 1; said "skipped o/r#6: "; called "close o/r#6" 0
start close-cut-then-reclosed; echo closed > "$S/cut-close.6"; plan "$D"; apply; echo "closed completed" > "$S/state.6"; apply
rc_is 1; called "close o/r#6" 1

for p in '"close":{"comment":"c.md"}' '"tick":"split"'; do
  start orphan-parent; echo 1 > "$S/fail.issue.create"
  plan "{\"ref\":\"o/r#6\",$p}" '{"new":"a","repo":"o/r","title":"Sub","body":"a.md","parent":"o/r#6"}'; apply
  rc_is 1; said "skipped o/r#6: its sub-issue @a was not created"; called "close o/r#6" 0; called "tick" 0
  rm "$S"/fail.*; apply; rc_is 0; called "--parent o/r#6" 1
done

echo "apply-plan: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
