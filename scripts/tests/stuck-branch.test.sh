#!/usr/bin/env bash
# Tests for scripts/stuck-branch.sh (optivem/claude-skills#715): save pushes a stuck ticket's unpushed commits and
# uncommitted files to origin as stuck/<repo>-<N> without touching the working tree, resume replays it onto the
# clone as uncommitted changes (or reports a conflict and keeps the branch), drop deletes it, a refused push writes
# a patch. Local bare repos only, no network. Run: bash scripts/tests/stuck-branch.test.sh
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
sb="$root/scripts/stuck-branch.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name "Test" && git config --global user.email "test@example.com"
git config --global init.defaultBranch main && git config --global core.autocrlf false
pass=0; fail=0
eq() {  # $1 expected, $2 got, $3 what
  if [ "$1" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s: expected [%s], got [%s]\n' "$3" "$1" "$2"; fi
}
run() { out="$(bash "$sb" "$@" 2>"$tmp/err" | tr -d '\r')"; rc=$?; }

git init -q --bare "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/a" 2>/dev/null
c() { git -C "$tmp/a" "$@"; }
printf 'one\n' > "$tmp/a/f.txt"; printf 'x\n' > "$tmp/a/g.txt"
c add -A && c commit -qm base && c push -q origin main 2>/dev/null
ref="acme/tools#42"

run name "$ref"; eq "stuck/tools-42" "$out" "name"
run save -C "$tmp/a" "$ref" --paths "f.txt"; eq "0 none" "$rc $out" "nothing to save"
run save -C "$tmp/a" "bad"; eq 2 "$rc" "bad ref is a usage error"

# One unpushed commit of the ticket, plus an uncommitted change and a new file.
printf 'one\ntwo\n' > "$tmp/a/f.txt"; c commit -qam "Add two (acme/tools#42)" --author "Ann <ann@example.com>"
own="$(c rev-parse HEAD)"
printf 'x\ny\n' > "$tmp/a/g.txt"; printf 'new\n' > "$tmp/a/h.txt"
before="$(c status --porcelain | tr -d '\r')"
run save -C "$tmp/a" "$ref" --commit "$own" --paths "g.txt h.txt"
eq 0 "$rc" "save exit"
eq "branch stuck/tools-42" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)" "save prints the branch"
grep -q '^apply .*resume -C <clone> acme/tools#42' <<<"$out"; eq 0 $? "save prints how to apply it"
eq "$before" "$(c status --porcelain | tr -d '\r')" "save leaves the working tree alone"
eq "$own" "$(c rev-parse HEAD)" "save leaves HEAD alone"
eq "stuck/tools-42" "$(git -C "$tmp/origin.git" branch --list 'stuck/*' | tr -d ' *\r')" "branch pushed to origin"
eq "Ann <ann@example.com>|Add two (acme/tools#42)" \
  "$(git -C "$tmp/origin.git" log -1 --format='%an <%ae>|%s' stuck/tools-42~1)" "commit keeps author and message"
eq "y" "$(git -C "$tmp/origin.git" show stuck/tools-42:g.txt | sed -n 2p)" "uncommitted change saved"
eq "new" "$(git -C "$tmp/origin.git" show stuck/tools-42:h.txt)" "new file saved"

# Resume in a fresh clone of main, after main moved on in another file.
git clone -q "$tmp/origin.git" "$tmp/b" 2>/dev/null
b() { git -C "$tmp/b" "$@"; }
printf 'z\n' > "$tmp/b/k.txt"; b add k.txt && b commit -qm other && b push -q origin main 2>/dev/null
run resume -C "$tmp/b" "$ref"
eq 0 "$rc" "resume exit"
eq "applied stuck/tools-42 f.txt g.txt h.txt" "$out" "resume lists the files"
eq "one two" "$(tr '\n' ' ' < "$tmp/b/f.txt" | sed 's/ $//')" "resume applied the commit"
eq "new" "$(cat "$tmp/b/h.txt")" "resume applied the new file"
eq "$(git -C "$tmp/origin.git" rev-parse main)" "$(b rev-parse HEAD)" "resume makes no commit"

# A conflicting main: nothing applied, branch kept.
git clone -q "$tmp/origin.git" "$tmp/d" 2>/dev/null
d() { git -C "$tmp/d" "$@"; }
printf 'one\nTWO\n' > "$tmp/d/f.txt"; d commit -qam clash
run resume -C "$tmp/d" "$ref"
eq "6 conflict stuck/tools-42 f.txt g.txt h.txt" "$rc $out" "resume conflict"
eq "" "$(d status --porcelain | tr -d '\r')" "conflict applies nothing"
git -C "$tmp/origin.git" rev-parse -q --verify stuck/tools-42 >/dev/null; eq 0 $? "conflict keeps the branch"
# A local change to a file the branch touches is a conflict too.
d reset -q --hard origin/main; printf 'local\n' >> "$tmp/d/g.txt"
run resume -C "$tmp/d" "$ref"; eq 6 "$rc" "local change in a touched file"

# A commit that does not replay onto origin/main.
printf 'ONE\n' > "$tmp/a/f.txt"; c commit -qam "Clash (acme/tools#43)"
bad="$(c rev-parse HEAD)"
git -C "$tmp/d" checkout -q -- g.txt; printf 'other\n' > "$tmp/d/f.txt"; d commit -qam "main edit"; d push -q origin HEAD:main 2>/dev/null
c fetch -q origin
run save -C "$tmp/a" "acme/tools#43" --commit "$bad"
eq "6 conflict $bad" "$rc $out" "save conflict"

# Refused push: a patch file instead.
git -C "$tmp/origin.git" config receive.denyCurrentBranch refuse
printf '#!/bin/sh\nexit 1\n' > "$tmp/origin.git/hooks/pre-receive"; chmod +x "$tmp/origin.git/hooks/pre-receive"
c reset -q --hard "$own"; printf 'x\ny\n' > "$tmp/a/g.txt"
run save -C "$tmp/a" "acme/tools#44" --paths "g.txt" --patch-dir "$tmp/patches"
eq "3 patch $tmp/patches/tools-44.patch" "$rc $out" "refused push writes a patch"
grep -q '^+y$' "$tmp/patches/tools-44.patch"; eq 0 $? "patch holds the uncommitted change"
rm -f "$tmp/origin.git/hooks/pre-receive"

run drop -C "$tmp/b" "$ref"; eq "0 dropped stuck/tools-42" "$rc $out" "drop"
run drop -C "$tmp/b" "$ref"; eq "0 none" "$rc $out" "drop again"
run resume -C "$tmp/b" "acme/tools#99"; eq "0 none" "$rc $out" "resume with no branch"

echo "stuck-branch.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
