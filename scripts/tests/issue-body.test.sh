#!/usr/bin/env bash
# Tests for scripts/issue-body.sh with `gh` stubbed (optivem/claude-skills#319): a decision line is appended under
# `## Decisions` (section added when missing), a question is ticked, a write another session got to first prints
# "already decided elsewhere", a draft line is replaced by the next draft and by the final answer, a dropped write is retried once and fails loudly when it is dropped twice.
# No network. Run: bash scripts/tests/issue-body.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export OPTIVEM_BODY_SETTLE=0

# gh stub: `gh api repos/o/r/issues/5 --jq ...` prints the stored body; `gh api -X PATCH ... -F body=@file` stores it,
# except the first $STUB_DROP PATCHes, which are accepted and lost (another session's write won).
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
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
  n="$(cat "$STUB_DIR/patches" 2>/dev/null || echo 0)"; echo $((n + 1)) > "$STUB_DIR/patches"
  if [ -n "${STUB_RACE:-}" ] && [ "$n" -eq 0 ]; then printf '%s
' "$STUB_RACE" >> "$STUB_DIR/body"; exit 0; fi   # another session's write landed after ours and dropped it
  [ "$n" -lt "${STUB_DROP:-0}" ] || cp "$file" "$STUB_DIR/body"
  exit 0
fi
case "$jq" in *html_url*) echo "${STUB_URL:-https://github.com/o/r/issues/5}"; exit 0 ;; esac
cat "$STUB_DIR/body"
SH
chmod +x "$tmp/bin/gh"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
body() { printf '%b' "$1" > "$STUB_DIR/body"; rm -f "$STUB_DIR/patches"; unset STUB_DROP STUB_RACE STUB_URL; }
run() { out="$(bash "$scripts/issue-body.sh" "$@" 2>"$tmp/err")"; rc=$?; }
has() { grep -qxF -- "$1" "$STUB_DIR/body"; ok "body has: $1" $?; }
lacks() { ! grep -qxF -- "$1" "$STUB_DIR/body"; ok "body lacks: $1" $?; }

B='## Why\nx\n\n## Open questions\n- [ ] Pick A or B? - Recommended: A\n- [ ] Name it?\n\n## Decisions\n- first: yes (2026-12-07)\n\n## Done when\n- ok\n'

case=append-and-tick; body "$B"
run o/r#5 --decision "- Pick A or B?: A (2026-12-07)" --tick "Pick A or B?"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "prints recorded" "$(grep -qx 'recorded: o/r#5' <<<"$out"; echo $?)"
has "- [x] Pick A or B? - Recommended: A"; has "- [ ] Name it?"; has "- first: yes (2026-12-07)"
ok "decision sits after the first line, inside its section" \
  "$([ "$(grep -n -F -e '- first' -e '- Pick A or B?: A' -e '## Done when' "$STUB_DIR/body" | cut -d: -f1 | tr '\n' ' ')" = "9 10 12 " ]; echo $?)"

case=no-section; body '## Why\nx\n'
run o/r#5 --decision "- q: a (d)"
has "## Decisions"; has "- q: a (d)"

case=draft-replaced; body "$B"
run o/r#5 --draft "Name it?" --decision "- (draft) Name it?: leaning X (d)"
ok "draft written (got $rc: $(cat "$tmp/err"))" "$rc"; has "- (draft) Name it?: leaning X (d)"
run o/r#5 --draft "Name it?" --decision "- (draft) Name it?: leaning Y (d)"
has "- (draft) Name it?: leaning Y (d)"; lacks "- (draft) Name it?: leaning X (d)"
run o/r#5 --draft "Name it?" --decision "- Name it?: Z (d)" --tick "Name it?"
ok "final answer exit 0" "$rc"; has "- Name it?: Z (d)"; has "- [x] Name it?"; lacks "- (draft) Name it?: leaning Y (d)"; has "- first: yes (2026-12-07)"

case=already-present; body "$B"
run o/r#5 --decision "- first: yes (2026-12-07)"
ok "exit 0" "$rc"; ok "says already decided elsewhere" "$(grep -qx 'already decided elsewhere: - first: yes (2026-12-07)' <<<"$out"; echo $?)"
ok "no write" "$([ ! -e "$STUB_DIR/patches" ]; echo $?)"

case=already-ticked; body '## Open questions\n- [x] Pick A or B? - Recommended: A\n\n## Decisions\n- Pick A or B?: B (other session)\n'
run o/r#5 --decision "- Pick A or B?: A (mine)" --tick "Pick A or B?"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "names the ticked line" "$(grep -qx 'already decided elsewhere: - \[x\] Pick A or B? - Recommended: A' <<<"$out"; echo $?)"
ok "prints their answer" "$(grep -qx 'their answer: - Pick A or B?: B (other session)' <<<"$out"; echo $?)"
lacks "- Pick A or B?: A (mine)"; has "- Pick A or B?: B (other session)"

case=no-match; body "$B"
run o/r#5 --decision "- z: z" --tick "Nonsense"
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"; ok "says tick match count 0" "$(grep -q 'tick match count 0' "$tmp/err"; echo $?)"

case=ambiguous; body '- [ ] Same thing?\n- [ ] Same thing again?\n'
run o/r#5 --tick "Same thing"
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"; ok "says count 2" "$(grep -q 'tick match count 2' "$tmp/err"; echo $?)"

case=retry-once; body "$B"; export STUB_DROP=1
run o/r#5 --decision "- n: y (d)"
ok "exit 0 after one dropped write (got $rc: $(cat "$tmp/err"))" "$rc"; has "- n: y (d)"
ok "two PATCHes" "$([ "$(cat "$STUB_DIR/patches")" -eq 2 ]; echo $?)"

case=retry-several; body "$B"; export STUB_DROP=3
run o/r#5 --decision "- n: y (d)"
ok "exit 0 after three dropped writes (got $rc)" "$rc"; has "- n: y (d)"
ok "four PATCHes" "$([ "$(cat "$STUB_DIR/patches")" -eq 4 ]; echo $?)"

case=late-overwrite; body '## Decisions
- first: yes
'
export STUB_RACE='- other: late'
run o/r#5 --decision "- mine: ok"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"; has "- mine: ok"
ok "two PATCHes (the late write was re-applied over)" "$([ "$(cat "$STUB_DIR/patches")" -eq 2 ]; echo $?)"
unset STUB_RACE

case=fails-loudly; body "$B"; export STUB_DROP=5
run o/r#5 --decision "- n: y (d)"
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"; ok "says not in its body" "$(grep -q 'not in its body' "$tmp/err"; echo $?)"
unset STUB_DROP

case=transferred; body "$B"; export STUB_URL=https://github.com/o/r/issues/9
run o/r#5 --decision "- n: y (d)"
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"; ok "names the new ref o/r#9" "$(grep -q "o/r#9" "$tmp/err"; echo $?)"; ok "says transferred" "$(grep -q "transferred" "$tmp/err"; echo $?)"
ok "no write" "$([ ! -e "$STUB_DIR/patches" ]; echo $?)"
unset STUB_URL

# optivem/claude-skills#594: a pipeline Bug's body (opened by github-actions[bot], which `issue.sh body` may leave out)
# plus an appended Diagnosis: the body is read raw, so the run link, error tail and marker stay.
PB='**Run:** https://github.com/o/r/actions/runs/1\n\n```\nerror: boom\n```\n\n<!-- pipeline-bug state=red run=1 sha=abc -->\n'
printf '## Diagnosis\nRoot cause: a.sh:3\nReproduced: yes\n' > "$tmp/diag.md"
case=append-section-bot; body "$PB"
run o/r#5 --append-section "$tmp/diag.md"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "prints recorded" "$(grep -qx 'recorded: o/r#5' <<<"$out"; echo $?)"
has "**Run:** https://github.com/o/r/actions/runs/1"; has "error: boom"; has "<!-- pipeline-bug state=red run=1 sha=abc -->"
has "## Diagnosis"; has "Root cause: a.sh:3"
ok "the Diagnosis comes after the original body" "$([ "$(grep -n -e 'pipeline-bug state' -e '^## Diagnosis' "$STUB_DIR/body" | cut -d: -f1 | tr '\n' ' ')" = "7 9 " ]; echo $?)"
case=append-section-replace; body '## Why\nx\n\n## Diagnosis\nold guess\n\n## Done when\n- ok\n'
run o/r#5 --append-section "$tmp/diag.md"
ok "exit 0 (got $rc)" "$rc"; lacks "old guess"; has "Root cause: a.sh:3"; has "## Done when"; has "- ok"
ok "one Diagnosis heading" "$([ "$(grep -c '^## Diagnosis' "$STUB_DIR/body")" = 1 ]; echo $?)"
case=append-section-dropped; body "$PB"; export STUB_DROP=5
run o/r#5 --append-section "$tmp/diag.md"
ok "a write dropped on every attempt fails (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"; has "error: boom"
unset STUB_DROP
case=append-section-bad; body "$PB"; printf 'no heading\n' > "$tmp/nohead.md"
run o/r#5 --append-section "$tmp/nohead.md"
ok "a section without a ## heading: exit 1, no write" "$([ "$rc" -eq 1 ] && [ ! -e "$STUB_DIR/patches" ]; echo $?)"

# A translated Decisions heading (optivem/claude-skills#1071): the line goes under it, no second section.
case=translated-decisions; body '## Odluke\n- prva: da\n\n## Koraci\n- x\n'
mkdir -p "$tmp/home/.claude"; echo '{"headings":{"decisions":["Odluke"]}}' > "$tmp/home/.claude/optivem.json"
HOME="$tmp/home" run o/r#5 --decision "- q: a (d)"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"; lacks "## Decisions"
ok "appended inside the section" "$([ "$(sed -n 3p "$STUB_DIR/body")" = '- q: a (d)' ]; echo $?)"

# The repo's own settings (optivem/claude-skills#1071): from its clone, as the current folder or found by workspace.sh
# from any folder; with no clone found the fallback to the user settings is said.
git init -q "$tmp/w s/r" && git -C "$tmp/w s/r" remote add origin https://github.com/o/r.git
mkdir -p "$tmp/w s/r/.claude" "$tmp/home2/.claude" "$tmp/plain"
echo '{"headings":{"decisions":["Odluke"]}}' > "$tmp/w s/r/.claude/optivem.json"
from() { local d="$1"; shift; out="$(cd "$d" && HOME="$tmp/home2" GIT_CEILING_DIRECTORIES="$tmp" bash "$scripts/issue-body.sh" "$@" 2>"$tmp/err")"; rc=$?; }
under() { ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"; lacks "## Decisions"; ok "appended inside the section" "$([ "$(sed -n 3p "$STUB_DIR/body")" = '- q: a (d)' ]; echo $?)"; }
case=settings-cwd-clone; body '## Odluke\n- prva: da\n\n## Koraci\n- x\n'
from "$tmp/w s/r" o/r#5 --decision "- q: a (d)"; under
ok "no note" "$(! grep -q '^note:' "$tmp/err"; echo $?)"
case=settings-workspace; body '## Odluke\n- prva: da\n\n## Koraci\n- x\n'
jq -nc --arg r "$tmp/w s" '{workspaceRoot: $r}' > "$tmp/home2/.claude/optivem.json"
from "$tmp/plain" o/r#5 --decision "- q: a (d)"; under
ok "no note" "$(! grep -q '^note:' "$tmp/err"; echo $?)"
case=settings-workspace-stops; body '## Odluke\n- prva: da\n\n## Koraci\n- x\n'   # workspace.sh fails at a later folder
git init -q "$tmp/w s/zz-no-origin"; from "$tmp/plain" o/r#5 --decision "- q: a (d)"; under; rm -r "${tmp:?}/w s/zz-no-origin"
case=settings-no-clone; body '## Why\nx\n'
echo '{}' > "$tmp/home2/.claude/optivem.json"
from "$tmp/plain" o/r#5 --decision "- q: a (d)"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"; has "- q: a (d)"
ok "the fallback is said, with the reason" "$(grep -q '^note: no clone of o/r found (workspace.sh failed: .*), so its own settings were not read' "$tmp/err"; echo $?)"
case=translated-non-ascii; body '## ŠUMSKE ODLUKE\n- prva: da\n\n## Koraci\n- x\n'
echo '{"headings":{"decisions":["šumske odluke"]}}' > "$tmp/home2/.claude/optivem.json"
LC_ALL=C from "$tmp/plain" o/r#5 --decision "- q: a (d)"; under

# optivem/claude-skills#1075: every --decision of a call is written, in order.
case=several-decisions; body "$B"
run o/r#5 --decision "- a: 1 (d)" --decision "- b: 2 (d)" --decision "- c: 3 (d)"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "all three, in order, inside the section" "$([ "$(sed -n '/^## Decisions/,/^## Done when/p' "$STUB_DIR/body" | grep '^- ' | tr '\n' '|')" = '- first: yes (2026-12-07)|- a: 1 (d)|- b: 2 (d)|- c: 3 (d)|' ]; echo $?)"
case=several-decisions-no-section; body '## Why\nx\n'
run o/r#5 --decision "- a: 1" --decision "- b: 2" --decision "- a: 1"
ok "one section, each line once, in order (got $rc)" "$([ "$(grep -e '^## Decisions' -e '^- ' "$STUB_DIR/body" | tr '\n' '|')" = '## Decisions|- a: 1|- b: 2|' ]; echo $?)"
case=several-decisions-one-present; body "$B"
run o/r#5 --decision "- first: yes (2026-12-07)" --decision "- b: 2 (d)"
ok "exit 0 (got $rc)" "$rc"; has "- b: 2 (d)"; ok "names the present line" "$(grep -qx 'already decided elsewhere: - first: yes (2026-12-07)' <<<"$out"; echo $?)"
ok "prints recorded" "$(grep -qx 'recorded: o/r#5' <<<"$out"; echo $?)"
ok "the present line stays once" "$([ "$(grep -cxF -- '- first: yes (2026-12-07)' "$STUB_DIR/body")" = 1 ]; echo $?)"
case=several-decisions-all-present; body '## Decisions\n- a: 1\n- b: 2\n'
run o/r#5 --decision "- a: 1" --decision "- b: 2"
ok "names each present line, no write (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$(tr '\n' '|' <<<"$out")" = 'already decided elsewhere: - a: 1|already decided elsewhere: - b: 2|' ] && [ ! -e "$STUB_DIR/patches" ]; echo $?)"
case=several-decisions-settled-tick; body '## Open questions\n- [x] Pick A or B?\n\n## Decisions\n- Pick A or B?: B\n'
run o/r#5 --decision "- Pick A or B?: A" --decision "- more: x" --tick "Pick A or B?"
ok "no write (got $rc)" "$([ "$rc" -eq 0 ] && [ ! -e "$STUB_DIR/patches" ]; echo $?)"; lacks "- more: x"
case=several-decisions-one-dropped; body "$B"; export STUB_RACE='- other: late'
run o/r#5 --decision "- a: 1 (d)" --decision "- b: 2 (d)"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"; has "- a: 1 (d)"; has "- b: 2 (d)"
unset STUB_RACE

# --later (optivem/claude-skills#1073): the one fixed form of a postponed question.
today="$(date +%F)"
case=later-marks; body "$B"
run o/r#5 --later "Pick A or B?"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
has "- [ ] Pick A or B? - Recommended: A (later $today)"; has "- [ ] Name it?"
ok "nothing goes under Decisions" "$([ "$(grep -c '^- ' "$STUB_DIR/body")" -eq 4 ]; echo $?)"
rm "$STUB_DIR/patches"; run o/r#5 --later "Pick A or B?"
ok "marked once: exit 0, no write" "$([ "$rc" -eq 0 ] && [ ! -e "$STUB_DIR/patches" ]; echo $?)"

case=later-adds; body "$B"
run o/r#5 --later "Which colour?"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "added at the end of Open questions" \
  "$([ "$(grep -A1 -xF -e '- [ ] Name it?' "$STUB_DIR/body" | tail -n1)" = "- [ ] Which colour? (later $today)" ]; echo $?)"

case=later-no-section; body '## Why\nx\n'
run o/r#5 --later "Which colour?"
has "## Open questions"; has "- [ ] Which colour? (later $today)"

case=later-answered; body '## Open questions\n- [x] Pick A or B?\n'
run o/r#5 --later "Pick A or B?"
ok "says already decided elsewhere" "$(grep -qxF 'already decided elsewhere: - [x] Pick A or B?' <<<"$out"; echo $?)"
ok "no write" "$([ ! -e "$STUB_DIR/patches" ]; echo $?)"

case=later-ambiguous; body '## Open questions\n- [ ] Same thing?\n- [ ] Same thing again?\n'
run o/r#5 --later "Same thing"
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"; ok "says several" "$(grep -q 'several open questions' "$tmp/err"; echo $?)"

case=mockup-comments; today="$(date +%F)"; body '## Why\nx\n\n## Mockup\n\nMockup status: approved (2026-01-01)\npage.html\n\n## Done when\n- ok\n'
run o/r#5 --mockup-comment "bigger button" --mockup-comment "blue"
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
has "Mockup status: draft"; has "- [ ] Mockup comment ($today): bigger button"; has "- [ ] Mockup comment ($today): blue"; has "## Done when"
run o/r#5 --mockup-result "blue" --mockup-note "failed: helper timed out"
has "- [ ] Mockup comment ($today): blue - Revision failed ($today): helper timed out"
run o/r#5 --mockup-result "blue" --mockup-note "not done: no blue in the palette"
has "- [x] Mockup comment ($today): blue - Not done: no blue in the palette"
run o/r#5 --mockup-result "bigger" --mockup-note "changed: twice the size"
has "- [x] Mockup comment ($today): bigger button - Changed: twice the size"
run o/r#5 --mockup-comment "round corners"
printf '## Mockup\n\nMockup status: draft\npage-v2.html\n' > "$tmp/sec"
run o/r#5 --append-section "$tmp/sec"
ok "new draft section: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
has "page-v2.html"; has "- [ ] Mockup comment ($today): round corners"; has "- [x] Mockup comment ($today): bigger button - Changed: twice the size"
printf '## Mockup\n\nMockup status: approved (2026-01-02)\npage-v2.html\n' > "$tmp/sec"
run o/r#5 --append-section "$tmp/sec"; lacks "- [ ] Mockup comment ($today): round corners"
run o/r#5 --mockup-result "nothing" --mockup-note "changed: x"; ok "unknown comment: exit 1" "$([ "$rc" -eq 1 ]; echo $?)"

case=mockup-no-section; body '## Why\nx\n'
run o/r#5 --mockup-comment "bigger"
has "## Mockup"; has "Mockup status: draft"; has "- [ ] Mockup comment ($(date +%F)): bigger"

case=bad-args
run o/r#5; ok "usage names the flags" "$(grep -q -- "--decision" "$tmp/err"; echo $?)"; ok "no change given: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
run notaref --decision x; ok "bad ref: exit 1" "$([ "$rc" -eq 1 ]; echo $?)"

echo "issue-body: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
