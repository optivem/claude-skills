#!/usr/bin/env bash
# Tests for scripts/in-progress.sh (optivem/claude-skills#429, #430, #650) with `gh` and gh-optivem.sh stubbed: in-progress tickets
# sorted into live (in flight, left to implement), shipped (a pushed commit names it, not verified), stale (back to
# ready or backlog) and other (someone else's).
# Throwaway git clone, no network. Run: bash scripts/tests/in-progress.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$(cd "$(dirname "$0")" && pwd)/ticket-lock-stub.sh"
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export OPTIVEM_GHO_SH="$tmp/bin/gho.sh"
export OPTIVEM_SCRATCH_ROOT="$tmp/scratch"; mkdir -p "$OPTIVEM_SCRATCH_ROOT"   # no real lane clone is read

old="2020-01-01T00:00:00Z" new="$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%SZ)"
line() { printf '{"ref":"o/r#%s","title":"T%s","assignees":%s,"updated_at":"%s"}\n' "$1" "$1" "$2" "$3"; }
{ line 1 '["me"]' "$old"; line 2 '["me"]' "$old"; line 3 '[]' "$old"; line 4 '["bob"]' "$old"
  line 5 '["me"]' "$old"; line 6 '["me"]' "$new"; line 7 '["me"]' "$old"; line 8 '["me"]' "$old"
  line 9 '[]' "$old"; line 10 '["me"]' "$old"; line 11 '["me"]' "$old"; line 13 '["me"]' "$old"
  line 14 '["me"]' "$old"; line 15 '["bob"]' "$new"; } > "$STUB_DIR/list"

# gh-optivem.sh stub: tickets list prints $STUB_DIR/list (or exits $STUB_DIR/rc); move is logged.
cat > "$tmp/bin/gho.sh" <<'SH'
#!/usr/bin/env bash
[ ! -f "$STUB_DIR/rc" ] || exit "$(cat "$STUB_DIR/rc")"
[ "${1:-}" = tickets ] || exit 9; shift
while [ $# -gt 0 ]; do case "$1" in -C) shift 2 ;; *) break ;; esac; done
case "$1" in
  list) if [ "$2" = ready ]; then cat "$STUB_DIR/ready" 2>/dev/null || true; else cat "$STUB_DIR/list"; fi ;;
  move) [ ! -f "$STUB_DIR/movefail" ] || { echo "HTTP 500: move refused" >&2; exit 1; }; echo "$2 $3" >> "$STUB_DIR/moves" ;;
  *) exit 1 ;;
esac
SH
# gh stub: o/r#40 is an open run holding o/r#1 (unticked) and o/r#2 (ticked); bodies of #1 and #2 have a Done when.
# Its last own write (over REST) is a comment 5 minutes ago. o/r#42 (holds o/r#13) last wrote in 2020; o/r#43 (holds
# o/r#14) too, but its updated_at is recent (a transfer bumped it): both are dead runs (optivem/claude-skills#650).
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
filter="" path="" method="" gn=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; -X) method="$2"; shift 2 ;; -f|-F) [[ "$2" != n=* ]] || gn="${2#n=}"; shift 2 ;; api) shift ;; *) path="$1"; shift ;; esac
done
if [ "$path" = graphql ]; then echo graphql >> "$STUB_DIR/gql"; echo "HTTP 403: GraphQL is blocked in this session" >&2; exit 1; fi
method="${method:-GET}"
if [ "$method" = DELETE ]; then echo "$path" >> "$STUB_DIR/deletes"; echo '{}'; exit 0; fi
case "$path" in
  user) data='{"login":"me"}' ;;
  repos/o/r/issues\?state=open*) data='[{"number":40,"title":"Implement run 2026-12-08","body":"Last audit: never\n- [ ] o/r#1 T1\n- [x] o/r#2 T2\n- [ ] o/r#12 T12"},{"number":41,"title":"Other","body":"- [ ] o/r#3 T3"},{"number":42,"title":"Implement run 2026-12-01","updated_at":"2020-01-02T00:00:00Z","body":"- [ ] o/r#13 T13"},{"number":43,"title":"Implement run 2026-12-07","updated_at":"'"$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%SZ)"'","body":"- [ ] o/r#14 T14"}]' ;;
  repos/o/r/issues/50/comments) data='[{"author_association":"OWNER","created_at":"2026-01-01T00:00:00Z","body":"In run o/r#91"},{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"In run o/r#90"}]' ;;
  repos/o/r/issues/51/comments) data='[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"In run o/r#91"}]' ;;
  repos/o/r/issues/52/comments) data='[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"mine, hands off"}]' ;;
  repos/o/r/issues/53/comments) data='[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"In run o/r#92"}]' ;;
  repos/o/r/issues/58/events) echo "HTTP 503: server error" >&2; exit 1 ;;
  repos/o/r/issues/*/events) data='[]' ;;
  repos/o/r/issues/5[6-9]/comments)
    case "$path" in */56/*) claim=91 ;; */57/*) claim=92 ;; */58/*) claim=91 ;; *) claim=99 ;; esac
    data='[{"id":1,"author_association":"OWNER","user":{"login":"me"},"created_at":"2026-01-01T00:00:00Z","body":"In run o/r#92"},{"id":2,"author_association":"OWNER","user":{"login":"me"},"created_at":"2026-01-02T00:00:00Z","body":"optivem-claim: run o/r#'"$claim"'\n(the earliest claim comment wins)"}]' ;;
  repos/o/r/issues/77) data='{"created_at":"2020-01-01T00:00:00Z","body":"- [ ] o/r#1 T1"}' ;;
  repos/o/r/issues/40) data='{"created_at":"2020-01-01T00:00:00Z","body":"- [ ] o/r#1 T1"}' ;;
  repos/o/r/issues/40/comments\?per_page=100) data='[{"created_at":"'"$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%SZ)"'","updated_at":null}]' ;;
  repos/o/r/issues/42/comments\?per_page=100|repos/o/r/issues/43/comments\?per_page=100) data='[]' ;;
  repos/o/r/issues/42|repos/o/r/issues/43) data='{"created_at":"2020-01-02T00:00:00Z","body":"just an idea"}' ;;
  repos/o/r/issues/1|repos/o/r/issues/2|repos/o/r/issues/10) data='{"body":"## Why\nx\n\n## Done when\n- it works"}' ;;
  repos/o/r/issues/*) data='{"body":"just an idea"}' ;;
  *) echo "gh stub: unexpected: $path" >&2; exit 1 ;;
esac
jq -r "$filter" <<<"$data"
SH
chmod +x "$tmp/bin/gh" "$tmp/bin/gho.sh"

git init -q "$tmp/clone" && git -C "$tmp/clone" remote add origin https://github.com/o/r.git
# Old pushed commits on origin/main: #7 named bare (shipped), #9 by full ref (shipped), #8 only by a WIP commit (stale),
# #10 only by a partial commit (stale), #11 only by a version bump commit (stale).
for m in "Fix export (#7)" "WIP: export (o/r#8)" "Fix import (o/r#9)" "Add stage (partial, o/r#10)" "Bump to 2.9.0 (o/r#11)"; do
  GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty --date=2020-01-01T00:00:00Z -m "$m"
done
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
s7="$(git -C "$tmp/clone" log --format=%h -n1 --grep='#7')" s9="$(git -C "$tmp/clone" log --format=%h -n1 --grep='#9')"
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "Start on export (#5)"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { out="$(bash "$scripts/in-progress.sh" -C "$tmp/clone" --tracking o/r "$@" 2>"$tmp/err" | tr -d '\r')"; rc=${PIPESTATUS[0]}; }
has() { grep -qx -- "$1" <<<"$out"; echo $?; }
# A ticket lock written by hand: <number> <run> <renewed>
plant() {
  local tree sha blob
  [ -d "$LOCK_GIT" ] || git init -q --bare "$LOCK_GIT"
  blob="$(printf optivem-lock | git --git-dir="$LOCK_GIT" hash-object -w --stdin)"
  tree="$(printf '100644 blob %s\tlock\n' "$blob" | git --git-dir="$LOCK_GIT" mktree)"
  sha="$(printf 'tree %s\nauthor t <t@t> 0 +0000\ncommitter t <t@t> 0 +0000\n\noptivem-lock\nrun: %s\ncomputer: pc9\nlogin: me\ntaken: %s\nrenewed: %s\n' "$tree" "$2" "$3" "$3" \
    | git --git-dir="$LOCK_GIT" hash-object -t commit -w --stdin)"
  git --git-dir="$LOCK_GIT" update-ref "refs/optivem/locks/ticket-$1/1" "$sha"
}
holder() { bash "$scripts/ticket-lock.sh" read "o/r#$1" | awk '$1 == "held" { sub(/^([^ ]+ ){6}/, ""); print }'; }

case="live and stale"
run
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "held by an open run: live" "$(has 'live o/r#1 - unticked in the open run o/r#40 - T1')"
ok "not held, refined: stale to ready" "$(has 'stale o/r#2 ready - no running implement run holds it - T2')"
ok "unassigned, not refined: stale to backlog" "$(has 'stale o/r#3 backlog - no running implement run holds it - T3')"
ok "someone else's, quiet past the limit: flagged, never moved (#681)" "$(has 'flagged o/r#4 - assigned to bob, no update since 2020-01-01T00:00:00Z (more than 1 hours) - T4')"
ok "someone else's, updated in the limit: other" "$(has 'other o/r#15 - assigned to bob - T15')"
ok "default limit 1 hour (#681): a claim 5 minutes ago is live" "$(has 'live o/r#6 - claimed or updated in the last 1 hours - T6')"
ok "held by a live run: never stale (#681)" "$(grep -q '^stale o/r#1 ' <<<"$out"; [ $? = 1 ]; echo $?)"
ok "a recent commit names it: live" "$(has 'live o/r#5 - a commit names it in the last 1 hours - T5')"
ok "nothing moved without --apply" "$([ ! -f "$STUB_DIR/moves" ]; echo $?)"

case="a dead run holds nothing (optivem/claude-skills#650)"
ok "a run that wrote 5 minutes ago: live" "$(has 'live o/r#1 - unticked in the open run o/r#40 - T1')"
ok "a run quiet past runStaleHours: stale, names the run and its last write" "$(has 'stale o/r#13 backlog - its run o/r#42 is quiet, last write 2020-01-02T00:00:00Z (more than 2 hours ago) - T13')"
ok "a quiet run whose updated_at is recent (a transfer): still stale" "$(has 'stale o/r#14 backlog - its run o/r#43 is quiet, last write 2020-01-02T00:00:00Z (more than 2 hours ago) - T14')"

case="a run still working in its lane clones is not stale (optivem/claude-skills#1091)"
. "$scripts/tests/lane-fixture.sh"
lane_fixture "$tmp/lanes" r-42   # o/r#42, quiet since 2020, holds o/r#13
run
ok "its ticket is live (got: $(grep ' o/r#13 ' <<<"$out") $(cat "$tmp/err"))" "$(has 'live o/r#13 - unticked in the open run o/r#42 - T13')"
echo more > "$lane/file"; git -C "$lane" -c user.name=t -c user.email=t@t commit -q -am "Lane work (o/r#13)"
age_tree "$lane" 2020-01-01T00:00:00Z
run
ok "quiet clone with an unpushed commit: still held (got: $(grep ' o/r#13 ' <<<"$out") $(cat "$tmp/err"))" "$(has 'live o/r#13 - unticked in the open run o/r#42 - T13')"
rm -rf "$OPTIVEM_SCRATCH_ROOT/p"

case="REST only: the run's last write never uses GraphQL, which a cloud session blocks (optivem/claude-skills#753)"
rm -f "$STUB_DIR/gql"
run
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "no GraphQL call" "$([ ! -f "$STUB_DIR/gql" ]; echo $?)"
ok "a run that commented 5 minutes ago: live" "$(has 'live o/r#1 - unticked in the open run o/r#40 - T1')"
ok "a run quiet since its creation: stale" "$(has 'stale o/r#13 backlog - its run o/r#42 is quiet, last write 2020-01-02T00:00:00Z (more than 2 hours ago) - T13')"
run

case="shipped, not verified (#436)"
ok "a pushed commit names it: shipped" "$(has "shipped o/r#7 $s7 - no running implement run holds it, but commit $s7 on origin/main names it - T7")"
ok "unassigned, full ref: shipped" "$(has "shipped o/r#9 $s9 - no running implement run holds it, but commit $s9 on origin/main names it - T9")"
mkdir -p "$tmp/clone/.claude"; echo '{"closeAt":"deploy"}' > "$tmp/clone/.claude/optivem.json"; run --apply
ok "closeAt deploy: a shipped one says In review, and is not moved (optivem/claude-skills#1103)" "$([ "$(has "shipped o/r#7 $s7 - no running implement run holds it, but commit $s7 on origin/main names it; verify it, then move it to In review (closeAt: deploy) - T7")" = 0 ] && ! grep -q "o/r#7 " "$STUB_DIR/moves" 2>/dev/null; echo $?)"
rm -rf "$tmp/clone/.claude"; run
ok "only a WIP commit names it: stale" "$(has 'stale o/r#8 backlog - no running implement run holds it - T8')"

ok "only a partial commit names it: stale" "$(has 'stale o/r#10 ready - no running implement run holds it - T10')"
ok "only a version bump commit names it: stale" "$(has 'stale o/r#11 backlog - no running implement run holds it - T11')"

case="in flight (#430)"
ok "assigned to me, in progress, held: in flight, never stale" "$(grep -q '^stale o/r#1 ' <<<"$out"; [ $? = 1 ]; echo $?)"

case="the run handing back"
run --ending o/r#40
ok "its unticked ticket is stale" "$(has 'stale o/r#1 ready - its implement run o/r#40 is ending - T1')"
ok "a recent claim still live" "$(has 'live o/r#6 - claimed or updated in the last 1 hours - T6')"

case="the run handing back never frees a live run's lock (#1084 review)"
# o/r#1 is on the checklist of the ending run o/r#77 and of the live run o/r#40, which holds its lock.
rm -rf "$LOCK_GIT"; plant 1 o/r#40 "$new"; run --ending o/r#77 --apply
ok "the live run's lock stays (got $(holder 1))" "$([ "$(holder 1)" = o/r#40 ]; echo $?)"
rm -rf "$LOCK_GIT"; plant 1 o/r#77 "$new"; run --ending o/r#77 --apply
ok "the ending run's own lock goes (got $(holder 1))" "$([ -z "$(holder 1)" ]; echo $?)"
rm -rf "$LOCK_GIT"; rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"

case="pushed seconds ago, run ending (#463)"
# o/r#12: its commit was pushed just now (origin/main moved to it), the ending run still holds it unticked: never moved.
line 12 '["me"]' "$new" >> "$STUB_DIR/list"
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "Add export retry (o/r#12)"
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
s12="$(git -C "$tmp/clone" log --format=%h -n1 --grep='#12')"
run --ending o/r#40
ok "just pushed, commit on origin/main: shipped, not stale" "$(has "shipped o/r#12 $s12 - its implement run o/r#40 is ending, but commit $s12 on origin/main names it - T12")"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"
run --ending o/r#40 --apply
ok "just pushed: never moved by --apply" "$(! grep -q '^o/r#12 ' "$STUB_DIR/moves" 2>/dev/null; echo $?)"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"

case="apply"
# o/r#13 is held by the quiet run o/r#42 (its lock goes with it); o/r#14 carries a lock of a run that was not judged.
rm -rf "$LOCK_GIT"; plant 13 o/r#42 "$old"; plant 14 o/r#99 "$old"
run --apply
ok "exit 0" "$rc"
ok "moves only the stale ones, never a shipped one" "$([ "$(cat "$STUB_DIR/moves")" = "$(printf '%s\n' 'o/r#2 ready' 'o/r#3 backlog' 'o/r#8 backlog' 'o/r#10 ready' 'o/r#11 backlog' 'o/r#13 backlog' 'o/r#14 backlog')" ]; echo $?)"
ok "prints moved lines" "$(has 'moved o/r#3 backlog')"
ok "unassigns me only where assigned and moved" "$([ "$(cat "$STUB_DIR/deletes")" = "$(printf '%s\n' repos/o/r/issues/2/assignees repos/o/r/issues/8/assignees repos/o/r/issues/10/assignees repos/o/r/issues/11/assignees repos/o/r/issues/13/assignees repos/o/r/issues/14/assignees)" ]; echo $?)"

case="no tracking issues"
out="$(bash "$scripts/in-progress.sh" -C "$tmp/clone" --tracking none --me me 2>&1 | tr -d '\r')"
ok "an unheld ticket is stale" "$(has 'stale o/r#1 ready - no running implement run holds it - T1')"

case="repo not attached"
echo 5 > "$STUB_DIR/rc"; run
ok "board exit passed on" "$([ "$rc" = 5 ]; echo $?)"
rm -f "$STUB_DIR/rc"

case="staleInProgressHours setting (optivem/claude-skills#548)"
mkdir -p "$tmp/clone/.claude"; echo '{"triage":{"staleInProgressHours":6}}' > "$tmp/clone/.claude/optivem.json"
run
ok "the setting is the window (6 hours)" "$(has 'live o/r#5 - a commit names it in the last 6 hours - T5')"
run --recent 3
ok "--recent wins over the setting" "$(has 'live o/r#5 - a commit names it in the last 3 hours - T5')"
echo '{"triage":{"staleInProgressHours":"soon"}}' > "$tmp/clone/.claude/optivem.json"
run
ok "a bad setting is an error naming it (rc $rc)" "$([ "$rc" = 1 ] && grep -q 'staleInProgressHours' "$tmp/err"; echo $?)"
rm "$tmp/clone/.claude/optivem.json"

case="stale claims on Ready tickets (optivem/claude-skills#703)"
printf '#!/usr/bin/env bash\n[ "$3" = alive ] || exit 1\ncase "$4" in o/r#90) echo "dead $4 2020-01-01T00:00:00Z" ;; o/r#91) echo "live $4 2026-01-01T00:00:00Z" ;; o/r#92) echo "closed $4" ;; *) exit 1 ;; esac\n' > "$tmp/bin/run-ticket.sh"
chmod +x "$tmp/bin/run-ticket.sh"; export OPTIVEM_RUN_TICKET_SH="$tmp/bin/run-ticket.sh"
{ line 50 '["me"]' "$old"; line 51 '["me"]' "$old"; line 52 '["me"]' "$old"; line 53 '["me"]' "$old"; line 54 '[]' "$old"; line 55 '["bob"]' "$old"; } > "$STUB_DIR/ready"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"
run
ok "dead run named by the newest claim: stale-ready" "$(has 'stale-ready o/r#50 o/r#90 - its claim names the run o/r#90, which is dead: nothing holds it - T50')"
ok "closed run: stale-ready" "$(has 'stale-ready o/r#53 o/r#92 - its claim names the run o/r#92, which is closed: nothing holds it - T53')"
ok "live run, no run claim, unassigned, someone else's: not listed" "$(! grep -qE '^stale-ready o/r#(51|52|54|55) ' <<<"$out"; echo $?)"
ok "nothing unassigned without --apply" "$([ ! -f "$STUB_DIR/deletes" ]; echo $?)"
# #53: the lock of the closed run judged stale; #50: a lock of another run than the one judged stale (#1084 review).
plant 53 o/r#92 "$old"; plant 50 o/r#92 "$old"
run
ok "no lock released without --apply" "$([ "$(holder 53)" = o/r#92 ]; echo $?)"
run --apply
ok "the returned ticket's lock is released (got $(holder 53))" "$([ -z "$(holder 53)" ]; echo $?)"
ok "another run's lock stays" "$([ "$(holder 50)" = o/r#92 ]; echo $?)"
ok "--apply unassigns the stale-ready ones only, no move" "$(grep -q '^unassigned o/r#50$' <<<"$out" && [ "$(grep -c 'issues/5[0-9]/assignees' "$STUB_DIR/deletes")" = 2 ] && ! grep -q '^o/r#5' "$STUB_DIR/moves"; echo $?)"
: > "$STUB_DIR/list"; rm -f "$STUB_DIR/deletes"
run
ok "no in-progress tickets: stale-ready still listed (got rc $rc)" "$([ "$rc" = 0 ] && has 'stale-ready o/r#50 o/r#90 - its claim names the run o/r#90, which is dead: nothing holds it - T50' >/dev/null; echo $?)"
rm -f "$STUB_DIR/ready"

case="a claim of a live run keeps a Ready ticket, whatever its older In run comment (optivem/claude-skills#1092)"
# All four: an In run comment of the closed o/r#92, then a claim. #56 by the live o/r#91; #57 by the closed o/r#92;
# #58 unreadable (its events fail); #59 by o/r#99, which run-ticket.sh alive can't answer for.
{ line 56 '["me"]' "$old"; line 57 '["me"]' "$old"; line 58 '["me"]' "$old"; line 59 '["me"]' "$old"; } > "$STUB_DIR/ready"
rm -f "$STUB_DIR/deletes"
run --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "a live claim: neither reported nor unassigned" "$(! grep -q 'o/r#56' <<<"$out" && ! grep -q 'issues/56/' "$STUB_DIR/deletes"; echo $?)"
ok "all runs closed: still reported and unassigned (#703)" "$(has 'stale-ready o/r#57 o/r#92 - its claim names the run o/r#92, which is closed: nothing holds it - T57' >/dev/null && has 'unassigned o/r#57' >/dev/null; echo $?)"
ok "a claim that can't be read, or whose run can't be asked: never unassigned (got: $(cat "$STUB_DIR/deletes"))" "$([ "$(cat "$STUB_DIR/deletes")" = 'repos/o/r/issues/57/assignees' ]; echo $?)"
ok "and it says so, naming the ticket (got: $(cat "$tmp/err"))" "$(grep -q 'o/r#58: its claim could not be read, left assigned' "$tmp/err" && grep -q 'o/r#59: its claim could not be read, left assigned' "$tmp/err"; echo $?)"
rm -f "$STUB_DIR/ready" "$STUB_DIR/deletes"

case="bad arguments"
run --recent x
ok "exit 2" "$([ "$rc" = 2 ]; echo $?)"

case="the current branch's upstream is tried (optivem/claude-skills#685)"
# o/r#16 is named only by an old commit on origin/feat, the upstream of the current branch (not origin/HEAD, main or master).
git -C "$tmp/clone" checkout -q -b feat
GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty --date=2020-01-01T00:00:00Z -m "Work on a branch (o/r#16)"
git -C "$tmp/clone" update-ref refs/remotes/origin/feat HEAD
git -C "$tmp/clone" config branch.feat.remote origin; git -C "$tmp/clone" config branch.feat.merge refs/heads/feat
s16="$(git -C "$tmp/clone" log --format=%h -n1 --grep='#16')"
line 16 '["me"]' "$old" >> "$STUB_DIR/list"
run
ok "shipped through the upstream branch" "$(has "shipped o/r#16 $s16 - no running implement run holds it, but commit $s16 on origin/feat names it - T16")"
ok "no literal n branch is tried" "$(! grep -q 'on n names' <<<"$out"; echo $?)"

case="an epic is never returned, a deferred ticket goes to backlog (optivem/claude-skills#838)"
{ printf '{"ref":"o/r#60","title":"T60","assignees":["me"],"updated_at":"%s","labels":["epic"]}\n' "$old"
  printf '{"ref":"o/r#10","title":"T10","assignees":["me"],"updated_at":"%s","labels":["deferred"]}\n' "$old"
  printf '{"ref":"o/r#62","title":"T62","assignees":["me"],"updated_at":"%s","labels":["Epic","deferred"]}\n' "$old"; } > "$STUB_DIR/list"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"
run --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "an epic is skipped and says so" "$(has 'epic o/r#60 - an epic follows its sub-issues, never returned itself: judged by their own lines - T60')"
ok "a deferred epic is still an epic" "$(has 'epic o/r#62 - an epic follows its sub-issues, never returned itself: judged by their own lines - T62')"
ok "a stale deferred ticket goes to backlog, never ready" "$(has 'stale o/r#10 backlog - no running implement run holds it; it is deferred - T10')"
ok "no epic line says stale" "$(! grep -qE '^stale o/r#(60|62) ' <<<"$out"; echo $?)"
ok "only the deferred ticket moved and unassigned" "$([ "$(cat "$STUB_DIR/moves")" = 'o/r#10 backlog' ] && [ "$(cat "$STUB_DIR/deletes")" = 'repos/o/r/issues/10/assignees' ]; echo $?)"

case="a stuck ticket goes back to backlog, never ready (optivem/claude-skills#1095)"
printf '{"ref":"o/r#10","title":"T10","assignees":["me"],"updated_at":"%s","labels":["Stuck"]}\n' "$old" > "$STUB_DIR/list"
printf '{"ref":"o/r#%s","title":"T%s","assignees":["me"],"updated_at":"%s","labels":["stuck"]}\n' 50 50 "$old" 51 51 "$old" > "$STUB_DIR/ready"
rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"
run
ok "in progress with a Done when: backlog" "$(has 'stale o/r#10 backlog - no running implement run holds it; it is stuck - T10')"
ok "nothing moved without --apply" "$([ ! -f "$STUB_DIR/moves" ]; echo $?)"
run --apply
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "in progress and stale ready both moved to backlog, the live run's not (got $(cat "$STUB_DIR/moves"))" "$([ "$(cat "$STUB_DIR/moves")" = "$(printf '%s\n' 'o/r#10 backlog' 'o/r#50 backlog')" ]; echo $?)"
ok "the ready one says so and is unassigned" "$([ "$(has 'moved o/r#50 backlog')" = 0 ] && [ "$(has 'unassigned o/r#50')" = 0 ]; echo $?)"
ok "the label is not removed" "$(! grep -q 'labels' "$STUB_DIR/deletes"; echo $?)"
: > "$STUB_DIR/list"; rm -f "$STUB_DIR/moves" "$STUB_DIR/deletes"; : > "$STUB_DIR/movefail"
run --apply
ok "a failed move: reported, exit 1 (got $rc)" "$([ "$rc" = 1 ] && has 'failed o/r#50 HTTP 500: move refused' >/dev/null; echo $?)"
ok "and it stays assigned, for the next run to retry" "$([ ! -f "$STUB_DIR/deletes" ]; echo $?)"
rm -f "$STUB_DIR/movefail" "$STUB_DIR/ready"

case="a ticket that waits for a person goes back to backlog, never ready (optivem/claude-skills#1103)"
printf '{"ref":"o/r#10","title":"T10","assignees":["me"],"updated_at":"%s","labels":["human"]}\n' "$old" > "$STUB_DIR/list"
run
ok "human: backlog" "$(has 'stale o/r#10 backlog - no running implement run holds it; it waits for a person - T10')"
printf '{"ref":"o/r#10","title":"T10","assignees":["me","sam"],"updated_at":"%s","labels":[]}\n' "$old" > "$STUB_DIR/list"
run
ok "also assigned to another person: backlog" "$(has 'stale o/r#10 backlog - no running implement run holds it; it is also assigned to sam - T10')"

case="a stalled gh call fails within the limit, never a silent hang (optivem/claude-skills#861)"
mkdir -p "$tmp/stall"; printf '#!/usr/bin/env bash\nexec sleep 30\n' > "$tmp/stall/gh"; chmod +x "$tmp/stall/gh"
line 3 '[]' "$old" > "$STUB_DIR/list"; rm -f "$STUB_DIR/moves"
t0="$(date +%s)"
out="$(PATH="$tmp/stall:$PATH" OPTIVEM_GH_TIMEOUT=2 timeout 20 bash "$scripts/in-progress.sh" -C "$tmp/clone" --tracking o/r --me me --apply 2>"$tmp/err" | tr -d '\r')"; rc=${PIPESTATUS[0]}
took=$(( $(date +%s) - t0 ))
ok "fails within the limit, not after the outer 20 s (rc $rc, ${took}s)" "$([ "$rc" -ne 0 ] && [ "$took" -lt 15 ]; echo $?)"
ok "names the repo and the call (got: $(cat "$tmp/err"))" "$(grep -q 'gh timed out after 2s (o/r): gh api repos/o/r/issues?state=open' "$tmp/err"; echo $?)"
ok "nothing returned or moved" "$([ -z "$out" ] && [ ! -s "$STUB_DIR/moves" ]; echo $?)"
case="a stalled Ready read stops the run, never skipped as empty (optivem/claude-skills#861)"
: > "$STUB_DIR/list"; rm -f "$STUB_DIR/moves"
cat > "$tmp/stall/gho.sh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"list ready"*) echo "optivem: gh timed out after 2s (o/r): gh api repos/o/r/issues" >&2; exit 124 ;; esac
exit 0
SH
OPTIVEM_GHO_SH="$tmp/stall/gho.sh" run --me me
ok "exits 124 (got $rc)" "$([ "$rc" -eq 124 ]; echo $?)"
ok "the timeout message is shown (got: $(cat "$tmp/err"))" "$(grep -q 'gh timed out after 2s (o/r)' "$tmp/err"; echo $?)"

echo "in-progress: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
