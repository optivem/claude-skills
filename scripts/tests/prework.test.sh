#!/usr/bin/env bash
# Tests for scripts/prework.sh (optivem/claude-skills#345) with `gh` stubbed: one JSON line per ticket with state,
# assignees, labels, type, open blockers, the not_before verdict and the refined fields. No network.
# Run: bash scripts/tests/prework.test.sh
set -uo pipefail
unset CLAUDE_CODE_SESSION_ID   # run-log.sh records it as a line of its own (optivem/claude-skills#984)
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$(cd "$(dirname "$0")" && pwd)/ticket-lock-stub.sh"
pass=0; fail=0
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin" "$tmp/clone"
git -C "$tmp/clone" init -q && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

# gh stub. #1: refined, assigned, Bug, blocked by one open and one closed issue. #2: no Done when, an unticked open
# question, waits on release 9.0.0. #3: Done when and a ticked question, Not before 1.0.0 (released). #4: closed.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
filter=""; path=""; gn=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; repos/*|user) path="$1"; shift ;; graphql) path=graphql; shift ;; n=*) gn="${1#n=}"; shift ;; *) shift ;; esac; done
[ -z "${GH_LOG:-}" ] || echo "$path" >> "$GH_LOG"
issue() { jq -nc --arg b "$2" --arg s "$3" --arg t "$4" --argjson a "$5" --argjson l "$6" \
  '{number: $ARGS.positional[0]|tonumber, title: ("T" + $ARGS.positional[0]), created_at: "2026-01-01T00:00:00Z", comments: (($ARGS.positional[0]|tonumber) as $n | if ($n >= 7 and $n <= 11) or $n == 20 or $n == 21 or ($n >= 30 and $n <= 33) then 1 else 0 end), state: $s, body: $b, type: (if $t == "" then null else {name: $t} end), author_association: "OWNER",
    assignees: ($a | map({login: .})), labels: ($l | map({name: .})),
    sub_issues_summary: (if $ARGS.positional[0] == "2" then {total: 3, completed: 1} else null end)}' --args "$1"; }
[ "$path" = repos/o/r/issues/1 ] && sleep 1  # the first ticket is the slowest: order must not follow finishing time
case "$path" in
  repos/o/r/issues/1) issue 1 $'## Why\nx\n\nTouches: scripts/a.sh, skills/b/SKILL.md \n\n## Done when\n- it works\n' open Bug '["me"]' '["deferred"]' ;;
  repos/o/r/issues/2) issue 2 $'## Why\nx\n\n## Open questions\n- [ ] which one?\n- [x] other\n\n## Decisions\n- a\n\nNot before: 9.0.0\n' open "" '[]' '[]' ;;
  repos/o/r/issues/3) issue 3 $'## Done when\r\n- ok\r\n\r\n## Open questions\r\n- [x] answered\r\n\r\nNot before: 1.0.0\r\n' open Task '[]' '[]' ;;
  repos/o/r/issues/5) issue 5 $'**Why**: x

**Done when**
- ok

**Open questions**
- [ ] q?

**Decisions**
- a
' open "" '[]' '[]' ;;
  repos/o/r/issues/6) issue 6 $'**Why**: x

**Touches**: lib/ (one Go package)

**Done when**: it works

**Open questions**
- [x] q?

**Steps**
- [ ] not a question
' open "" '[]' '[]' ;;
  repos/o/r/issues/7) issue 7 $'## Done when
- ok
' open "" '[]' '[]' ;;
  repos/o/r/issues/8) issue 8 $'## Done when
- ok
' open "" '[]' '[]' ;;
  repos/o/r/issues/9) issue 9 $'## Done when
- ok
' open "" '[]' '[]' ;;
  repos/o/r/issues/250) issue 250 $'<!-- from the app -->\r\n![Screenshot](https://github.com/user-attachments/assets/ab-12)\r\n<img width="400" alt="x" src="https://github.com/user-attachments/assets/cd-34" />\r\n' open "" '[]' '[]' ;;
  repos/o/r/issues/26[0-9]|repos/o/r/issues/27[0-2]) n="${path##*/}"; dw=$'## Done when\n- ok\n\n'
    case "$n" in
      260) b=$'## Design\r\n\r\nDesign status: approved (2026-12-22)\r\n\r\n- **Boundaries**: x\r\n' ;;
      261) b=$'## Design\n\nDesign status: draft\n\n- **Boundaries**: x\n\nDesign status: approved (2026-12-22)\n' ;;
      262) b=$'## Design\n\nDesign status: approved\n' ;;
      263) b=$'## Design\n\n- **Boundaries**: approved by the team\n' ;;
      264) b=$'## Design\n\nDesign status: cleared (2026-12-22)\nno boundary changes\n' ;;
      265) b=$'## Design notes\n\nDesign status: approved (2026-12-22)\n' ;;
      266) b=$'```\n## Design\n\nDesign status: approved (2026-12-22)\n```\n' ;;
      267) b=$'## Design\n\nDesign status: not approved (2026-12-22)\n' ;;
      268) b=$'## Design\n' ;;
      269) b=$'## Mockup\n\nMockup status: draft\n' ;;
      270) b=$'## Mockup\r\n\r\nMockup status: approved (2026-12-31)\r\n\r\ndocs/mockups/x.html\r\n' ;;
      271) b=$'## Mockup\n\nMockup status: cleared (2026-12-31)\na wording fix\n' ;;
      272) b=$'## Mockup\n\nMockup status: accepted\n' ;;
    esac; issue "$n" "$dw$b" open "" '[]' '[]' ;;
  repos/o/r/issues/251) issue 251 '' open "" '[]' '[]' ;;
  repos/o/r/issues/252) issue 252 $'https://github.com/user-attachments/assets/ab-12\nThe total is wrong here.' open "" '[]' '[]' ;;
  repos/o/r/issues/280) echo '{"number":280,"title":"T280","state":"open","comments":1,"body":"## Done when\n- ok\n","assignees":[],"labels":[],"created_at":"2026-01-01T00:00:00Z","author_association":"OWNER"}' ;;
  repos/o/r/issues/280/comments) jq -nc '[{author_association:"OWNER",user:{login:"me"},created_at:"2026-01-02T00:00:00Z",body:("x" * 200000)}]' | jq -c "$filter" ;;
  repos/o/r/issues/281) echo '{"number":281,"title":"T281","state":"open","comments":0,"body":"x","assignees":[],"labels":"broken","created_at":"2026-01-01T00:00:00Z"}' ;;
  repos/o/r/issues/10|repos/o/r/issues/11) issue "${path##*/}" $'## Done when
- ok
' open "" '[]' '[]' ;;
  repos/o/r/issues/10/events) echo '[{"event":"labeled","label":{"name":"stuck"},"created_at":"2026-01-02T00:00:01Z"},{"event":"unlabeled","label":{"name":"stuck"},"created_at":"2026-01-03T00:00:00Z"},{"event":"assigned","created_at":"2026-01-03T00:00:00Z"}]' | jq -c "$filter" ;;
  repos/o/r/issues/11/events) echo '[{"event":"unlabeled","label":{"name":"deferred"},"created_at":"2026-01-01T13:00:00Z"},{"event":"labeled","label":{"name":"decision"},"created_at":"2026-01-01T01:00:00Z"},{"event":"unlabeled","label":{"name":"decision"},"created_at":"2026-01-01T02:00:00Z"},{"event":"unlabeled","label":{"name":"P1"},"created_at":"2026-01-01T02:00:00Z"},{"event":"labeled","label":{"name":"P1"},"created_at":"2026-01-01T03:00:00Z"}]' | jq -c "$filter" ;;
  repos/o/r/issues/20/events|repos/o/r/issues/21/events) echo '[{"event":"labeled","label":{"name":"deferred"},"created_at":"2026-01-01T00:00:00Z","actor":{"login":"me"}},{"event":"unlabeled","label":{"name":"deferred"},"created_at":"2026-01-05T10:00:00Z","actor":{"login":"me"}},{"event":"labeled","label":{"name":"stuck"},"created_at":"2026-01-05T10:00:01Z","actor":{"login":"me"}}]' | jq -c "$filter" ;;
  repos/o/r/issues/20/comments) echo '[{"author_association":"OWNER","user":{"login":"me"},"created_at":"2026-01-05T10:00:03Z","body":"Relabelled deferred → stuck (plugin migration)"}]' | jq -c "$filter" ;;
  repos/o/r/issues/21/comments) echo '[{"author_association":"OWNER","user":{"login":"me"},"created_at":"2026-01-02T00:00:00Z","body":"Resume notes: x"}]' | jq -c "$filter" ;;
  repos/o/r/issues/30/comments) echo '[{"author_association":"OWNER","created_at":"2026-01-01T00:00:00Z","body":"In run o/r#91"},{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"In run o/r#90"}]' | jq -c "$filter" ;;
  repos/o/r/issues/31/comments) echo '[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"In run o/r#91"}]' | jq -c "$filter" ;;
  repos/o/r/issues/32/comments) echo '[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"I will take this one myself."}]' | jq -c "$filter" ;;
  repos/o/r/issues/33/comments) echo '[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"In run o/r#92"}]' | jq -c "$filter" ;;
  repos/o/r/issues/30|repos/o/r/issues/31|repos/o/r/issues/32|repos/o/r/issues/33) issue "${path##*/}" $'## Done when\n- ok\n' open "" '["me"]' '[]' ;;
  repos/o/r/issues/*/events) echo '[]' | jq -c "$filter" ;;
  repos/o/r/issues/7/comments|repos/o/r/issues/8/comments|repos/o/r/issues/10/comments|repos/o/r/issues/11/comments) echo '[{"author_association":"OWNER","created_at":"2026-01-01T12:00:00Z","body":"Resume notes: x"},{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"Not refined: big, not split."},{"author_association":"NONE","created_at":"2026-01-04T00:00:00Z","body":"outside noise"}]' | jq -c "$filter" ;;
  repos/o/r/issues/9/comments) echo '[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"Not refined: x"},{"author_association":"OWNER","created_at":"2026-01-03T00:00:00Z","body":"Resume notes: y"}]' | jq -c "$filter" ;;
  graphql) if [ "$gn" = 8 ]; then echo '{"data":{"repository":{"issue":{"lastEditedAt":"2026-01-03T00:00:00Z"}}}}'; else echo '{"data":{"repository":{"issue":{"lastEditedAt":null}}}}'; fi | jq -r "$filter" ;;
  repos/o/r/issues/70|repos/o/r/issues/71) n="${path##*/}"; touch "$MEET/$n"; i=0
    until [ -f "$MEET/70" ] && [ -f "$MEET/71" ]; do i=$((i + 1)); [ "$i" -lt 600 ] || { echo "gh stub: the other ticket was never read at the same time" >&2; exit 1; }; sleep 0.1; done
    [ "$n" != 70 ] || sleep 1; issue "$n" x open "" '[]' '[]' ;;
  repos/o/r/issues/8[0-7]) n="${path##*/}"; touch "$MEET/$n"; ls "$MEET" | wc -l >> "$MEET.peak"; sleep 1; rm -f "$MEET/$n"; issue "$n" x open "" '[]' '[]' ;;
  repos/o/r/issues/4) issue 4 'closed one' closed "" '[]' '[]' ;;
  repos/o/r/issues/12) issue 12 $'## Why
Waits on the optivem-testing 1.1.10 release.

## Open questions
- [ ] How to exclude: a list or a key? — Recommended: a key
- [ ] `--workspace` with `--repo`: error? - Recommended: --repo wins
- [ ] Groups? — Recommended: not now
- [ ] Still open?

## Steps
- [ ] a step

## Decisions
- how to exclude: the workspace file (2026-12-08)
- `--workspace` with `--repo`: --repo wins
- (draft) Groups?: maybe
- Done when: it works (2026-12-09)
' open Feature '[]' '[]' ;;
  repos/o/r/issues/24) issue 24 $'## Why\nThe pre-work checks skip tickets that are blocked by an open issue, waiting on a `Not before` release, or whose clone another session is editing.\n\n## Done when\n- ok\n' open "" '[]' '[]' ;;
  repos/o/r/issues/60|repos/o/r/issues/61) issue "${path##*/}" $'## Why\nx\n\nTouches: scripts/dup.sh\n\n## Done when\n- the export retries three times\n' open "" '[]' '[]' ;;
  repos/o/r/issues/9[3-5]) n="${path##*/}"; p=https://api.github.com/repos/o/r/issues/900; [ "$n" != 95 ] || p=https://api.github.com/repos/o/r/issues/901
    issue "$n" $'## Why\nx\n\nTouches: scripts/port.sh\n\n## Done when\n- the script is ported to the new command\n' open "" '[]' '[]' | jq -c --arg p "$p" '. + {parent_issue_url: $p}' ;;
  repos/o/r/issues/62) issue 62 $'## Why\nx\n\nTouches: scripts/dup.sh\n\n## Done when\n- something else entirely different\n' open "" '[]' '[]' ;;
  repos/o/r/issues/63) issue 63 $'## Done when\n- ok\n\nNot before that release.\n' open "" '[]' '[]' ;;
  repos/o/r/issues/50) issue 50 $'## Why\nBlocks o/other#254, which waits on the 3.0 release.\n\n## Done when\n- ok\n' open "" '[]' '[]' ;;
  repos/o/r/issues/51) issue 51 $'## Why\no/other#254 waits until this ticket ships, and a release follows.\n\n## Done when\n- ok\n' open "" '[]' '[]' ;;
  repos/o/r/issues/52) issue 52 $'## Why\nEdit the READMEs in o/old#1 and o/live#2, and o/r#3.\n\nTouches: https://github.com/o/gone\n\n## Done when\n- ok\n' open "" '[]' '[]' ;;
  repos/o/old) echo '{"archived":true}' | jq -r "$filter" ;;
  repos/o/gone) echo '{"archived":true}' | jq -r "$filter" ;;
  repos/o/live) echo '{"archived":false}' | jq -r "$filter" ;;
  repos/o/r/issues/13) issue 13 $'## Done when
- ok

Blocked until 2.1.0 is released.

Not before: 2.1.0
' open "" '[]' '[]' ;;
  repos/o/r/issues/1/dependencies/blocked_by) echo '[{"state":"open","number":7,"repository_url":"https://api.github.com/repos/o/other"},{"state":"closed","number":8,"repository_url":"https://api.github.com/repos/o/r"}]' | jq -c "$filter" ;;
  repos/o/r/issues/18) issue 18 $'## Done when\n- ok\n\n## Decisions\n- No longer waits on #254 (the user, 2026-12-09)\n- Not blocked by `o/other#7`; still blocked by #300\n- See o/r#3010 for the history\n- (draft) no longer waits on #301\n' open "" '[]' '[]' ;;
  repos/o/r/issues/40) issue 40 $'## Done when\n- ok\n\n## Decisions\n- #14 blocks this (the user, 2026-12-09)\n- This waits on #15\n- Still blocked by #16\n- See #17 too\n' open "" '[]' '[]' ;;
  repos/o/r/issues/40/dependencies/blocked_by) echo '[14,15,16,17]' | jq -c '[.[] | {state:"open",number:.,repository_url:"https://api.github.com/repos/o/r"}]' | jq -c "$filter" ;;
  repos/o/r/issues/97) issue 97 $'## Done when\n- ok\n\n## Decisions\n- This ticket is blocked by #14 (the user, 2026-12-09)\n- Wait: park until the shared parser rewrite (#15) is picked up\n- Parked until #16 ships\n- It waits until #17 is done\n- See #20 for the history\n- No longer waits on #21\n- No longer blocked by #22\n- This ticket is not blocked by #23\n- It isn\'t blocked by #24\n- Is it blocked by #25? No\n- Not actually parked until #26\n- Blocked by #14; see #27\n' open "" '[]' '[]' ;;
  repos/o/r/issues/97/dependencies/blocked_by) echo '[14,15,16,17,20,21,22,23,24,25,26,27]' | jq -c '[.[] | {state:"open",number:.,repository_url:"https://api.github.com/repos/o/r"}]' | jq -c "$filter" ;;
  repos/o/r/issues/7[5-9]) n="${path##*/}"; l='[]'
    case "$n" in
      75|76) d='- which store?: file a spike first (2026-12-22)' ;;
      77) d='- spike first?: no, no spike needed' ;;
      78) d='- spike first?: yes (2026-12-22)' ;;
      79) d='- file a spike first'; l='["spike"]' ;;
    esac; issue "$n" $'## Done when\n- ok\n\n## Decisions\n'"$d" open "" '[]' "$l" ;;
  repos/o/r/issues/76/dependencies/blocked_by) echo '[{"state":"closed","number":9,"repository_url":"https://api.github.com/repos/o/r","labels":[{"name":"spike"}]}]' | jq -c "$filter" ;;
  repos/o/r/issues/41) issue 41 $'## Done when\n- ok\n' open "" '[]' '[]' ;;
  repos/o/r/issues/41/dependencies/blocked_by) echo '[{"state":"open","number":60,"repository_url":"https://api.github.com/repos/o/r","status":{"name":"Backlog"},"labels":[{"name":"human"},{"name":"live-check"}]}]' | jq -c "$filter" ;;
  repos/o/r/issues/43) issue 43 $'## Done when\n- ok\n' open "" '[]' '[]' ;;
  repos/o/r/issues/43/dependencies/blocked_by) echo "gh: Server Error (HTTP 502)" >&2; exit 1 ;;
  repos/o/r/issues/42) issue 42 $'## Done when\n- ok\n' open "" '[]' '[]' ;;
  repos/o/r/issues/42/dependencies/blocked_by) echo '[{"state":"open","number":60,"repository_url":"https://api.github.com/repos/o/r","status":{"name":"Backlog"},"labels":[{"name":"live-check"}]},{"state":"open","number":61,"repository_url":"https://api.github.com/repos/o/r","status":{"name":"Todo"},"labels":[]},{"state":"open","number":62,"repository_url":"https://api.github.com/repos/o/r","status":{"name":"Todo"},"labels":[{"name":"decision"}]}]' | jq -c "$filter" ;;
  repos/o/r/issues/18/dependencies/blocked_by) echo '[{"state":"open","number":254,"repository_url":"https://api.github.com/repos/o/r"},{"state":"open","number":7,"repository_url":"https://api.github.com/repos/o/other"},{"state":"open","number":300,"repository_url":"https://api.github.com/repos/o/r"},{"state":"open","number":301,"repository_url":"https://api.github.com/repos/o/r"}]' | jq -c "$filter" ;;
  repos/o/r/issues/22) issue 22 $'## Done when\n- ok\n' open "" '[]' '["enhancement"]' ;;
  repos/o/r/issues/23) issue 23 $'## Done when\n- ok\n' open "" '[]' '["Bug","P1"]' ;;
  repos/o/r/issues/20|repos/o/r/issues/21) issue "${path##*/}" $'## Done when\n- ok\n' open "" '[]' '["stuck"]' ;;
  repos/o/r/issues/19) issue 19 $'## Why\nx\n\n## Done when\n\n## Decisions\n- a\n' open "" '[]' '[]' ;;
  repos/o/r/issues/14) issue 14 $'## Done when\n- ok\n\nNot before: x/y 1.7.0\n' open "" '[]' '[]' ;;
  repos/o/r/issues/15) issue 15 $'## Done when\n- ok\n\n- **Not before:** `x/y 1.8.0`\n' open "" '[]' '[]' ;;
  repos/o/r/issues/16|repos/o/r/issues/17) n="${path##*/}"; jq -nc --argjson n "$n" '{number: $n, title: "Pipeline failed", created_at: "2026-01-01T00:00:00Z", comments: 0, state: "open",
    body: "**Run:** x\n\n**Failing jobs:**\n- build\n\n<!-- pipeline-bug state=red run=1 sha=abc -->\n", type: {name: "Bug"}, author_association: "NONE",
    user: {login: (if $n == 16 then "github-actions[bot]" else "someone" end), type: "Bot"}, assignees: [], labels: []}' ;;
  user) echo '{"login":"me"}' | jq -r "$filter" ;;
  repos/x/y/releases/latest) echo '{"tag_name":"v1.7.2"}' | jq -r "$filter" ;;
  repos/o/r/issues/*/dependencies/blocked_by) echo '[]' | jq -c "$filter" ;;
  repos/o/r/releases/latest) echo '{"tag_name":"v2.0.0"}' | jq -r "$filter" ;;
  repos/o/r/issues/*/comments|repos/o/r/issues/*/events) echo '[]' | jq -c "$filter" ;;
  *) echo "gh stub: not found: $path (HTTP 404)" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi; }
run() { out="$(bash "$scripts/prework.sh" -C "$tmp/clone" "$@" 2>"$tmp/err")"; rc=$?; }
field() { jq -r "$2" <<<"$(sed -n "$1p" <<<"$out")"; }

run o/r#1 '#2' 3 4
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$([ "$rc" -eq 0 ]; echo $?)"
ok "four lines" "$([ "$(wc -l <<<"$out")" -eq 4 ]; echo $?)"
ok "#1 state, assignees, labels, type" "$([ "$(field 1 '[.ref,.state,(.assignees|join(",")),(.labels|join(",")),.type]|join("|")')" = 'o/r#1|open|me|deferred|Bug' ]; echo $?)"
ok "#1 only the open blocker" "$([ "$(field 1 '.blockers|join(",")')" = 'o/other#7' ]; echo $?)"
ok "#1 a blocker with no status needs refining" "$([ "$(field 1 '[.blocked_kind, (.blocker_kinds|map("\(.ref)=\(.kind)")|join(","))]|join("|")')" = 'needs-refining|o/other#7=needs-refining' ]; echo $?)"
ok "#4 no blockers: blocked_kind none" "$([ "$(field 4 '.blocked_kind')" = 'none' ]; echo $?)"
ok "#1 refined, no marker" "$([ "$(field 1 '[.done_when,.refined,.not_before.verdict]|join("|")')" = 'true|true|none' ]; echo $?)"
ok "#2 not refined: no Done when, one unticked question, Decisions present" "$([ "$(field 2 '[.done_when,.open_questions,.decisions,.refined]|join("|")')" = 'false|1|true|false' ]; echo $?)"
ok "#2 waiting on 9.0.0" "$([ "$(field 2 '[.not_before.version,.not_before.verdict]|join("|")')" = '9.0.0|waiting' ]; echo $?)"
ok "#3 CRLF body: refined, released marker, no type issue" "$([ "$(field 3 '[.refined,.not_before.verdict,.type]|join("|")')" = 'true|released|Task' ]; echo $?)"
ok "#1 touches: the Touches: line, trimmed" "$([ "$(field 1 .touches)" = 'scripts/a.sh, skills/b/SKILL.md' ]; echo $?)"
ok "#2 a parent: two open sub-issues (#708)" "$([ "$(field 2 '[.parent,.open_sub_issues]|join("|")')" = 'true|2' ]; echo $?)"
ok "#1 not a parent: no sub-issues" "$([ "$(field 1 '[.parent,.open_sub_issues]|join("|")')" = 'false|0' ]; echo $?)"
ok "#2 no Touches: line: null" "$([ "$(field 2 '.touches == null')" = true ]; echo $?)"
ok "#4 closed" "$([ "$(field 4 .state)" = closed ]; echo $?)"
ok "#4 no blockers, outside false" "$([ "$(field 4 '[(.blockers|length),.outside]|join("|")')" = '0|false' ]; echo $?)"

run 5 6
ok "bold headings: #5 done_when, 1 open question, decisions" "$([ "$(field 1 '[.done_when,.open_questions,.decisions,.refined]|join("|")')" = 'true|1|true|false' ]; echo $?)"
ok "bold headings: #6 **Touches**: line" "$([ "$(field 2 .touches)" = 'lib/ (one Go package)' ]; echo $?)"
ok "bold headings: #6 refined, Steps checkbox not counted" "$([ "$(field 2 '[.done_when,.open_questions,.refined]|join("|")')" = 'true|0|true' ]; echo $?)"

# bare (optivem/claude-skills#891): empty or only images; text beside an image is not bare.
run 250 251 252 3
ok "bare: images only and empty are bare, text beside an image is not (got $(jq -r .bare <<<"$out" | tr '\n' ' '))" "$([ "$(jq -r .bare <<<"$out" | tr -d '\r' | paste -sd, -)" = true,true,false,false ]; echo $?)"

run 7 8 9 1
ok "restuck: #7 stuck comment, never edited" "$([ "$(field 1 .restuck)" = true ]; echo $?)"
ok "not restuck: #8 body edited after the stuck comment" "$([ "$(field 2 .restuck)" = false ]; echo $?)"
ok "not restuck: #9 latest comment is not a stuck one; #1 has no comments" "$([ "$(field 3 .restuck)|$(field 4 .restuck)" = 'false|false' ]; echo $?)"
ok "no deferred fields: the run never calls its own stuck tickets deferred (optivem/claude-skills#624)" "$([ "$(field 1 '[has("redeferred"), has("undeferred")]|join("|")')" = 'false|false' ]; echo $?)"

run 10 11
ok "unstuck, not restuck: #10 stuck label removed after the stuck comment (got $out)" "$([ "$(field 1 '[.unstuck,.restuck]|join("|")')" = 'true|false' ]; echo $?)"
ok "restuck: #11 an older run's deferred label removed before the comment" "$([ "$(field 2 '[.unstuck,.restuck]|join("|")')" = 'false|true' ]; echo $?)"
ok "removed_labels: #11 decision and deferred removed, P1 re-added" "$([ "$(field 2 '.removed_labels|join(",")')" = 'decision,deferred' ]; echo $?)"
ok "removed_labels: #1 none" "$(run 1; [ "$(field 1 '.removed_labels|length')" = 0 ]; echo $?)"

run 12 13 2
ok "title (got $(field 1 .title))" "$([ "$(field 1 .title)" = T12 ]; echo $?)"
ok "#12 questions answered under Decisions (also in other case and backticks) not counted; draft and unanswered counted; Steps not counted" "$([ "$(field 1 .open_questions)" = 2 ]; echo $?)"
ok "#12 a Done when: line only under Decisions: done_when false, done_when_in_decisions true (#633)" "$([ "$(field 1 '[.done_when,.done_when_in_decisions,.type]|join("|")')" = 'false|true|Feature' ]; echo $?)"
ok "#2 no Done when anywhere: both false" "$([ "$(field 3 '[.done_when,.done_when_in_decisions]|join("|")')" = 'false|false' ]; echo $?)"
ok "#12 prose release wait flagged" "$([ "$(field 1 .prose_wait)" = 'Waits on the optivem-testing 1.1.10 release.' ]; echo $?)"
run 24
ok "#24 a body that only mentions the Not before mechanism (#601's wording): no prose_wait (#609)" "$([ "$(field 1 '.prose_wait == null')" = true ]; echo $?)"
run 12 13 2
ok "#13 a Not before: line: no prose_wait" "$([ "$(field 2 '.prose_wait == null')" = true ]; echo $?)"
ok "#2 no release wait in prose: null" "$([ "$(field 3 '.prose_wait == null')" = true ]; echo $?)"

# optivem/claude-skills#853: a `Blocks <ref>` line, or a line whose subject is another ticket, is not this ticket waiting.
run 50 51
ok "#50 a Blocks <ref> line and a line about another ticket's wait: no prose_wait (#853) (got $(field 1 .prose_wait))" "$([ "$(field 1 '.prose_wait == null')" = true ]; echo $?)"
ok "#51 another ticket waits until this one ships: no prose_wait (#853)" "$([ "$(field 2 '.prose_wait == null')" = true ]; echo $?)"

# optivem/claude-skills#855: other_repos and archived_repos.
run 52 1
ok "#52 other_repos: the repos named outside o/r, own repo left out (got $(field 1 '.other_repos|join(",")'))" "$([ "$(field 1 '.other_repos|sort|join(",")')" = 'o/gone,o/live,o/old' ]; echo $?)"
ok "#52 archived_repos: only the archived ones (got $(field 1 '.archived_repos|join(",")'))" "$([ "$(field 1 '.archived_repos|sort|join(",")')" = 'o/gone,o/old' ]; echo $?)"
ok "#1 names no other repo: both empty" "$([ "$(field 2 '[.other_repos,.archived_repos]|tojson')" = '[[],[]]' ]; echo $?)"

# Another repo's version (optivem/claude-skills#595): compared with that repo's release, not o/r's v2.0.0.
run 14 15 2
ok "#14 Not before: x/y 1.7.0: released by x/y (got $(field 1 .not_before))" "$([ "$(field 1 '[.not_before.version,.not_before.repo,.not_before.verdict]|join("|")')" = '1.7.0|x/y|released' ]; echo $?)"
ok "#15 bold repo form 1.8.0: waiting on x/y" "$([ "$(field 2 '[.not_before.version,.not_before.repo,.not_before.verdict]|join("|")')" = '1.8.0|x/y|waiting' ]; echo $?)"
ok "#2 own repo's version: repo null" "$([ "$(field 3 '.not_before.repo == null')" = true ]; echo $?)"

# A pipeline Bug (optivem/claude-skills#596): github-actions[bot] and the pipeline-bug marker: trusted and refined.
run 16 17
ok "#16 pipeline Bug: outside false, refined true (got $(field 1 '[.outside,.refined]|join("|")'))" "$([ "$(field 1 '[.outside,.refined]|join("|")')" = 'false|true' ]; echo $?)"
ok "#17 the marker from another account: outside, not refined" "$([ "$(field 2 '[.outside,.refined]|join("|")')" = 'true|false' ]; echo $?)"

# Stale blockers (optivem/claude-skills#613): a Decisions line that says the ticket no longer waits on an open blocker.
run 18 1
ok "#18 stale_blockers: #254 (own repo, #M) and o/other#7 (full ref, backticks), clause after ; not counted (got $(field 1 -c .stale_blockers))" "$([ "$(field 1 '[.stale_blockers[].blocker]|join(",")')" = 'o/r#254,o/other#7' ] && [ "$(field 1 '.stale_blockers[0].line')" = 'No longer waits on #254 (the user, 2026-12-09)' ]; echo $?)"
ok "#18 unclear_blockers: #300 named without saying so; #301 only in a draft line and not #3010: nothing (got $(field 1 -c .unclear_blockers))" "$([ "$(field 1 '[.unclear_blockers[].blocker]|join(",")')" = 'o/r#300' ]; echo $?)"
ok "#1 no Decisions: both empty" "$([ "$(field 2 '[(.stale_blockers|length),(.unclear_blockers|length)]|join("|")')" = '0|0' ]; echo $?)"
run 40
ok "#40 a 'blocks this' / 'waits on' / 'still blocked by' line confirms the wait: only #17 is unclear (got $(field 1 -c .unclear_blockers))" "$([ "$(field 1 '[.unclear_blockers[].blocker]|join(",")')" = 'o/r#17' ]; echo $?)"
# A line that says the ticket is blocked by, waits on or is parked until the blocker confirms the wait (optivem/claude-skills#952).
run 97
ok "#97 'no longer waits on / blocked by' and 'not blocked by' stay stale (got $(field 1 -c .stale_blockers))" "$([ "$(field 1 '[.stale_blockers[].blocker]|join(",")')" = 'o/r#21,o/r#22,o/r#23' ]; echo $?)"
ok "#97 confirmed waits are not unclear; a bare mention, a negation or a question still is (got $(field 1 -c '[.unclear_blockers[].blocker]'))" "$([ "$(field 1 '[.unclear_blockers[].blocker]|join(",")')" = 'o/r#20,o/r#24,o/r#25,o/r#26,o/r#27' ]; echo $?)"
# A spike a decision names but nothing links (optivem/claude-skills#919).
run 75 76 77 78 79
ok "#75 'file a spike first' with no link is flagged (got $(field 1 .unlinked_spike))" "$([ "$(field 1 '.unlinked_spike')" = 'which store?: file a spike first (2026-12-22)' ]; echo $?)"
ok "#76 a closed linked spike: not flagged, no open blocker" "$([ "$(field 2 '[.unlinked_spike, (.blockers|length)]|tojson')" = '[null,0]' ]; echo $?)"
ok "#77 a 'no spike' answer: not flagged" "$([ "$(field 3 '.unlinked_spike')" = null ]; echo $?)"
ok "#78 a 'yes' to 'spike first?' is flagged" "$([ "$(field 4 '.unlinked_spike != null')" = true ]; echo $?)"
ok "#79 a spike ticket itself: not flagged" "$([ "$(field 5 '.unlinked_spike')" = null ]; echo $?)"

# Blocker kinds (optivem/claude-skills#812, the shared blocker-kind rule): #41's only open blocker is a live check, so it is
# workable (blocked_kind live-check, which never blocks); #42 waits on a live check, a Ready ticket and a decision: needs you.
run 41 42
ok "#41 only a live-check blocker: workable (got $(field 1 -c '[.blocked_kind, .blocker_kinds]'))" "$([ "$(field 1 '[.blocked_kind, (.blocker_kinds|map("\(.ref)=\(.kind)")|join(","))]|join("|")')" = 'live-check|o/r#60=live-check' ]; echo $?)"
# A blocker read that fails is an error line and exit 1, never "no blockers" (optivem/claude-skills#812).
run 43
ok "#43 failed blocker read: exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "#43 failed blocker read: an error line, no blockers field (got $out)" "$([ "$(jq -r '[.ref, (.error | startswith("could not read its blockers: ") and contains("HTTP 502")), (has("blockers"))] | map(tostring) | join("|")' <<<"$out")" = 'o/r#43|true|false' ]; echo $?)"
run 41 42
ok "#42 a decision blocker needs you, next to a queue wait and a live check (got $(field 2 -c '[.blocked_kind, .blocker_kinds]'))" "$([ "$(field 2 '[.blocked_kind, (.blocker_kinds|map(.kind)|join(","))]|join("|")')" = 'needs-you|live-check,queue-wait,needs-you' ]; echo $?)"

# An empty Done when section (optivem/claude-skills#633): the heading alone is no Done when.
run 19 6
ok "#19 an empty ## Done when section: done_when false (got $(field 1 -c '[.done_when,.done_when_in_decisions]'))" "$([ "$(field 1 '[.done_when,.done_when_in_decisions,.refined]|join("|")')" = 'false|false|false' ]; echo $?)"
ok "#6 text on the bold Done when line itself: done_when true" "$([ "$(field 2 .done_when)" = true ]; echo $?)"

# The deferred-to-stuck migration (optivem/claude-skills#634): its `deferred` removal is not the user's.
run 20 21
ok "#20 deferred removed by the migration (Relabelled comment, same account, seconds apart): not in removed_labels (got $(field 1 -c .removed_labels))" "$([ "$(field 1 '.removed_labels|length')" = 0 ]; echo $?)"
ok "#21 deferred removed with no migration comment: the user's, in removed_labels (got $(field 2 -c .removed_labels))" "$([ "$(field 2 '.removed_labels|join(",")')" = deferred ]; echo $?)"

# Stale claims (optivem/claude-skills#703): an assigned ticket whose newest `In run <ref>` comment names a closed or dead run.
printf '#!/usr/bin/env bash\n[ "$3" = alive ] || exit 1\ncase "$4" in o/r#90) echo "dead $4 2020-01-01T00:00:00Z" ;; o/r#91) echo "live $4 2026-01-01T00:00:00Z" ;; o/r#92) echo "closed $4" ;; *) exit 1 ;; esac\n' > "$tmp/bin/stub-run-ticket.sh"
export OPTIVEM_RUN_TICKET_SH="$tmp/bin/stub-run-ticket.sh"
run 30 31 32 33 1
ok "#30 newest claim names a dead run: stale_claim o/r#90 (got $(field 1 .stale_claim))" "$([ "$(field 1 .stale_claim)" = 'o/r#90' ]; echo $?)"
ok "#31 claim names a live run: null" "$([ "$(field 2 '.stale_claim == null')" = true ]; echo $?)"
ok "#32 assigned, no run claim (the user's): null, still a skip" "$([ "$(field 3 '.stale_claim == null')" = true ]; echo $?)"
ok "#33 claim names a closed run: stale_claim o/r#92" "$([ "$(field 4 .stale_claim)" = 'o/r#92' ]; echo $?)"
ok "#1 assigned, no comments: null" "$([ "$(field 5 '.stale_claim == null')" = true ]; echo $?)"
run 2
ok "#2 unassigned: stale_claim null" "$([ "$(field 1 '.stale_claim == null')" = true ]; echo $?)"

# Kind (optivem/claude-skills#635): the native type, else the enhancement / bug label.
run 1 22 23 2
ok "#1 native type Bug: kind Bug from type" "$([ "$(field 1 '[.kind,.kind_from]|join("|")')" = 'Bug|type' ]; echo $?)"
ok "#22 no type, enhancement label: Feature from label" "$([ "$(field 2 '[.kind,.kind_from]|join("|")')" = 'Feature|label' ]; echo $?)"
ok "#23 no type, bug label: Bug from label" "$([ "$(field 3 '[.kind,.kind_from]|join("|")')" = 'Bug|label' ]; echo $?)"
ok "#2 no type, no label: none" "$([ "$(field 4 '[.kind,.kind_from]|join("|")')" = '|none' ]; echo $?)"

# Shipped (optivem/claude-skills#637): commits on the upstream default branch naming the ref.
for m in "Add export (o/r#3)" "More export (#3)" "Plan REL #3 done" "Other repo (x/other#3)" "Prefixed (xo/r#3)" "WIP: import (o/r#2)" "Part one (partial, o/r#5)" "Fix #30 only"; do
  git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$m"
done
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "Local only (o/r#5)"
s3="$(git -C "$tmp/clone" log --format=%h --grep='Add export' | tr -d '\r' | jq -R -s -c 'split("\n") | map(select(length > 0))')"
run 3 2 5 14
ok "#3 only the commit naming o/r#3 counts; a bare #3, REL #3, x/other#3 and xo/r#3 don't (optivem/claude-skills#756) (got $(field 1 '.shipped|tojson'))" "$([ "$(field 1 '.shipped|tojson')" = "$s3" ] && [ "$(field 1 '.shipped|length')" = 1 ]; echo $?)"
ok "#2 only a WIP commit: none" "$([ "$(field 2 '.shipped|tojson')" = '[]' ]; echo $?)"
ok "#5 a partial commit and an unpushed one: none (#30 is not #3 or #5)" "$([ "$(field 3 '.shipped|tojson')" = '[]' ]; echo $?)"

# optivem/claude-skills#854: a commit that names the ticket but only parks it is shipped_uncertain.
for m in "Park the jobs until the fix lands (o/r#14)" "Restore the jobs (o/r#14)"; do
  git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "$m"
done
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
sp="$(git -C "$tmp/clone" log --format=%h --grep='Park the jobs' | tr -d '\r')"
run 14 3
ok "#14 a parking commit and a fix commit: both in shipped, only the parking one in shipped_uncertain (got $(field 1 '.shipped_uncertain|tojson'))" "$([ "$(field 1 '.shipped|length')" = 2 ] && [ "$(field 1 '.shipped_uncertain|tojson')" = "[\"$sp\"]" ]; echo $?)"
ok "#3 a plain fix commit: shipped_uncertain empty" "$([ "$(field 2 '.shipped_uncertain|tojson')" = '[]' ]; echo $?)"

run o/r#99
ok "unreadable ticket: error line, exit 1 (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$(field 1 '.error|startswith("could not read")')" = true ]; echo $?)"
run
ok "no refs: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
run nonsense
ok "bad ref: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

run 1 2 3 4 5 6 7 8
ok "parallel read keeps the argument order though #1 is slowest (got $(jq -r .ref <<<"$out" | tr -d '\r' | tr '\n' ' '))" "$([ "$(jq -r .ref <<<"$out" | tr -d '\r' | tr '\n' ' ')" = 'o/r#1 o/r#2 o/r#3 o/r#4 o/r#5 o/r#6 o/r#7 o/r#8 ' ]; echo $?)"
PREWORK_JOBS=2 run 1 2 3 4 5
ok "bounded to 2 jobs: five lines in order (got $rc)" "$([ "$rc" -eq 0 ] && [ "$(jq -r .ref <<<"$out" | tr -d '\r' | tr '\n' ' ')" = 'o/r#1 o/r#2 o/r#3 o/r#4 o/r#5 ' ]; echo $?)"
run 2 o/r#99 3
ok "an unreadable ticket in the middle keeps its place, exit 1 (got $rc)" "$([ "$rc" -eq 1 ] && [ "$(field 2 .ref)" = 'o/r#99' ] && [ "$(field 3 .ref)" = 'o/r#3' ]; echo $?)"

# --start / --wait (optivem/claude-skills#581): syncs and lists of every clone in parallel, one result file; a clone's
# lane can start once its own steps are in, while a slower clone still syncs.
export HOME="$tmp/home"; mkdir -p "$HOME"  # no syncCommand from the real settings
for d in fast slow bad; do mkdir -p "$tmp/st/$d" && git -C "$tmp/st/$d" init -q; done
cat > "$tmp/bin/stub-sync.sh" <<'SH'
#!/usr/bin/env bash
case "$1" in *slow) sleep 3; echo "slow: up to date" ;; *bad) echo "bad: rebase conflict, aborted" >&2; exit 1 ;; *) echo "${1##*/}: up to date" ;; esac
SH
printf '#!/usr/bin/env bash\necho "o/r#7 Pipeline red: ci"\necho "args: $*"\n' > "$tmp/bin/stub-pbugs.sh"
printf '#!/usr/bin/env bash\necho "{\\"number\\":1,\\"workable\\":true}"\n' > "$tmp/bin/stub-gho.sh"
printf '#!/usr/bin/env bash\n[ "${1:-}" = --check ] || exit 1\nif [ -f "%s/stale" ]; then echo "optivem plugin 1.0.0 is loaded (2.0.0 installed): a newer version is out"; exit 3; fi\n' "$tmp/st" > "$tmp/bin/stub-version.sh"
export OPTIVEM_VERSION_SH="$tmp/bin/stub-version.sh"
export OPTIVEM_SYNC_SH="$tmp/bin/stub-sync.sh" OPTIVEM_PIPELINE_BUGS_SH="$tmp/bin/stub-pbugs.sh" OPTIVEM_GHO_SH="$tmp/bin/stub-gho.sh"
res="$tmp/st/start.jsonl"
bash "$scripts/prework.sh" --start "$res" "$tmp/st/fast" "$tmp/st/slow" "$tmp/st/bad" >/dev/null 2>&1 & spid=$!
w="$(bash "$scripts/prework.sh" --wait "$res" "$tmp/st/fast")"; rc=$?
ok "--wait: the fast clone is ready (exit $rc) before the slow one has synced" "$([ "$rc" -eq 0 ] && [ "$(grep -c . <<<"$w")" -eq 3 ] \
  && ! jq -e --arg c "$tmp/st/slow" 'select(.clone == $c and .step == "sync")' "$res" >/dev/null; echo $?)"
wait "$spid"; rc=$?
ok "--start: exit 1 when one sync failed" "$([ "$rc" -eq 1 ]; echo $?)"
ok "--start: sync and board per clone, one pipelines line, a start and an end line" "$([ "$(grep -c . "$res")" -eq 9 ] && head -1 "$res" | grep -q '"lists":true' && tail -1 "$res" | grep -q '"end"'; echo $?)"
ok "--start: the lists are recorded, one pipelines list for every clone and scope.json (#826)" "$(jq -e --arg c "$tmp/st/slow" 'select(.clone == "*" and .step == "pipelines") | .out | (test("Pipeline red") and test("args: --scope-default --red -C .*fast -C .*slow -C .*bad"))' "$res" >/dev/null \
  && jq -e --arg c "$tmp/st/slow" 'select(.clone == $c and .step == "board") | .rc == 0' "$res" >/dev/null; echo $?)"
w="$(bash "$scripts/prework.sh" --wait "$res" "$tmp/st/bad")"; rc=$?
ok "--wait: a failed sync is exit 1 with its line" "$([ "$rc" -eq 1 ] && grep -q 'rebase conflict' <<<"$w"; echo $?)"
bash "$scripts/prework.sh" --start "$res" --no-lists "$tmp/st/fast" >/dev/null 2>&1; rc=$?
ok "--start --no-lists: only the sync" "$([ "$rc" -eq 0 ] && [ "$(jq -s 'map(select(.clone)) | map(.step)' -c "$res")" = '["sync"]' ]; echo $?)"
# No clone dirs (optivem/claude-skills#862): the current directory's scope (scope.sh: its scope.json's repos), one call.
printf '#!/usr/bin/env bash\nprintf "scope scope.json 3 /x/repos.json\\no/fast %%s\\no/slow %%s\\no/gone %%s\\n" "%s" "%s" "%s"\n' "$tmp/st/fast" "$tmp/st/slow" "$tmp/st/gone" > "$tmp/bin/stub-scope.sh"
OPTIVEM_SCOPE_SH="$tmp/bin/stub-scope.sh" bash "$scripts/prework.sh" --start "$res" --no-lists >/dev/null 2>&1; rc=$?
ok "--start, no clone dirs: the scope.json repos with a clone are synced (got $rc: $(jq -sc 'map(select(.clone)) | map(.clone)' "$res"))" "$([ "$rc" -eq 0 ] && jq -se --arg f "$tmp/st/fast" --arg s "$tmp/st/slow" 'map(select(.step == "sync") | .clone) | sort == ([$f, $s] | sort)' "$res" >/dev/null; echo $?)"
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/bin/stub-scope-bad.sh"
OPTIVEM_SCOPE_SH="$tmp/bin/stub-scope-bad.sh" bash "$scripts/prework.sh" --start "$res" --no-lists >/dev/null 2>"$tmp/err"; rc=$?
ok "--start, no clone dirs, scope unresolved: exit 1 with why" "$([ "$rc" -eq 1 ] && grep -q 'scope.sh failed' "$tmp/err"; echo $?)"
PREWORK_WAIT_TRIES=2 bash "$scripts/prework.sh" --wait "$tmp/st/none.jsonl" "$tmp/st/fast" >/dev/null 2>&1; rc=$?
ok "--wait: a result file that never comes times out, exit 1" "$([ "$rc" -eq 1 ]; echo $?)"

# --run-log (optivem/claude-skills#883): the parallel jobs write their own rows with real start and end times.
rl="$tmp/st/run-log.tsv"
bash "$scripts/prework.sh" --start "$res" --run-log "$rl" "$tmp/st/fast" "$tmp/st/slow" "$tmp/st/bad" >/dev/null 2>&1
ok "--run-log: a start and an end row for each of 3 pulls, 3 boards and the one pipelines list, none lost or mixed" "$([ "$(awk -F'\t' 'NF == 6 && $2 == "start"' "$rl" | wc -l)" -eq 7 ] && [ "$(awk -F'\t' 'NF == 6 && $2 == "end"' "$rl" | wc -l)" -eq 7 ] && [ "$(grep -c . "$rl")" -eq 14 ]; echo $?)"
took="$(awk -F'\t' '$4 == "pull (slow)" { if ($2 == "start") s = $1; else print $1 - s }' "$rl")"
ok "--run-log: the slow sync's row has its real duration (got ${took:-none}s)" "$([ "${took:-0}" -ge 2 ]; echo $?)"
ok "--run-log: a failed sync says so" "$(awk -F'\t' '$2 == "end" && $4 == "pull (bad)" && $5 == "failed, exit 1" { f = 1 } END { exit !f }' "$rl"; echo $?)"
sum="$(bash "$scripts/run-log.sh" --file "$rl" summary --top 7)"
ok "--run-log: the timing line shows pull, pipelines and board (got $sum)" "$(grep -q 'pull (slow) [0-9]' <<<"$sum" && grep -q 'pipelines [0-9]' <<<"$sum" && grep -q 'board (fast) [0-9]' <<<"$sum"; echo $?)"
rm -f "$rl"; bash "$scripts/prework.sh" --start "$res" --run-log "$rl" "$tmp/st/fast" >/dev/null 2>&1
ok "--run-log, one clone: plain pull, board and pipelines rows" "$([ "$(awk -F'\t' '$2 == "end" { print $4 }' "$rl" | sort | paste -sd, -)" = 'board,pipelines,pull' ]; echo $?)"
# An earlier run's log in the same session does not count for the next run's token budget (optivem/claude-skills#1101).
printf '1\tend\to/r#1\tworker\tdone\t5\tagent-old\n' > "$rl"; rm -f "$rl".*
bash "$scripts/prework.sh" --start "$res" --run-log "$rl" "$tmp/st/fast" >/dev/null 2>&1
ok "--run-log: an earlier run's log is moved aside, kept, and not in the new one" "$(! grep -q agent-old "$rl" && [ -s "$rl" ] && [ "$(cat "$rl".[0-9]* | grep -c agent-old)" -eq 1 ]; echo $?)"

# A clone whose scope.json lists repos that were not passed (optivem/claude-skills#883): one warn line, nothing widened.
echo '{}' > "$tmp/st/fast/scope.json"
out="$(OPTIVEM_SCOPE_SH="$tmp/bin/stub-scope.sh" bash "$scripts/prework.sh" --start "$res" --no-lists "$tmp/st/fast" 2>/dev/null)"
ok "--start: a partial scope warns once (got $out)" "$([ "$out" = "warn scope: $tmp/st/fast's scope.json lists 3 repos, 1 given" ]; echo $?)"
ok "--start: the warn is in the clone's --wait lines, and only the given clone is synced" "$(bash "$scripts/prework.sh" --wait "$res" "$tmp/st/fast" | grep -q 'warn scope' && [ "$(jq -sc 'map(select(.step == "sync")) | length' "$res")" = 1 ]; echo $?)"
printf '#!/usr/bin/env bash\nprintf "scope scope.json 2 /x/repos.json\\no/fast %%s\\no/slow %%s\\n" "%s" "%s"\n' "$tmp/st/fast" "$tmp/st/slow" > "$tmp/bin/stub-scope-two.sh"
out="$(OPTIVEM_SCOPE_SH="$tmp/bin/stub-scope-two.sh" bash "$scripts/prework.sh" --start "$res" --no-lists "$tmp/st/fast" "$tmp/st/slow" 2>/dev/null)"
ok "--start: every listed repo passed: no warn (got $out)" "$([ -z "$out" ]; echo $?)"
rm -f "$tmp/st/fast/scope.json"

# A stale plugin copy (optivem/claude-skills#707): version.sh --check exits 3 (a script-started run): its line, exit 3, nothing synced.
touch "$tmp/st/stale"; rm -f "$tmp/st/synced"
printf '#!/usr/bin/env bash\ntouch "%s/st/synced"\n' "$tmp" > "$tmp/bin/stub-sync2.sh"
res2="$tmp/st/stale.jsonl"
out="$(OPTIVEM_SYNC_SH="$tmp/bin/stub-sync2.sh" bash "$scripts/prework.sh" --start "$res2" "$tmp/st/fast" 2>&1)"; rc=$?
ok "--start on a stale copy: exit 3 with the version line (got $rc: $out)" "$([ "$rc" -eq 3 ] && grep -q 'is loaded' <<<"$out"; echo $?)"
ok "--start on a stale copy: nothing synced, only the stale and end lines recorded" "$([ ! -f "$tmp/st/synced" ] && [ "$(jq -sc 'map(.step)' "$res2")" = '["stale","end"]' ]; echo $?)"
bash "$scripts/prework.sh" --wait "$res2" "$tmp/st/fast" >/dev/null 2>&1; rc=$?
ok "--wait on a stale start: exit 1 at once" "$([ "$rc" -eq 1 ]; echo $?)"
rm -f "$tmp/st/stale"
# Interactive (optivem/claude-skills#916): version.sh --check warns with exit 0; the line is printed and the start-up goes on.
printf '#!/usr/bin/env bash\necho "⚠ Warning: optivem plugin 1.0.0 is loaded"\n' > "$tmp/bin/stub-version-warn.sh"
out="$(OPTIVEM_RUN="" OPTIVEM_VERSION_SH="$tmp/bin/stub-version-warn.sh" OPTIVEM_SYNC_SH="$tmp/bin/stub-sync2.sh" bash "$scripts/prework.sh" --start "$res2" --no-lists "$tmp/st/fast" 2>&1)"; rc=$?
ok "--start with a stale warning: printed once, synced, exit 0 (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$(grep -c 'Warning: optivem plugin' <<<"$out")" = 1 ] && [ -f "$tmp/st/synced" ]; echo $?)"
rm -f "$tmp/st/synced"
# The check itself failing is said, never read as current; the start-up goes on.
printf '#!/usr/bin/env bash\necho "optivem: no version in plugin.json" >&2; exit 1\n' > "$tmp/bin/stub-version-fail.sh"
out="$(OPTIVEM_VERSION_SH="$tmp/bin/stub-version-fail.sh" OPTIVEM_SYNC_SH="$tmp/bin/stub-sync2.sh" bash "$scripts/prework.sh" --start "$res2" --no-lists "$tmp/st/fast" 2>&1)"; rc=$?
ok "--start when the version check fails: a warn line with its error, synced, exit 0 (got $rc: $out)" "$([ "$rc" -eq 0 ] && grep -q 'warn plugin: the version check failed.*exit 1.*no version in plugin.json' <<<"$out" && [ -f "$tmp/st/synced" ]; echo $?)"
rm -f "$tmp/st/synced"

# With no stub the sync is gh-optivem.sh's: the syncCommand setting here (its hold and version rules: gh-optivem.test.sh).
mkdir -p "$tmp/st/custom/.claude"; git -C "$tmp/st/custom" init -q; printf '{"syncCommand": "touch %s/st/custom-ran; exit 6"}\n' "$tmp" > "$tmp/st/custom/.claude/optivem.json"
OPTIVEM_SYNC_SH="" bash "$scripts/prework.sh" --start "$tmp/st/custom.jsonl" --no-lists "$tmp/st/custom" >/dev/null 2>&1; rc=$?
ok "--start: the custom syncCommand runs, its exit code is the sync line's rc" "$([ "$rc" -eq 1 ] && [ -f "$tmp/st/custom-ran" ] && [ "$(jq -r 'select(.step == "sync") | .rc' "$tmp/st/custom.jsonl" | tr -d '\r')" = 6 ]; echo $?)"

# autonomous (optivem/claude-skills#839): an `atdd: true` repo hands its Feature and Bug tickets to `gh optivem orchestrate`.
run o/r#22 o/r#23 o/r#3
ok "non-ATDD repo: autonomous null for a Feature, a Bug and a Task" "$([ "$(jq -sr 'map(.autonomous) | map(. == null) | all' <<<"$out")" = true ]; echo $?)"
mkdir -p "$tmp/clone/.claude"; echo '{"atdd": true}' > "$tmp/clone/.claude/optivem.json"
run o/r#22 o/r#23 o/r#3 o/r#7
reason='handled by gh optivem orchestrate (ATDD repo): a story/bug'
ok "ATDD repo: a Feature (label) is skipped with the reason" "$([ "$(field 1 '.autonomous')" = "$reason" ]; echo $?)"
ok "ATDD repo: a Bug (label) is skipped with the reason" "$([ "$(field 2 '.autonomous')" = "$reason" ]; echo $?)"
ok "ATDD repo: a Task is taken" "$([ "$(field 3 '.autonomous')" = null ]; echo $?)"
ok "ATDD repo: an untyped ticket is taken" "$([ "$(field 4 '.autonomous')" = null ]; echo $?)"
run o/r#1
ok "ATDD repo: a Bug by native type is skipped" "$([ "$(field 1 '.autonomous')" = "$reason" ]; echo $?)"
rm -rf "$tmp/clone/.claude"

# duplicate_of (optivem/claude-skills#877): same Touches and a shared Done-when line, within one call.
run o/r#60 o/r#61 o/r#62
ok "#60 names its twin #61 as duplicate_of" "$([ "$(field 1 '.duplicate_of')" = o/r#61 ]; echo $?)"
ok "#61 names #60" "$([ "$(field 2 '.duplicate_of')" = o/r#60 ]; echo $?)"
ok "#62 same Touches but another Done when: not a duplicate" "$([ "$(field 3 '.duplicate_of')" = null ]; echo $?)"
# Sub-issues of one epic share their template: never duplicates of each other (optivem/claude-skills#921).
run o/r#93 o/r#94
ok "siblings of one parent: duplicate_of null" "$([ "$(field 1 '.duplicate_of')|$(field 2 '.duplicate_of')" = 'null|null' ]; echo $?)"
ok "internal par field not printed" "$([ "$(field 1 'has("par")')" = false ]; echo $?)"
run o/r#93 o/r#95
ok "the same body under different parents is still a duplicate" "$([ "$(field 1 '.duplicate_of')" = o/r#95 ]; echo $?)"
ok "internal dwt field not printed" "$([ "$(field 1 'has("dwt")')" = false ]; echo $?)"
run o/r#60
ok "a lone ticket: duplicate_of null" "$([ "$(field 1 '.duplicate_of')" = null ]; echo $?)"

# design (optivem/claude-skills#909): only the exact approved line counts, and a draft is not refined.
run 260 261 262 263 264 265 266 267 268
want=approved,draft,draft,unmarked,cleared,null,null,draft,unmarked
got="$(jq -sr 'map(.design // "null") | join(",")' <<<"$out")"
ok "design: the status of the ## Design section (got: $got)" "$([ "$got" = "$want" ]; echo $?)"
got="$(jq -sr 'map(select(.refined | not) | .ref) | join(",")' <<<"$out")"
ok "a draft design is not refined, every other one is (not refined: $got)" "$([ "$got" = o/r#261,o/r#262,o/r#267 ]; echo $?)"

# mockup (optivem/claude-skills#1009): the same rule on the ## Mockup section; only approved or cleared lets it be refined.
run 269 270 271 272 260
got="$(jq -sr 'map(.mockup // "null") | join(",")' <<<"$out")"
ok "mockup: the status of the ## Mockup section (got: $got)" "$([ "$got" = draft,approved,cleared,draft,null ]; echo $?)"
got="$(jq -sr 'map(select(.refined | not) | .ref) | join(",")' <<<"$out")"
ok "a ticket without its accepted mockup is not refined (not refined: $got)" "$([ "$got" = o/r#269,o/r#272 ]; echo $?)"

# A prose 'Not before' line with no version: verdict unknown, never none (optivem/claude-skills#878).
run o/r#63 o/r#24
ok "#63 'Not before that release.' gives verdict unknown" "$([ "$(field 1 '.not_before.verdict')" = unknown ]; echo $?)"
ok "#24 a backticked mention of the mechanism stays none" "$([ "$(field 2 '.not_before.verdict')" = none ]; echo $?)"

# A ref ending in CR (jq -r on Windows) is accepted (optivem/claude-skills#882).
run $'o/r#60\r'
ok "a ref with a trailing CR is accepted (rc $rc: $(cat "$tmp/err"))" "$([ "$rc" -eq 0 ] && [ "$(field 1 .ref)" = o/r#60 ]; echo $?)"

# --blockers (optivem/claude-skills#893): only the three blocker fields, from the ticket and its blocked-by links.
run o/r#18 o/r#12 o/r#43; full="$out"
: > "$tmp/gh.log"; GH_LOG="$tmp/gh.log" run --blockers o/r#18 o/r#12 o/r#43
ok "--blockers: a failed blocker read is exit 1 with its error line" "$([ "$rc" -eq 1 ] && field 3 '.error' | grep -q 'could not read its blockers'; echo $?)"
ok "--blockers: ref and the three fields only" "$([ "$(field 1 'keys_unsorted | join(",")')" = ref,stale_blockers,unclear_blockers,prose_wait ]; echo $?)"
want="$(jq -c 'if has("error") then . else {ref, stale_blockers, unclear_blockers, prose_wait} end' <<<"$full")"
ok "--blockers: the same values as the full pre-flight (got: $out)" "$([ "$out" = "$want" ] && [ "$(field 1 '.stale_blockers | length')" -gt 0 ] && [ "$(field 2 '.prose_wait')" != null ]; echo $?)"
ok "--blockers: no events, comments or other reads (got: $(tr '\n' ' ' < "$tmp/gh.log"))" "$([ -s "$tmp/gh.log" ] && ! grep -qvE '^repos/o/r/issues/[0-9]+(/dependencies/blocked_by)?$' "$tmp/gh.log"; echo $?)"
export MEET="$tmp/meet"; mkdir -p "$MEET"
run --blockers o/r#70 o/r#71
ok "--blockers: two tickets are read at once, printed in the order given (rc $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$(jq -sr 'map(.ref) | join(",")' <<<"$out")" = o/r#70,o/r#71 ]; echo $?)"
rm -f "$MEET"/*
PREWORK_JOBS=8 run --blockers o/r#80 o/r#81 o/r#82 o/r#83 o/r#84 o/r#85 o/r#86 o/r#87
peak="$(sort -n "$MEET.peak" | tail -n1 | tr -d ' ')"
ok "--blockers: at most 4 tickets at once (peak $peak)" "$([ "$rc" -eq 0 ] && [ "$peak" -le 4 ]; echo $?)"

# Long comments and a ticket that can't be read (optivem/claude-skills#892): nothing unbounded goes on a command line
# (200 KB passes Linux's per-argument limit too), and no ticket ever vanishes.
run o/r#280 o/r#281 o/r#3
ok "200 KB of comments: the ticket still has its line (rc $rc: $(head -c 300 "$tmp/err"))" "$([ "$(jq -r 'select(.ref == "o/r#280") | .refined' <<<"$out" | tr -d '\r')" = true ]; echo $?)"
ok "a ticket that can't be read: an error line, exit 1, the others still read" "$([ "$rc" -eq 1 ] && [ "$(jq -r 'select(.ref == "o/r#281") | has("error")' <<<"$out" | tr -d '\r')" = true ] && [ "$(wc -l <<<"$out")" -eq 3 ]; echo $?)"
printf '#!/usr/bin/env bash\nprintf "%%200000s\\n" end\n' > "$tmp/bin/stub-sync-long.sh"
mkdir -p "$tmp/long"; git -C "$tmp/long" init -q
OPTIVEM_SYNC_SH="$tmp/bin/stub-sync-long.sh" bash "$scripts/prework.sh" --start "$tmp/long.res" --no-lists "$tmp/long" >/dev/null 2>"$tmp/err"
ok "a step with 200 KB of output still gets its result line" "$([ "$(jq -r 'select(.step == "sync") | .out | endswith("end")' "$tmp/long.res" | tr -d '\r')" = true ]; echo $?)"

printf '%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
