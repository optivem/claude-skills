#!/usr/bin/env bash
# Tests for scripts/gh-optivem.sh (optivem/claude-skills#896): the minimum version check, and the sync of one clone
# (syncCommand or gh optivem sync, the push hold, one line, the command's own exit code), and the commit command
# (optivem/claude-skills#897), and the tickets' statuses and links (optivem/claude-skills#898, #899). gh is a stub, no network.
# Run: bash scripts/tests/gh-optivem.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
. "$scripts/tests/gh-optivem-stub.sh"; gh_optivem_stub "$tmp/bin"; export PATH="$tmp/bin:$PATH" STUB_GHO_LOG="$tmp/log"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }
run() { out="$(bash "$scripts/gh-optivem.sh" "$@" 2>"$tmp/err")"; rc=$?; err="$(cat "$tmp/err")"; }

min="$(sed -n 's/^MIN_VERSION=//p' "$scripts/gh-optivem.sh")"
run check; check "the minimum version passes" '[ "$rc" -eq 0 ] && [[ "$out" == "gh-optivem 1.19.0 "* ]] && [ "$min" = 1.19.0 ]'
for v in 1.19.1 v1.20.0 v2.0.0 v1.100.0 v1.20.0-rc.1; do STUB_GHO_VERSION=$v run check; check "$v is new enough" '[ "$rc" -eq 0 ]'; done
for v in v1.18.1 1.9.9 v0.99.0 v1.19.0-rc.4; do
  STUB_GHO_VERSION=$v run check
  check "$v is too old: exit 1 with the upgrade command, nothing on stdout" '[ "$rc" -eq 1 ] && [ -z "$out" ] && [[ "$err" == *"${v#v} is installed, but $min"*"gh extension upgrade optivem"* ]]'
done
STUB_GHO_VERSION=none run check
check "missing: exit 1 naming the install and the upgrade command" '[ "$rc" -eq 1 ] && [[ "$err" == *"gh extension install optivem/gh-optivem"* ]] && [[ "$err" == *"gh extension upgrade optivem"* ]]'
STUB_GHO_VERSION=banana run check
check "an unreadable version is never taken as current" '[ "$rc" -eq 1 ] && [[ "$err" == *"can'"'"'t read"*"gh extension upgrade optivem"* ]]'
STUB_GHO_VERSION=dev-abc run check
check "a local dev build passes and says it was not compared" '[ "$rc" -eq 0 ] && [[ "$out" == *"not compared"* ]]'

git init -q --bare -b main "$tmp/origin.git"; git clone -q "$tmp/origin.git" "$tmp/w" 2>/dev/null
( cd "$tmp/w" && git commit -q --allow-empty -m init && git push -q -u origin main && git commit -q --allow-empty -m work && mkdir -p sub ) 2>/dev/null
ahead() { git -C "$tmp/w" rev-list --count '@{u}..HEAD'; }
settings() { mkdir -p "$tmp/w/.claude"; printf '%s\n' "$1" > "$tmp/w/.claude/optivem.json"; }

STUB_GHO_VERSION=v1.15.1 run sync "$tmp/w"
check "sync with a too old gh-optivem: exit 1, not run" '[ "$rc" -eq 1 ] && [[ "$err" == *"gh extension upgrade optivem"* ]] && [ ! -e "$tmp/log" ] && [ "$(ahead)" = 1 ]'
run sync "$tmp/w/sub"
check "sync: gh optivem sync in the clone, one line" '[ "$rc" -eq 0 ] && [ "$out" = "w: pushed (trunk-based)" ] && [ "$(sed "s#.*/##" "$tmp/log")" = w ] && [ "$(ahead)" = 0 ]'
for c in 1 6 7; do
  STUB_SYNC_RC=$c STUB_SYNC_LINE="Not synced — why $c" run sync "$tmp/w"
  check "sync: exit $c reaches the caller with its line" '[ "$rc" -eq "$c" ] && [ "$out" = "w: Not synced — why $c" ]'
done
settings '{"syncCommand": "echo custom; pwd > ../ran; exit 6"}'; rm -f "$tmp/log"
STUB_GHO_VERSION=none run sync "$tmp/w"
check "a set syncCommand wins, runs inside the clone, output and exit code as they are, no gh-optivem needed" '[ "$rc" -eq 6 ] && [ "$out" = custom ] && [ "$(sed "s#.*/##" "$tmp/ran")" = w ] && [ ! -e "$tmp/log" ]'
echo "run R" > "$tmp/w/.git/optivem-push-hold"; rm -f "$tmp/ran"
run sync "$tmp/w"
check "a held clone: gh optivem sync, never the custom command (optivem/claude-skills#818)" '[ "$rc" -eq 0 ] && [ ! -e "$tmp/ran" ] && [[ "$out" == "w: not pulled or pushed: pull held by run R" ]]'
STUB_GHO_VERSION=none run sync-check "$tmp/w"
check "sync-check: the custom command needs no gh-optivem, also while held; nothing runs" '[ "$rc" -eq 0 ] && [ ! -e "$tmp/ran" ]'
rm -f "$tmp/w/.git/optivem-push-hold"
settings '{'; run sync "$tmp/w"
check "unreadable settings: exit 1, never the default" '[ "$rc" -eq 1 ] && [[ "$err" == *"can'"'"'t read the plugin settings"* ]] && [ "$(wc -l < "$tmp/log")" -eq 1 ]'
rm -rf "$tmp/w/.claude"
STUB_GHO_VERSION=v1.0.0 run sync-check "$tmp/w"; check "sync-check: too old is exit 1" '[ "$rc" -eq 1 ]'
run sync "$tmp/home"; check "not a clone: exit 1" '[ "$rc" -eq 1 ] && [[ "$err" == *"not in a git repo"* ]]'
run; check "no mode: exit 2" '[ "$rc" -eq 2 ]'
run sync a b; check "two clones: exit 2" '[ "$rc" -eq 2 ]'

# commit-cmd (optivem/claude-skills#897)
top="$(git -C "$tmp/w" rev-parse --show-toplevel)"; ws="$top/.git/optivem-workspace"
run commit-cmd "$tmp/w/sub"
check "commit-cmd: gh optivem commit for this clone, --yes, absolute paths" '[ "$rc" -eq 0 ] && [ "$out" = "gh optivem commit --yes --repo $top --workspace=$ws" ]'
check "commit-cmd: the workspace file names this clone alone" '[ "$(jq -r ".folders[].path" "$ws/clone.code-workspace" | tr -d "\r")" = "$top" ] && [ "$(ls "$ws")" = clone.code-workspace ]'
run commit-cmd --no-push --files-only "$tmp/w"
check "commit-cmd: the flags" '[ "$out" = "gh optivem commit --yes --no-push --files-only --repo $top --workspace=$ws" ]'
settings '{"commitCommand": "my commit"}'
STUB_GHO_VERSION=none run commit-cmd --no-push "$tmp/w"
check "commit-cmd: a set commitCommand wins, no gh-optivem needed" '[ "$rc" -eq 0 ] && [ "$out" = "my commit --yes --no-push --repo $top" ]'
run commit-cmd --default "$tmp/w"; check "commit-cmd --default: gh optivem commit all the same" '[[ "$out" == "gh optivem commit --yes --repo "* ]]'
rm -rf "$tmp/w/.claude"
STUB_GHO_VERSION=v1.15.1 run commit-cmd "$tmp/w"
check "commit-cmd: too old is exit 1, nothing printed to run" '[ "$rc" -eq 1 ] && [ -z "$out" ] && [[ "$err" == *"gh extension upgrade optivem"* ]]'
git init -q "$tmp/my repo"; run commit-cmd "$tmp/my repo"; rm -f "$tmp/log"; eval "$out --paths f m"
check "commit-cmd: a path with a space survives the shell" 'grep -qx -- ".*/my repo" "$tmp/log" && grep -qx -- "--workspace=.*/my repo/.git/optivem-workspace" "$tmp/log"'
git -C "$tmp/w" worktree add -q "$tmp/wt" 2>/dev/null; run commit-cmd "$tmp/wt"
check "commit-cmd: a linked worktree is refused with what to run there" '[ "$rc" -eq 1 ] && [ -z "$out" ] && [[ "$err" == *"linked worktree"* ]] && [[ "$err" != *"--all"* ]]'
run commit-cmd --no-push --files-only "$tmp/wt"
check "commit-cmd: the command named for a worktree keeps the flags and lists the files" '[ "$rc" -eq 1 ] && [[ "$err" == *"gh optivem commit --yes --no-push --files-only --paths "* ]]'
git -C "$tmp/w" checkout -q --detach; run commit-cmd "$tmp/w"
check "commit-cmd: a detached HEAD is refused, nothing printed to run" '[ "$rc" -eq 1 ] && [ -z "$out" ] && [[ "$err" == *"detached HEAD"*"check out a branch"* ]]'
settings '{"commitCommand": "my commit"}'; run commit-cmd "$tmp/w"
check "commit-cmd: a set commitCommand decides itself on a detached HEAD" '[ "$rc" -eq 0 ] && [[ "$out" == "my commit "* ]]'
rm -rf "$tmp/w/.claude"; git -C "$tmp/w" checkout -q main
g() { git -C "$tmp/w" "$@" >/dev/null 2>&1; }
echo a > "$tmp/w/r"; g add r; g commit -m a; g checkout -b side HEAD~1; echo b > "$tmp/w/r"; g add r; g commit -m b; g rebase main
check "the fixture's rebase stopped" '[ -d "$tmp/w/.git/rebase-merge" ]'
run commit-cmd "$tmp/w"
check "commit-cmd: a stopped rebase is refused" '[ "$rc" -eq 1 ] && [ -z "$out" ] && [[ "$err" == *"stopped rebase"* ]]'
g rebase --abort; g checkout main
run commit-cmd --push "$tmp/w"; check "commit-cmd: an unknown flag is exit 2" '[ "$rc" -eq 2 ]'

# tickets (optivem/claude-skills#898; ignoreLabels: ignore-labels.test.sh)
git init -q "$tmp/t"; git -C "$tmp/t" remote add origin https://github.com/o/r.git
last() { tail -n1 "$tmp/log"; }
STUB_TICKETS_OUT=$'o/r#2 #2 urgent\no/r#1 #1 plain' run tickets -C "$tmp/t" list ready
check "tickets list: the clone's repo, the lines in the order given" '[ "$rc" -eq 0 ] && [ "$(last)" = "tickets list ready --repo o/r" ] && [ "$out" = "o/r#2 #2 urgent"$'"'\n'"'"o/r#1 #1 plain" ]'
run tickets -C "$tmp/t" list ready
check "tickets list: an empty queue is no output, exit 0" '[ "$rc" -eq 0 ] && [ -z "$out$err" ]'
STUB_TICKETS_ERR="warning: no epic order: HTTP 500" STUB_TICKETS_OUT="o/r#1 #1 plain" run tickets -C "$tmp/t" list ready
check "tickets list: a warning is passed on" '[ "$rc" -eq 0 ] && [ "$out" = "o/r#1 #1 plain" ] && [[ "$err" == *"no epic order"* ]]'
STUB_TICKETS_RC=1 STUB_TICKETS_ERR="ERROR: list the open issues of o/r: HTTP 502" run tickets -C "$tmp/t" list ready --json
check "tickets list: unreadable is exit 1 with the reason, never an empty queue" '[ "$rc" -eq 1 ] && [ -z "$out" ] && [[ "$err" == *"HTTP 502"* ]]'
for v in list status move epics; do
  case $v in list) a=(ready) ;; status) a=(7) ;; move) a=(7 done) ;; epics) a=() ;; esac
  STUB_TICKETS_RC=1 STUB_TICKETS_ERR="ERROR: gh: Forbidden: access to this repository is not enabled for this session (HTTP 403)" run tickets -C "$tmp/t" $v ${a[@]+"${a[@]}"}
  check "tickets $v: a repo not attached to the cloud session is exit 5" '[ "$rc" -eq 5 ] && [ -z "$out" ] && [[ "$err" == *"attached to this session"* ]]'
done
rm -f "$tmp/log"; STUB_GHO_VERSION=v1.7.0 STUB_TICKETS_OUT="List tickets and move them" run tickets -C "$tmp/t" move 7 done
check "tickets: a too old gh-optivem (help, exit 0) is never called: exit 1 with the upgrade command" '[ "$rc" -eq 1 ] && [ -z "$out" ] && [ ! -e "$tmp/log" ] && [[ "$err" == *"gh extension upgrade optivem"* ]]'
STUB_TICKETS_OUT="o/r#7 In progress" run tickets -C "$tmp/t" move '#7' inProgress
check "tickets move: a bare number is an issue of the clone's repo" '[ "$rc" -eq 0 ] && [ "$out" = "o/r#7 In progress" ] && [ "$(last)" = "tickets move #7 inProgress --repo o/r" ]'
run tickets -C / move o/x#7 done
check "tickets move: a full ref needs no clone" '[ "$rc" -eq 0 ] && [ "$(last)" = "tickets move o/x#7 done" ]'
STUB_TICKETS_RC=1 STUB_TICKETS_ERR="ERROR: o/r#7 is a story" run tickets -C "$tmp/t" move 7 done
check "tickets move: a refused move is exit 1 with the reason" '[ "$rc" -eq 1 ] && [[ "$err" == *"is a story"* ]]'
run tickets -R o/z status 7; check "tickets -R: that repo; no status is an empty line" '[ "$rc" -eq 0 ] && [ -z "$out" ] && [ "$(last)" = "tickets status 7 --repo o/z" ]'
run tickets -C "$tmp/home" list ready; check "tickets list outside a clone: exit 1, said" '[ "$rc" -eq 1 ] && [[ "$err" == *"could not resolve the GitHub repo"* ]]'
run tickets -C / epics o/a o/b --json; check "tickets epics: the repos named" '[ "$rc" -eq 0 ] && [ "$(last)" = "tickets epics o/a o/b --json" ]'
t0="$(date +%s)"; STUB_TICKETS_SLEEP=30 OPTIVEM_GH_TIMEOUT=2 run tickets -C "$tmp/t" list inProgress --json; took=$(( $(date +%s) - t0 ))
check "tickets: a stalled command is exit 124 at 5 times the limit, naming the repo and the call (${took}s; optivem/claude-skills#861)" '[ "$rc" -eq 124 ] && [ -z "$out" ] && [ "$took" -lt 20 ] && [[ "$err" == *"gh timed out after 10s (o/r): gh optivem tickets list inProgress --json"* ]]'
# links (optivem/claude-skills#899)
STUB_TICKETS_OUT="o/r#5 is blocked by o/b#7" run tickets -C "$tmp/t" link 5 --blocked-by o/b#7
check "tickets link: across repos, a bare number is the clone's repo" '[ "$rc" -eq 0 ] && [ "$out" = "o/r#5 is blocked by o/b#7" ] && [ "$(last)" = "tickets link 5 --blocked-by o/b#7 --repo o/r" ]'
run tickets unlink o/r#6 --parent o/r#5; check "tickets unlink: full refs need no clone" '[ "$rc" -eq 0 ] && [ "$(last)" = "tickets unlink o/r#6 --parent o/r#5" ]'
STUB_TICKETS_OUT='{"ref":"o/r#5","blocked_by":[],"parent":null,"sub_issues":[]}' run tickets links o/r#5 --json
check "tickets links: the JSON as it is" '[ "$rc" -eq 0 ] && [ "$(jq -r .ref <<<"$out" | tr -d "\r")" = o/r#5 ]'
STUB_TICKETS_RC=1 STUB_TICKETS_ERR="ERROR: read the blockers of o/r#5: HTTP 500" run tickets links o/r#5
check "tickets links: unreadable is exit 1 with the reason, never no blockers" '[ "$rc" -eq 1 ] && [ -z "$out" ] && [[ "$err" == *"HTTP 500"* ]]'
STUB_TICKETS_RC=5 STUB_TICKETS_ERR="ERROR: o/b isn't attached to this session; attach it to the session (add_repo) and retry" run tickets link o/r#5 --blocked-by o/b#7
check "tickets link: a repo not attached to the cloud session is exit 5, naming it" '[ "$rc" -eq 5 ] && [[ "$err" == *"o/b isn'"'"'t attached"* ]]'
run tickets acceptance pass; check "tickets: another command is exit 2, not run" '[ "$rc" -eq 2 ] && [[ "$(last)" != *acceptance* ]]'
# pending-verification (optivem/claude-skills#960): never in a list of work, whatever the installed gh-optivem does.
p='{"ref":"o/r#1","number":1,"title":"waits","labels":["Pending-Verification"]}'
w='{"ref":"o/r#2","number":2,"title":"work","labels":[]}'
STUB_TICKETS_OUT="$p"$'\n'"$w" run tickets -C "$tmp/t" list ready --json
check "tickets list --json: a ticket waiting for its reporter is left out" '[ "$rc" -eq 0 ] && [ "$out" = "$w" ]'
STUB_TICKETS_OUT="$p" run tickets -C "$tmp/t" list inReview --json
check "tickets list --json: only such tickets: no output, exit 0" '[ "$rc" -eq 0 ] && [ -z "$out" ]'
# An epic's counts leave such a ticket out in gh-optivem itself (1.19.0, optivem/gh-optivem#633): passed on as they are,
# since subtracting it here too would make an epic in progress look idle.
STUB_TICKETS_OUT='{"ref":"o/r#30","in_progress":0,"in_review":1,"in_flight":true}' run tickets -C "$tmp/t" epics --json
check "tickets epics: gh-optivem's counts and in-flight flag are passed on unchanged" '[ "$rc" -eq 0 ] && [ "$(jq -r '"'"'"\(.in_review) \(.in_flight)"'"'"' <<<"$out" | tr -d "\r")" = "1 true" ] && [ "$(last)" = "tickets epics --json --repo o/r" ]'
run tickets; check "tickets with no command: exit 2" '[ "$rc" -eq 2 ]'

echo "gh-optivem: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
