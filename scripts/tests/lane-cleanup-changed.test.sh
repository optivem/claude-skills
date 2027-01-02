#!/usr/bin/env bash
# Tests for lane-cleanup.sh's group of commits that are on the trunk in a changed form (optivem/claude-skills#1104), a
# file of its own so that lane-cleanup.test.sh stays within run.sh's time limit. Everything lives in one mktemp folder;
# gh is a stub whose `api` fails. Run: bash scripts/tests/lane-cleanup-changed.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; tmp="$(cd "$tmp" && pwd -P)"; trap 'rm -rf "$tmp"' EXIT
. "$scripts/tests/gh-optivem-stub.sh"; gh_optivem_stub "$tmp/bin"; mv "$tmp/bin/gh" "$tmp/bin/gh-optivem"
printf '#!/usr/bin/env bash\n[ "${1:-}" != api ] || exit 1\nexec "%s" "$@"\n' "$tmp/bin/gh-optivem" >"$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1
export OPTIVEM_SCRATCH_ROOT="$tmp/chg" CLAUDE_CONFIG_DIR="$tmp/cfg"
export GIT_AUTHOR_NAME="Ana Test" GIT_AUTHOR_EMAIL=ana@test GIT_COMMITTER_NAME="Ana Test" GIT_COMMITTER_EMAIL=ana@test
unset CLAUDE_CODE_SESSION_ID LOCALAPPDATA
mkdir -p "$HOME" "$tmp/cfg/projects/p" "$tmp/cfg/sessions" "$tmp/o"
# s/1 is the scratchpad of an ended session
printf '{"scratchpadDirectory":"%s"}\n' "$tmp/chg/s/1/scratchpad" >"$tmp/cfg/projects/p/ended1.jsonl"
touch -d '3 days ago' "$tmp/cfg/projects/p/ended1.jsonl"
pass=0; fail=0; out=""
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "$out"; fi; }
has() { ok "$1" "$(grep -qE -- "$2" <<<"$out"; echo $?)"; }
# $1 = a clone path suffix: its block of the report
block() { awk -v c="$1" '/^(clone|branch|clones)/ { on = ($1 == "clone" && substr($2, length($2) - length(c) + 1) == c) } on' <<<"$out"; }
says() { ok "$1" "$(block "$2" | grep -qE -- "$3"; echo $?)"; }
lc() { out="$(bash "$scripts/lane-cleanup.sh" "$@" 2>&1)"; rc=$?; }
commit() { git -C "$1" add -A && git -C "$1" commit -qm "$2"; }

# a commit on the trunk in a changed form (optivem/claude-skills#1104): same title is no proof, so never without a yes
git init -q --bare -b main "$tmp/o/chg.git"; git init -q -b main "$tmp/chgmain"; c="$tmp/chgmain"
git -C "$c" config core.autocrlf false; seq 1 30 >"$c/a.txt"; commit "$c" start
git -C "$c" remote add origin "$tmp/o/chg.git"; git -C "$c" push -q -u origin main
pads="$tmp/chg/s/1/scratchpad"; mkdir -p "$pads"
cl() { git clone -q "$c" "$pads/$1"; git -C "$pads/$1" remote set-url origin "$tmp/o/chg.git"; git -C "$pads/$1" config core.autocrlf false; }
# an author date in the past, so a new trunk commit never shares it by chance
was() { GIT_AUTHOR_DATE="$(($(date +%s) - 5000)) +0000" "$@"; }
line() { sed -i.bak "s/^$1\$/$2/" "$3/a.txt"; rm "$3/a.txt.bak"; }
for n in resolved later titled never followup undone dirtied recorded; do [ "$n" = recorded ] || cl "$n"; done
bash "$scripts/lane-clone.sh" make -C "$c" --dir "$pads" --run o/chg#1 --lane 1 >/dev/null 2>&1
rec="$pads/chg-1"
line 2 lane "$pads/resolved"; was commit "$pads/resolved" "Resolved (o/shop#31)"
printf 'one\ntwo\n' >"$pads/later/later.txt"; was commit "$pads/later" "Later (o/shop#32)"
echo mine >"$pads/titled/titled.txt"; was commit "$pads/titled" "Titled (o/shop#33)"
echo mine >"$pads/never/never.txt"; was commit "$pads/never" "Never (o/shop#34)"
echo first >"$pads/followup/follow.txt"; was commit "$pads/followup" "Follow (o/shop#35)"; first="$(git -C "$pads/followup" rev-parse HEAD)"
echo second >>"$pads/followup/follow.txt"; commit "$pads/followup" "Follow (o/shop#35)"
echo mine >"$pads/undone/undone.txt"; was commit "$pads/undone" "Undone (o/shop#36)"
echo mine >"$pads/dirtied/dirtied.txt"; was commit "$pads/dirtied" "Dirtied (o/shop#37)"; echo scrap >"$pads/dirtied/scrap.txt"
line 9 recorded "$rec"; commit "$rec" "Recorded (o/shop#38)"
line 2 trunk "$c"; line 9 trunk9 "$c"; commit "$c" "Trunk moves on"
git -C "$c" fetch -q "$pads/resolved" HEAD; git -C "$c" cherry-pick FETCH_HEAD >/dev/null 2>&1
sed -i.bak '/^<<<<<<< /,/^>>>>>>> /c\both' "$c/a.txt"; rm "$c/a.txt.bak"; git -C "$c" add a.txt; GIT_EDITOR=true git -C "$c" cherry-pick --continue >/dev/null
# picked with a change, and its lines changed again later
git -C "$c" fetch -q "$pads/later" HEAD; git -C "$c" cherry-pick -n FETCH_HEAD >/dev/null; echo three >>"$c/later.txt"
git -C "$c" add -A; git -C "$c" commit -qC FETCH_HEAD; printf 'changed\n' >"$c/later.txt"; commit "$c" "Lines changed later"
echo other >"$c/other-titled.txt"; commit "$c" "Titled (o/shop#33)"
git -C "$c" fetch -q "$pads/followup" "$first"; git -C "$c" cherry-pick FETCH_HEAD >/dev/null
echo other >"$c/other-undone.txt"; commit "$c" "Undone (o/shop#36)"; git -C "$c" revert --no-edit HEAD >/dev/null
echo other >"$c/other-dirtied.txt"; commit "$c" "Dirtied (o/shop#37)"
bash "$scripts/lane-clone.sh" pick --resolve -C "$c" "$rec" "$(git -C "$rec" rev-parse HEAD)" >/dev/null 2>&1
sed -i.bak '/^<<<<<<< /,/^>>>>>>> /c\joined' "$c/a.txt"; rm "$c/a.txt.bak"; git -C "$c" add a.txt
bash "$scripts/lane-clone.sh" pick --continue -C "$c" >/dev/null 2>&1
git -C "$c" push -q
# `pick` writes a heartbeat: age it after the picks
sed -i 's/^heartbeat\t.*/heartbeat\t1000/' "$rec/.git/optivem-lane"
sha_of() { git -C "$c" log --format='%h %s' | grep -F " $1" | tail -n 1 | cut -d ' ' -f 1; }

lc run -C "$c"
ok "changed: run exit 0" "$rc"
has "changed: the counts" '^clones: 8 found, 1 deleted, 3 on main in a changed form, 4 doubtful, 0 of a running session$'
ok "changed: a recorded pick is proof, so it is deleted" "$([ ! -e "$rec" ]; echo $?)"
says "changed: a resolved conflict, its counterpart named" /resolved "as $(sha_of 'Resolved (o/shop#31)') \(same title and author date\): Resolved"
says "changed: lines changed later" /later "as $(sha_of 'Later (o/shop#32)') \(same title and author date\)"
says "changed: the same title only" /titled "as $(sha_of 'Titled (o/shop#33)') \(same title only\)"
for n in resolved later titled; do
  says "changed: $n is in the group" "/$n" 'kept: its commits are on main in a changed form'
  ok "changed: $n is never deleted without a yes" "$([ -d "$pads/$n/.git" ]; echo $?)"
  ok "changed: $n is short" "$(! block "/$n" | grep -qE 'missing on|session:'; echo $?)"
done
for n in never followup undone; do
  says "changed: $n is doubtful" "/$n" 'no counterpart on main'
  says "changed: $n is kept as unsaved" "/$n" 'kept: possibly unsaved work'
done
says "changed: uncommitted files beside a match keep it doubtful" /dirtied 'kept: possibly unsaved work'
says "changed: and the match is still named" /dirtied 'on main as [0-9a-f]+ \(same title only\)'
# The clones come in the order the file system lists them.
for n in later resolved titled; do has "changed: the one command for the group names $n" "^to delete the changed-form group.*--changed-ok .*/$n\"( |\$)"; done
has "changed: and nothing else" '^to delete the changed-form group.*--changed-ok( "[^"]+"){3}$'
lc run -C "$c"; says "changed: remembered, still in the group" /titled 'remembered: '
has "changed: remembered ones are counted in the group" ' 3 on main in a changed form, 4 doubtful'
lc delete -C "$c" --changed-ok "$pads/never" "$pads/dirtied" "$pads/titled" "$pads/resolved"
ok "changed: yes for the group: exit 3, only its clones go" "$([ "$rc" -eq 3 ] && [ ! -e "$pads/titled" ] && [ ! -e "$pads/resolved" ] && [ -d "$pads/never/.git" ] && [ -d "$pads/dirtied/.git" ] && [ -d "$pads/later/.git" ]; echo $?)"
has "changed: says why one stays" 'kept: it is not only commits on main in a changed form'
lc delete -C "$c" --changed-ok "$pads/later"; ok "changed: exit 0" "$([ "$rc" -eq 0 ] && [ ! -e "$pads/later" ]; echo $?)"

echo "lane-cleanup-changed: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
