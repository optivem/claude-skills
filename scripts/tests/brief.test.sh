#!/usr/bin/env bash
# Tests for scripts/brief.sh commit-cmd (optivem/claude-skills#452) and groups (#579): the resolved commit command, --no-push, --files-only,
# --repo <clone top> always (optivem/claude-skills#242), the fallback to gh optivem commit when a custom command lacks a needed flag, the review line, the localStackGate line and the gateTests line. gh is a stub, no network.
# Run: bash scripts/tests/brief.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
. "$scripts/tests/gh-optivem-stub.sh"; gh_optivem_stub "$tmp/bin"; export PATH="$tmp/bin:$PATH" STUB_GHO_LOG="$tmp/gho.log"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
mkdir -p "$tmp/clone/.claude"; git -C "$tmp/clone" init -q
ctop="$(git -C "$tmp/clone" rev-parse --show-toplevel)"  # the absolute form git prints (C:/... on Windows Git Bash)
HOME="$tmp/home"; export HOME; mkdir -p "$HOME"
# The default commit command with these flags, as gh-optivem.sh commit-cmd prints it.
gho() { echo "gh optivem commit --yes$1 --repo $ctop --workspace=$ctop/.git/optivem-workspace"; }
is() { grep -qxF -- "commit: $1" <<<"$out" || { echo "$out"; false; }; }
b() { out="$(bash "$scripts/brief.sh" commit-cmd -C "$tmp/clone" --lanes "$1" 2>"$tmp/err")"; rc=$?; }
cfg() { printf '%s\n' "$1" >"$tmp/clone/.claude/optivem.json"; }

cfg '{}'; b 1
check "default: gh optivem commit with --no-push (reviewGate code)" 'is "$(gho " --no-push")" && grep -q "^review: yes" <<<"$out"'
check "default: local stack skipped" 'grep -q "^gate: skip every local system-test stack" <<<"$out"'
check "one lane: no lanes line" '! grep -q "^lanes:" <<<"$out"'
check "triggerWorkflows default: no line (optivem/claude-skills#607)" '! grep -q "^triggerWorkflows" <<<"$out"'
cfg '{"triggerWorkflows":true}'; b 1
check "triggerWorkflows true: no line" '! grep -q "^triggerWorkflows" <<<"$out"'
cfg '{"triggerWorkflows":false}'; b 1
check "triggerWorkflows false: the line" 'grep -qx "triggerWorkflows: false" <<<"$out"'
# --owner (optivem/claude-skills#657): the owning run's workers commit with OPTIVEM_OWNER set, so they never see the
# "this clone is owned by" note that every other session's commit gets.
cfg '{"reviewGate":"none"}'
out="$(bash "$scripts/brief.sh" commit-cmd -C "$tmp/clone" --lanes 2 --owner "implement run o/home#1" 2>&1)"; rc=$?
check "--owner: OPTIVEM_OWNER in front of the commit command" '[ $rc -eq 0 ] && is "OPTIVEM_OWNER='"'"'implement run o/home#1'"'"' $(gho " --no-push --files-only")"'
ocmd="$(sed -n 's/^commit: //p' <<<"$out")"; rm -f "$tmp/gho.log"
eval "$ocmd --paths 'a.txt b.txt' 'msg (o/r#1)'" >/dev/null 2>&1
check "--owner: the command runs as printed, OPTIVEM_OWNER in its environment" '[ "$(paste -sd "|" "$tmp/gho.log")" = "owner=implement run o/home#1|--yes|--no-push|--files-only|--repo|$ctop|--workspace=$ctop/.git/optivem-workspace|--paths|a.txt b.txt|msg (o/r#1)" ] || { cat "$tmp/gho.log"; false; }'
bash "$scripts/brief.sh" commit-cmd -C "$tmp/clone" --lanes 1 --owner "it's" >/dev/null 2>&1
check "--owner with a single quote: exit 2" '[ $? -eq 2 ]'

# gateUnits (optivem/claude-skills#656): a `gate-units: yes` line only when the setting is non-empty
cfg '{}'; b 1
check "gateUnits default []: no gate-units line" '! grep -q "^gate-units" <<<"$out"'
cfg '{"gateUnits":[]}'; b 1
check "gateUnits []: no gate-units line" '! grep -q "^gate-units" <<<"$out"'
cfg '{"gateUnits":[{"paths":["api/**"],"command":"make api"}]}'; b 2
check "gateUnits set: gate-units: yes" '[ $rc -eq 0 ] && grep -qx "gate-units: yes" <<<"$out"'
cfg '{"reviewGate":"none"}'; b 1
check "reviewGate none, one lane: still --no-push, a high-risk ticket must not go out (#1113)" 'is "$(gho " --no-push")" && grep -q "^review: no" <<<"$out" && grep -q "^local: the commit stays local" <<<"$out"'
b 2
check "two lanes: --no-push --files-only even with reviewGate none" 'is "$(gho " --no-push --files-only")" && grep -q "^lanes:" <<<"$out"'
check "two lanes: the lanes line tells the worker to check git diff -- <file> before each commit (optivem/claude-skills#817)" 'grep -q "^lanes: .*git diff -- <file>.*another lane" <<<"$out"'
check "two lanes: a new or deleted file is staged only with its own commit, on an index nobody else staged in (optivem/claude-skills#957)" 'grep -q "^lanes: .*stage a new or deleted file only in the same command line as its commit.*git diff --cached --name-only" <<<"$out"'
# A lane's own clone (lane-clone.sh, optivem/claude-skills#959): --no-push also with one lane and no review gate.
echo x >"$tmp/clone/.git/optivem-lane"; b 1
check "a lane's own clone: --no-push, no --files-only, and why" 'is "$(gho " --no-push")" && grep -q "^local: this clone is the lane.s own and cannot push" <<<"$out" && ! grep -q "^lanes:" <<<"$out"'
rm "$tmp/clone/.git/optivem-lane"
# Fake custom commit commands: one whose --help lists --no-push and --files-only, one that lists neither
# (gh-optivem v1.7.1 rejected --no-push, optivem/claude-skills#573).
printf '#!/usr/bin/env bash\necho "usage: full [--repo r] [--no-push] [--files-only] [--yes]"\n' >"$tmp/full.sh"
printf '#!/usr/bin/env bash\necho "usage: bare [--repo r] [--yes]"\n' >"$tmp/bare.sh"
cfg "{\"commitCommand\":\"bash $tmp/full.sh\",\"localStackGate\":\"run\"}"; b 1
check "custom command gets --no-push, --repo <clone> with one lane too" '[ "$(grep ^commit: <<<"$out")" = "commit: bash $tmp/full.sh --yes --no-push --repo $ctop" ] && ! grep -q "^note:" <<<"$out"'
check "localStackGate run" 'grep -q "^gate: run the full gate" <<<"$out"'
# gateTests (optivem/claude-skills#793, #831): push (the default) runs the unit suite once per clone before each push; lane once per lane; ticket restores the full gate per ticket.
check "gateTests push by default: per-ticket compile + lint + own tests, unit suite once before each push" 'grep -q "^tests: per ticket, gate on compile + lint + the ticket.s own new or changed tests only" <<<"$out" && grep -q "run once per clone, right before its push" <<<"$out" && grep -q "unit suite: push sweep" <<<"$out"'
cfg '{"gateTests":"lane"}'; b 1
check "gateTests lane: unit suite once per lane, at its end" 'grep -q "^tests: per ticket, gate on compile + lint" <<<"$out" && grep -q "run once per lane, at its end" <<<"$out" && [ "$(grep -c "^tests:" <<<"$out")" -eq 1 ]'
cfg '{"gateTests":"ticket"}'; b 1
check "gateTests ticket: the full gate before each ticket's commit" 'grep -q "^tests: run the full gate, unit suite included, before each ticket.s commit$" <<<"$out" && [ "$(grep -c "^tests:" <<<"$out")" -eq 1 ]'
cfg "{\"commitCommand\":\"bash $tmp/full.sh\",\"localStackGate\":\"run\"}"  # back to the custom command for the checks below
b 3
check "custom command, 2+ lanes: --no-push --files-only --repo <clone>" '[ "$(grep ^commit: <<<"$out")" = "commit: bash $tmp/full.sh --yes --no-push --files-only --repo $ctop" ]'
cfg "{\"commitCommand\":\"bash $tmp/bare.sh\"}"; b 1
check "custom command without --no-push: falls back to gh optivem commit --no-push, says so" 'is "$(gho " --no-push")" && grep -q "^note: .*bare.sh.*--no-push" <<<"$out"'
b 2
check "custom command without --files-only, 2+ lanes: gh optivem commit --no-push --files-only" 'is "$(gho " --no-push --files-only")" && grep -q "^note: " <<<"$out"'
cfg "{\"commitCommand\":\"bash $tmp/bare.sh\",\"reviewGate\":\"none\"}"; b 1
check "custom command without --no-push, reviewGate none: falls back too" 'is "$(gho " --no-push")" && grep -q "^note: " <<<"$out"'
cfg '{}'; out="$(STUB_GHO_VERSION=v1.15.1 bash "$scripts/brief.sh" commit-cmd -C "$tmp/clone" --lanes 1 2>&1)"; rc=$?
check "a too old gh-optivem: exit 1 with the upgrade command, no commit line" '[ $rc -eq 1 ] && grep -q "gh extension upgrade optivem" <<<"$out" && ! grep -q "^commit:" <<<"$out"'
bash "$scripts/brief.sh" commit-cmd -C "$tmp/clone" --lanes x >/dev/null 2>&1
check "bad --lanes: exit 2" '[ $? -eq 2 ]'
bash "$scripts/brief.sh" nope >/dev/null 2>&1
check "unknown subcommand: exit 2" '[ $? -eq 2 ]'

# groups (optivem/claude-skills#579, #959): tickets naming the same part of a file stay in one group, in order; a shared file alone does not tie them; groups packed onto N workers
# by their estimates; a ticket with no files falls back to one group.
g() { out="$(printf "$1" | bash "$scripts/brief.sh" groups --workers "$2" 2>"$tmp/err")"; rc=$?; }
g 'a#1\tmedium\tskills/x/SKILL.md::a\na#2\tsmall\tREADME.md\na#3\tsmall\tskills/x/SKILL.md::a scripts/y.sh::b\na#4\tbig\tscripts/z.sh\na#5\tsmall\tscripts/y.sh::b\n' 4
check "groups: the same part joins, ticket order kept" 'grep -q "^group [0-9] ~50 min: a#1 a#3 a#5$" <<<"$out"'
check "groups: one worker per disjoint group, no more than needed" '[ "$(grep -c "^group" <<<"$out")" -eq 3 ] && grep -q "~90 min: a#4$" <<<"$out" && grep -q "~10 min: a#2$" <<<"$out"'
g 'a#1\tmedium\tf1\na#2\tmedium\tf2\na#3\tsmall\tf3\na#4\tsmall\tf4\na#5\t20\tf5\n' 2
check "groups: packed onto 2 workers, balanced by estimate" '[ "$(grep -c "^group" <<<"$out")" -eq 2 ] && grep -q "^group 1 ~50 min: a#1 a#5$" <<<"$out" && grep -q "^group 2 ~50 min: a#2 a#3 a#4$" <<<"$out"'
g 'a#1\tsmall\tf1\na#2\tsmall\t\na#3\tsmall\tf3\n' 3
check "groups: a ticket with no files: fallback, one group in order" 'grep -q "^fallback: no files known for a#2" <<<"$out" && [ "$(grep -c "^group" <<<"$out")" -eq 1 ] && grep -q "^group 1 ~30 min: a#1 a#2 a#3$" <<<"$out"'
g 'a#1\tbig\tf1 f2 f3\na#2\tbig\tf1 f4 f5\na#3\tbig\tf6::x\na#4\tbig\tf6::y\n' 4
check "groups: one shared file of several, or another part of it, ties nothing (optivem/claude-skills#959, #983)" '[ "$(grep -c "^group" <<<"$out")" -eq 4 ] && ! grep -q "^shared:" <<<"$out"'
# optivem/claude-skills#983: most code files shared and no parts named: one group, in order, and why (the files of
# optivem/gh-optivem#627 and #632)
k=internal/kickoff; ui="$k/ui"
f627="$ui/server.go $ui/ui.go $ui/page/app.js $ui/page/style.css $ui/ui_test.go $k/agent.go $k/reviewer.go $k/run.go internal/atdd/assets/runtime/agents/kickoff/ux-prototyper.md internal/atdd/runtime/agents/embed_test.go README.md docs/cli-reference.md"
f632="$ui/ui.go $ui/page/app.js $ui/page/index.html $ui/page/style.css $ui/ui_test.go README.md docs/cli-reference.md"
g "o#627\tbig\t$f627\no#632\tbig\t$f632\n" 4
check "groups: #627 and #632 share most code files: one group, in order" 'grep -q "^group 1 ~180 min: o#627 o#632$" <<<"$out" && [ "$(grep -c "^group" <<<"$out")" -eq 1 ]'
check "groups: and why, docs not counted" 'grep -q "^shared: o#632 after o#627: 4 of 5 code files shared, no parts named (" <<<"$out"'
g 'a#1\tbig\ta.go::x b.go::y\na#2\tbig\ta.go::p b.go::q\n' 4
check "groups: shared files with different named parts: separate groups" '[ "$(grep -c "^group" <<<"$out")" -eq 2 ]'
g 'a#1\tbig\ta.go::x\na#2\tbig\ta.go\n' 4
check "groups: a part named on one side only is no part named" 'grep -q "^group 1 ~180 min: a#1 a#2$" <<<"$out"'
g 'a#1\tbig\ta.go README.md docs/x.md\na#2\tbig\tb.go README.md docs/x.md\n' 4
check "groups: shared docs don't count" '[ "$(grep -c "^group" <<<"$out")" -eq 2 ]'
g 'a#1\tbig\ta.go b.go\na#2\tbig\ta.go c.go\n' 4
check "groups: exactly half is enough" 'grep -q "^shared: a#2 after a#1: 1 of 2 " <<<"$out" && [ "$(grep -c "^group" <<<"$out")" -eq 1 ]'
g 'a#1\tbig\tf1\na#2\tbig\tf2 ::1\na#3\tbig\tf3\na#4\tbig\tf4 ::1\n' 4
check "groups: a common :: entry ties a ticket to its blocker" '[ "$(grep -c "^group" <<<"$out")" -eq 3 ] && grep -q "a#2 a#4$" <<<"$out"'
g 'a#1\tsmall\tf1,f2::p\na#2\tsmall\tf3\na#3\tsmall\tf2::p f4\n' 3
check "groups: a comma-separated file list is split like a space-separated one" 'grep -q "^group [0-9] ~20 min: a#1 a#3$" <<<"$out" && [ "$(grep -c "^group" <<<"$out")" -eq 2 ]'
# workers (optivem/claude-skills#1044): a lane's tickets split into consecutive workers, at most one big or two small each
w() { out="$(printf "$1" | bash "$scripts/brief.sh" workers -C "$tmp/clone" 2>"$tmp/err")"; rc=$?; }
five='a#1\tsmall\na#2\tsmall\na#3\tsmall\na#4\tsmall\na#5\tsmall\n'
cfg '{}'; w "$five"
check "workers: five small tickets: three workers, in order" '[ $rc -eq 0 ] && [ "$out" = "$(printf "worker 1: a#1 a#2\nworker 2: a#3 a#4\nworker 3: a#5")" ]'
w 'a#1\tsmall\na#2\tbig\na#3\tmedium\na#4\t10\tf1\r\na#5\t5\na#6\t30\n'
check "workers: a medium or big ticket has a worker of its own; minutes up to 10 are small" '[ "$out" = "$(printf "worker 1: a#1\nworker 2: a#2\nworker 3: a#3\nworker 4: a#4 a#5\nworker 5: a#6")" ]'
cfg '{"implement":{"workerTickets":null}}'; w "$five"
check "workers: workerTickets null: no limit" '[ $rc -eq 0 ] && [ "$out" = "worker 1: a#1 a#2 a#3 a#4 a#5" ]'
cfg '{"implement":{"workerTickets":0}}'; w "$five"
check "workers: a bad workerTickets: exit 1, says what to set" '[ $rc -eq 1 ] && [ -z "$out" ] && grep -q "implement.workerTickets is .0.: set a whole number" "$tmp/err"'
cfg '{}'; w 'a#1\tsmall\na#2\t\n'
check "workers: an unknown size: exit 2, names the ticket, prints no split" '[ $rc -eq 2 ] && [ -z "$out" ] && grep -q "a#2: size" "$tmp/err"'
printf 'a#1\tsmall\tf1\n' | bash "$scripts/brief.sh" groups >/dev/null 2>&1
check "groups without --workers: exit 2" '[ $? -eq 2 ]'
# --workers auto (optivem/claude-skills#944): the cap of worker-cap.sh, on stubbed /proc files: 12 idle cores
mkdir -p "$tmp/capbin" "$tmp/proc"
printf '#!/usr/bin/env bash\necho Linux\n' > "$tmp/capbin/uname"
printf '#!/usr/bin/env bash\ncp "%s/stat2" "%s/stat"\n' "$tmp/proc" "$tmp/proc" > "$tmp/capbin/sleep"; chmod +x "$tmp/capbin/"*
echo 'MemAvailable: 33554432 kB' > "$tmp/proc/meminfo"
export OPTIVEM_LOAD_DIR="$tmp/load"
ga() { local c='cpu0 1\ncpu1 1\ncpu2 1\ncpu3 1\ncpu4 1\ncpu5 1\ncpu6 1\ncpu7 1\ncpu8 1\ncpu9 1\ncpu10 1\ncpu11 1\n' in="$1"; shift
  printf "cpu 0 0 0 0\n$c" > "$tmp/proc/stat"; printf "cpu 0 0 0 100\n$c" > "$tmp/proc/stat2"
  out="$(printf "$in" | PATH="$tmp/capbin:$PATH" WORKER_CAP_PROC="$tmp/proc" bash "$scripts/brief.sh" groups --workers auto "$@" 2>&1)"; rc=$?; }
six='a#1\tmedium\tf1\na#2\tmedium\tf2\na#3\tmedium\tf3\na#4\tmedium\tf4\na#5\tmedium\tf5\na#6\tmedium\tf6\n'
ga "$six"; check "groups auto: the cap line first, then more than 4 workers" '[ $rc -eq 0 ] && head -1 <<<"$out" | grep -q "^workers 6: 0 running " && [ "$(grep -c "^group" <<<"$out")" -eq 6 ]'
ga 'a#1\tbig\tf1\na#2\tsmall\tf2\na#3\tsmall\tf3\na#4\tsmall\tf4\n'
check "groups auto: no worker that shortens nothing" '[ "$(grep -c "^group" <<<"$out")" -eq 2 ] && grep -q "^group 2 ~30 min: a#2 a#3 a#4$" <<<"$out"'
ga "$six" --used 5; check "groups auto: --used leaves the rest of the cap of 8" '[ "$(grep -c "^group" <<<"$out")" -eq 3 ]'
ga "$six" --used 8; check "groups auto: no worker left: one group, and it waits" '[ "$(grep -c "^group" <<<"$out")" -eq 1 ] && grep -q "^workers 8: .*; no worker is free: this clone.s lane waits for one$" <<<"$out"'
rm "$tmp/proc/meminfo"; ga "$six"; check "groups auto: an unreadable load is said, 2 is used" 'grep -q "^workers 2: .*cannot be read" <<<"$out" && [ "$(grep -c "^group" <<<"$out")" -le 2 ]'
g "$six" 4x; check "groups: a bad --workers: exit 2" '[ $rc -eq 2 ]'

# optivem/claude-skills#1027: the usage is the header's Usage lines, and every mode of the dispatch has one
want="$(sed -n '/^# Usage: /s/^# //p' "$scripts/brief.sh")"
out="$(bash "$scripts/brief.sh" 2>&1)"; rc=$?
check "usage: exit 2, the header's Usage lines and nothing else" '[ $rc -eq 2 ] && [ -n "$want" ] && [ "$out" = "$want" ]'
modes="$(sed -n '/^case "${1:-}" in$/,/^esac$/s/^  \([a-z][a-z-]*\)).*/\1/p' "$scripts/brief.sh")"
check "usage: the modes are read from the dispatch" '[ -n "$modes" ]'
for m in $modes; do check "usage: shows mode $m" 'grep -q "^Usage: brief.sh $m " <<<"$out"'; done

echo "brief.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
