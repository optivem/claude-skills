# Shared set-up of the prework*.test.sh files (not a test itself): a temp clone of o/r, the `gh` stub and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1058). Source it first; end the
# file with `finish`.
unset CLAUDE_CODE_SESSION_ID   # run-log.sh records it as a line of its own (optivem/claude-skills#984)
scripts="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$scripts/tests/ticket-lock-stub.sh"
export HOME="$tmp/home"  # no syncCommand or other setting from the real home
pass=0; fail=0
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin" "$tmp/clone" "$HOME"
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
case "$path" in repos/o/spaced/*|repos/o/gone/*) path="repos/o/r/${path#repos/o/*/}" ;; esac   # other repos with the same tickets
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
  repos/o/r/issues/300) issue 300 $'## Završeno kada\n- radi\n\n## Otvorena pitanja\n- [ ] Koje ime? - Recommended: x\n- [ ] Koja boja?\n\n## Odluke\n- Koje ime: x\n' open "" '[]' '[]' ;;
  repos/o/r/issues/301) issue 301 $'**Fertig, wenn (DoD):** der Test passt\n' open "" '[]' '[]' ;;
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
  repos/o/r/issues/98) issue 98 $'## Done when\n- ok\n\n## Decisions\n- Maybe together with #14, in one release\n- Ship it maybe with o/r#15 and #16\n- See #17, maybe with #18\n- Maybe with #19; it changes the same file as #19\n' open "" '[]' '[]' ;;
  repos/o/r/issues/98/dependencies/blocked_by) echo '[14,15,16,17,18,19]' | jq -c '[.[] | {state:"open",number:.,repository_url:"https://api.github.com/repos/o/r"}]' | jq -c "$filter" ;;
  repos/o/r/issues/303) issue 303 $'## Done when\n- d\n\n## Open questions\n- [ ] Push high-risk change bbb222 of this ticket (commit b2)? - Recommended: approve\n\n## Decisions\n- Push high-risk change aaa111 of this ticket (commit a1)?: approve (2027-01-01)\n' open "" '[]' '[]' ;;
  repos/o/r/issues/310) issue 310 $'## Done when\n- ok\n\n## Open questions\n\n```\n- [ ] example\n```\n' open "" '[]' '[]' ;;
  repos/o/r/issues/311) issue 311 $'## Done when\n- ok\n\n## Open questions\n\n~~~md\n## Example\n- [ ] example\n~~~\n\n- [ ] which host?\n' open "" '[]' '[]' ;;
  repos/o/r/issues/302) issue 302 $'- [ ] no heading\n\n## Before the work\n- [ ] which host? - Recommended: a\n\n```\n- [ ] in a code block\n```\n- [x] done\n\n## Steps\n- [ ] a\n\n### Part two\n- [ ] b\n\n## Steps to reproduce\n- [ ] c\n\n## Done when\n- [ ] d\n\n## Open questions\n- [ ] e?\n\n**Prerequisites**\n* [ ] get a key\n' open "" '[]' '[]' ;;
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
    body: "**Run:** x\n\n**Failing jobs:**\n- build\n\n<!-- pipeline-bug state=red run=1 sha=abc -->\n\n## Before\n- [ ] secret\n", type: {name: "Bug"}, author_association: "NONE",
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
finish() { printf '%s passed, %s failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]; }
