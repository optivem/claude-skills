#!/usr/bin/env bash
# Tests for scripts/status.sh: the inbox, stories, the pipelines and the scope
# (the other cases: status.test.sh). Run: bash scripts/tests/status-inbox.test.sh
# Also named, so that run.sh selects this part for them: run-ticket.sh, run-ticket.test.sh.
set -uo pipefail
. "$(dirname "$0")/status-lib.sh"

case="inbox (optivem/claude-skills#788)"
echo '{"login": "me"}' > "$STUB_DIR/user.json"
# #101 tests, #102 code, #103 code you reviewed at an older commit (back), #104 tests you reviewed at its head (the author's move),
# #105 a draft code PR, #106 no label, #107 you reviewed it (older commit) with no label (back).
cat > "$STUB_DIR/pulls.json" <<'JSON'
[{"number": 101, "head": {"sha": "a1"}, "html_url": "https://github.com/o/r/pull/101", "labels": [{"name": "Tests"}], "title": "Tests PR", "draft": false},
 {"number": 102, "head": {"sha": "b1"}, "html_url": "https://github.com/o/r/pull/102", "labels": [{"name": "code"}], "title": "Code PR", "draft": false},
 {"number": 103, "head": {"sha": "c2"}, "html_url": "https://github.com/o/r/pull/103", "labels": [{"name": "code"}], "title": "Fixed PR", "draft": false},
 {"number": 104, "head": {"sha": "d1"}, "html_url": "https://github.com/o/r/pull/104", "labels": [{"name": "tests"}], "title": "Reviewed PR", "draft": false},
 {"number": 105, "head": {"sha": "e1"}, "html_url": "https://github.com/o/r/pull/105", "labels": [{"name": "code"}], "title": "Draft PR", "draft": true},
 {"number": 106, "head": {"sha": "f1"}, "html_url": "https://github.com/o/r/pull/106", "labels": [], "title": "Plain PR", "draft": false},
 {"number": 107, "head": {"sha": "g2"}, "html_url": "https://github.com/o/r/pull/107", "labels": [], "title": "Back plain", "draft": false}]
JSON
echo '[{"user": {"login": "other"}, "state": "APPROVED", "commit_id": "zz"}, {"user": {"login": "me"}, "state": "CHANGES_REQUESTED", "commit_id": "c1"}]' > "$STUB_DIR/reviews.103.json"
echo '[{"user": {"login": "me"}, "state": "APPROVED", "commit_id": "d1"}]' > "$STUB_DIR/reviews.104.json"
echo '[{"user": {"login": "me"}, "state": "COMMENTED", "commit_id": "g1"}]' > "$STUB_DIR/reviews.107.json"
for n in 101 102 106; do echo '[]' > "$STUB_DIR/reviews.$n.json"; done
run
has "inbox${tab}1${tab}back${tab}https://github.com/o/r/pull/103${tab}Fixed PR${tab}fixes pushed after your review${tab}re-review it, then approve or request changes"
has "inbox${tab}1${tab}back${tab}https://github.com/o/r/pull/107${tab}Back plain${tab}fixes pushed after your review${tab}re-review it, then approve or request changes"
has "inbox${tab}2${tab}human$tab#6${tab}Needs a person${tab}needs a person$tab/optivem:unblock o/r#6"
lacks "inbox${tab}3${tab}tests${tab}https://github.com/o/r/pull"
lacks "inbox${tab}4"
lacks "inbox${tab}1${tab}back${tab}https://github.com/o/r/pull/102"
# Stories (optivem/claude-skills#815): two in Tests In Review (the older first), one in Tests Approved, one in Code In Progress.
export STATUS_NOW=1796000000   # 2026-11-30T23:33:20Z
jq '. + [{"number": 61, "title": "Newer review", "body": "", "labels": [{"name": "status:tests-in-review"}], "updated_at": "2026-11-29T00:00:00Z", "assignees": []},
         {"number": 62, "title": "Older review", "body": "", "labels": [{"name": "Status:Tests-In-Review"}], "updated_at": "2026-11-20T00:00:00Z", "assignees": []},
         {"number": 63, "title": "Approved long", "body": "", "labels": [{"name": "status:tests-approved"}], "updated_at": "2026-11-10T00:00:00Z", "assignees": []},
         {"number": 64, "title": "Coding", "body": "", "labels": [{"name": "status:code-in-progress"}], "updated_at": "2026-11-01T00:00:00Z", "assignees": []}]' "$STUB_DIR/issues.json" > "$tmp/issues.story"
cp "$STUB_DIR/issues.json" "$tmp/issues.keep3"; cp "$tmp/issues.story" "$STUB_DIR/issues.json"
run
has "inbox${tab}3${tab}tests${tab}o/r#62${tab}Older review${tab}story tests waiting for your review on trunk${tab}review its tests, then approve them (Tests Approved)"
has "inbox${tab}3${tab}tests${tab}o/r#61${tab}Newer review${tab}story tests waiting for your review on trunk${tab}review its tests, then approve them (Tests Approved)"
ok "[$case] stories oldest first" "$([ "$(grep -P "^o/r\tinbox\t3" <<<"$out" | cut -f5 | tr '\n' ' ')" = "o/r#62 o/r#61 " ]; echo $?)"
has "story${tab}Tests In Review${tab}2"
has "story${tab}Tests Approved${tab}1"
has "story${tab}Code In Progress${tab}1"
has "story${tab}Done${tab}0"
has "story-waiting$tab#62${tab}Older review${tab}Tests In Review${tab}10d"
has "story-waiting$tab#63${tab}Approved long${tab}Tests Approved${tab}20d"
lacks "story-waiting$tab#61"
lacks "story-waiting$tab#64"
cp "$repo/.claude/optivem.json" "$tmp/settings.keep3"; jq '. + {storyWaitDays: 15}' "$tmp/settings.keep3" > "$repo/.claude/optivem.json"
run; lacks "story-waiting$tab#62"; has "story-waiting$tab#63${tab}Approved long${tab}Tests Approved${tab}20d"
cp "$tmp/settings.keep3" "$repo/.claude/optivem.json"; cp "$tmp/issues.keep3" "$STUB_DIR/issues.json"; unset STATUS_NOW; run
lacks "inbox${tab}5"
lacks "inbox${tab}2${tab}human$tab#11"
ok "[$case] ranked order, one pass" "$([ "$(grep -P "^o/r\tinbox\t[0-9]" <<<"$out" | cut -f3 | tr '\n' ' ')" = "1 1 2 " ]; echo $?)"
jq '. + {inbox: {readyBuffer: 5}}' "$repo/.claude/optivem.json" > "$tmp/inbox.json"; cp "$repo/.claude/optivem.json" "$tmp/settings.keep2"; cp "$tmp/inbox.json" "$repo/.claude/optivem.json"
run; has "inbox${tab}5${tab}refine${tab}o/r${tab}refine more tickets${tab}only 4 of 5 refined (Todo) tickets ready${tab}/optivem:refine o/r"
cp "$tmp/settings.keep2" "$repo/.claude/optivem.json"
rm -f "$STUB_DIR/pulls.json"
run; has "inbox${tab}error${tab}could not list the open pull requests"
has "inbox${tab}2${tab}human$tab#6${tab}Needs a person${tab}needs a person$tab/optivem:unblock o/r#6"
rm -f "$STUB_DIR/user.json"

# The pipelines, read by gh optivem actions status (optivem/claude-skills#901); actionsStatusCommand is an override.
printf '{"homeRepo": "none"}\n' > "$repo/.claude/optivem.json"
actions() { printf '{"repos":[{"repo":"o/r","errors":[%s],"workflows":[%s]}]}' "$1" "$2" > "$STUB_DIR/actions.json"; }
wf() { printf '{"role":"pipeline","file":"%s","name":"%s","enabled":true,"state":"%s","conclusion":null,"url":"u-%s","at":%s,"waiting":%s%s}' "$1" "$1" "$2" "$1" "$3" "${4:-null}" "${5:-}"; }
case="pipelines pass"; actions "" "$(wf ci pass '"t"'),$(wf new none null)"; run; has "pipeline${tab}pass"
case="pipelines none"; actions "" ""; run; has "pipeline${tab}none"
case="pipelines red and waiting"
actions "" "$(wf ci fail '"t"' null ',"tracking":["o/r#3","o/x#4"]'),$(wf qa fail '"t"' null ',"tracking":[]'),$(wf odd fail '"t"' null ',"trackingError":"HTTP 403"'),$(wf rel waiting '"t"' '{"environment":"prod","hours":30,"url":"w"}')"
run; has "pipeline${tab}fail${tab}ci${tab}u-ci${tab}tracked${tab}o/r#3,o/x#4"; has "pipeline${tab}fail${tab}qa${tab}u-qa${tab}untracked"
has "pipeline${tab}fail${tab}odd${tab}u-odd${tab}tracking-unknown${tab}HTTP 403"; has "pipeline${tab}waiting${tab}rel${tab}w${tab}prod${tab}30h"; lacks "pipeline${tab}pass"
case="pipelines not read whole"; actions '"could not read the last run of qa: HTTP 500","could not list the runs waiting for approval: HTTP 403"' "$(wf ci pass '"t"')"
run; has "pipeline${tab}error${tab}could not read the last run of qa: HTTP 500"; has "pipeline${tab}error${tab}could not list the runs waiting for approval: HTTP 403"; lacks "pipeline${tab}pass"
case="gh-optivem too old"; export STUB_GHO_VERSION=v1.18.1; run; unset STUB_GHO_VERSION
ok "[$case] an error line with the upgrade command" "$(grep "^o/r${tab}pipeline${tab}error${tab}" <<<"$out" | grep -qF 'gh extension upgrade optivem'; echo $?)"; lacks "pipeline${tab}pass"

case="homeRepo none"
printf '{"actionsStatusCommand": "echo ok", "homeRepo": "none"}\n' \
  > "$repo/.claude/optivem.json"
run; ok "[$case] exit 0 (got $rc)" "$rc"
lacks "last-run"

case="repeated --repo"
repo2="$tmp/repo2"; mkdir -p "$repo2"; git -C "$repo2" init -q; git -C "$repo2" remote add origin https://github.com/o/r2.git
repo3="$tmp/repo3"; mkdir -p "$repo3"; git -C "$repo3" init -q; git -C "$repo3" remote add origin https://github.com/o/r3.git
out="$(bash "$scripts/status.sh" -C "$repo" --repo r --repo o/r2 2>"$tmp/err")"; rc=$?
ok "[$case] exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
grep -q "^o/r2${tab}source" <<<"$out"; ok "[$case] second repo is counted" $?
! grep -q "^o/r3${tab}" <<<"$out"; ok "[$case] a repo not named is left out" $?
bash "$scripts/status.sh" -C "$repo" --repo r --repo nope >/dev/null 2>"$tmp/err"; rc=$?
ok "[$case] an unknown repo fails (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
grep -q "no repo 'nope'" "$tmp/err"; ok "[$case] the error names it" $?

case="issues unreadable"
mv "$STUB_DIR/issues.json" "$STUB_DIR/issues.off"
run; ok "[$case] exit 0 (got $rc)" "$rc"
has "error${tab}could not list the open issues"


case="--scope"
export OPTIVEM_REPOS_FILE=testscope.json
bash "$scripts/status.sh" -C "$repo" --scope >/dev/null 2>"$tmp/err"; rc=$?
ok "[$case] no scope file fails (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
echo '{"repos": ["repo3", "repo2"]}' > "$repo2/$OPTIVEM_REPOS_FILE"
out="$(bash "$scripts/status.sh" -C "$repo" --scope 2>"$tmp/err")"; rc=$?
ok "[$case] exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "[$case] the file order is kept (r3 before r2)" "$([ "$(grep -n "^o/r3${tab}" <<<"$out" | head -1 | cut -d: -f1)" -lt "$(grep -n "^o/r2${tab}" <<<"$out" | head -1 | cut -d: -f1)" ]; echo $?)"
ok "[$case] each repo's lines stay together although the repos are read in parallel (optivem/home#51)" "$([ "$(grep -n "^o/r3${tab}" <<<"$out" | tail -1 | cut -d: -f1)" -lt "$(grep -n "^o/r2${tab}" <<<"$out" | head -1 | cut -d: -f1)" ]; echo $?)"
! grep -q "^o/r${tab}" <<<"$out"; ok "[$case] an unlisted repo is left out" $?
rm -f "$tmp/waits.log"; LEFT=100 bash "$scripts/status.sh" -C "$repo" --scope >/dev/null 2>&1
ok "[$case] a low allowance is checked before the repo loop (optivem/claude-skills#1106)" "$(grep -q 'allowance low (100 calls left)' "$tmp/waits.log"; echo $?)"
unset OPTIVEM_REPOS_FILE

echo "status-inbox: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
