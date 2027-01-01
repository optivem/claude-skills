#!/usr/bin/env bash
# Tests for scripts/stuck-branch.sh (optivem/claude-skills#715): save pushes a stuck ticket's unpushed commits and
# uncommitted files to origin as stuck/<repo>-<N> without touching the working tree, resume replays it onto the
# clone as uncommitted changes (or reports a conflict and keeps the branch), drop deletes it, a refused push prints
# git's reason and writes a patch split into comments, which resume applies from the ticket's comments
# (optivem/claude-skills#1057). Local bare repos and a stub gh, no network. Run: bash scripts/tests/stuck-branch.test.sh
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
# A stub gh: the comments of issue <n> are $GH_COMMENTS/<n>.json (no file: no comments); a file `fail` there: gh fails.
mkdir -p "$tmp/bin" "$tmp/comments" "$tmp/failing" && : > "$tmp/failing/fail"
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ ! -e "$GH_COMMENTS/fail" ] || { echo "HTTP 502" >&2; exit 1; }
path="" expr=""
while [ $# -gt 0 ]; do
  case "$1" in repos/*/comments) path="${1%/comments}" ;; --jq) expr="$2"; shift ;; esac
  shift
done
f="$GH_COMMENTS/${path##*/}.json"
[ ! -f "$f" ] || jq -c "$expr" "$f"
EOF
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" GH_COMMENTS="$tmp/comments"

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

# Refused push: git's reason, and the patch as comment files (optivem/claude-skills#1057).
printf '#!/bin/sh\necho "trunk only (no branches besides the default) https://x-access-token:SECRET123@github.com/acme/tools"\nexit 1\n' \
  > "$tmp/origin.git/hooks/pre-receive"; chmod +x "$tmp/origin.git/hooks/pre-receive"
c reset -q --hard "$own"; printf 'x\ny\n' > "$tmp/a/g.txt"
run save -C "$tmp/a" "acme/tools#44" --paths "g.txt" --patch-dir "$tmp/patches"
eq "3 patch $tmp/patches/tools-44.part-001.md" "$rc $(head -n1 <<<"$out")" "refused push writes a patch"
grep -q 'trunk only (no branches besides the default)' "$tmp/err"; eq 0 $? "a refused push prints git's reason"
grep -q 'SECRET123' "$tmp/err"; eq 1 $? "the reason holds no credential"
grep -q '^+y$' "$tmp/patches/tools-44.part-001.md"; eq 0 $? "patch holds the uncommitted change"

# A large patch: parts that fit a comment. Its content has a code fence and a CRLF line.
fresh() { git clone -q "$tmp/origin.git" "$tmp/$1" 2>/dev/null; }
fresh big
{ printf '```\n'; for ((i = 0; i < 3000; i++)); do printf 'line %s of a large file that no comment holds alone\n' "$i"; done
  printf 'crlf\r\n````\n'; } > "$tmp/big/big.txt"
printf 'x\nchanged\n' > "$tmp/big/g.txt"
run save -C "$tmp/big" "acme/tools#45" --paths "big.txt g.txt" --patch-dir "$tmp/patches"
parts=(); while read -r word file; do [ "$word" != patch ] || parts+=("$file"); done <<<"$out"
eq "3 yes" "$rc $([ ${#parts[@]} -ge 3 ] && echo yes)" "a large patch is split"
over=0; for f in "${parts[@]}"; do [ "$(wc -c < "$f")" -le 65536 ] || over=$((over + 1)); done
eq 0 "$over" "every part fits a comment"

# comments <n> <association> <jq filter for the body> <file>...: the ticket's comments.
comments() {
  local n="$1" a="$2" filter="$3" f; shift 3
  # through base64: jq on Windows reads a file's CRLF as LF
  for f in "$@"; do base64 -w0 "$f" | jq -R --arg a "$a" "{user:{login:\"u\"},author_association:\$a,body:(@base64d | $filter)}"; done \
    | jq -s . > "$tmp/comments/$n.json"
}
untouched() { eq "" "$(git -C "$tmp/$1" status --porcelain | tr -d '\r')" "$2: nothing applied"; }
fresh r1
comments 45 NONE . "${parts[@]}"
run resume -C "$tmp/r1" "acme/tools#45"; eq "0 none" "$rc $out" "an outside account's patch is never taken"
untouched r1 "outside account"
comments 45 MEMBER . "${parts[@]:1}"
run resume -C "$tmp/r1" "acme/tools#45"; eq 1 "$rc" "a missing part fails"
grep -q 'missing' "$tmp/err"; eq 0 $? "the failure names the missing part"
untouched r1 "missing part"
comments 45 MEMBER 'gsub("line 7 of"; "line 7 OF")' "${parts[@]}"
run resume -C "$tmp/r1" "acme/tools#45"; eq 1 "$rc" "a changed part fails"
untouched r1 "changed part"
comments 45 MEMBER . "${parts[@]}"
run resume -C "$tmp/r1" "acme/tools#45"
eq "0 applied patch big.txt g.txt" "$rc $out" "resume from the comments"
cmp -s "$tmp/big/big.txt" "$tmp/r1/big.txt"; eq 0 $? "resume gives the saved file, byte for byte"
eq "x changed" "$(tr '\n' ' ' < "$tmp/r1/g.txt" | sed 's/ $//')" "resume applied the change"
eq "$(git -C "$tmp/origin.git" rev-parse main)" "$(git -C "$tmp/r1" rev-parse HEAD)" "resume from comments makes no commit"
fresh r2; printf 'local\n' >> "$tmp/r2/g.txt"
run resume -C "$tmp/r2" "acme/tools#45"; eq "6 conflict patch big.txt g.txt" "$rc $out" "comment patch conflict"
# A comment pasted in the browser has CRLF line ends.
fresh r3; comments 44 OWNER 'gsub("\n"; "\r\n")' "$tmp/patches/tools-44.part-001.md"
run resume -C "$tmp/r3" "acme/tools#44"; eq "0 applied patch g.txt" "$rc $out" "a part with CRLF line ends"
# A patch that writes into .git or outside the clone is refused, whatever its id says.
fresh r4; base="$(git -C "$tmp/r4" rev-parse HEAD)"
for bad in .git/hooks/evil ../evil sub/.GIT/evil; do
  printf 'diff --git a/%s b/%s\nnew file mode 100755\n--- /dev/null\n+++ b/%s\n@@ -0,0 +1 @@\n+evil\n' "$bad" "$bad" "$bad" > "$tmp/bad.diff"
  { printf 'optivem-stuck-patch %s part 1/1 of acme/tools#46\nbase %s tree %s\n\n```diff\n' \
      "$(git -C "$tmp/r4" hash-object --no-filters "$tmp/bad.diff")" "$base" "$base"; cat "$tmp/bad.diff"; printf '```\n'; } > "$tmp/bad.md"
  comments 46 MEMBER . "$tmp/bad.md"
  run resume -C "$tmp/r4" "acme/tools#46"; eq 1 "$rc" "a patch writing $bad is refused"
  eq no "$([ -e "$tmp/r4/$bad" ] && echo yes || echo no)" "$bad is not written"
done
untouched r4 "refused paths"
GH_COMMENTS="$tmp/failing" run resume -C "$tmp/r4" "acme/tools#47"; eq 1 "$rc" "comments that can't be read fail, never none"
rm -f "$tmp/origin.git/hooks/pre-receive"

run drop -C "$tmp/b" "$ref"; eq "0 dropped stuck/tools-42" "$rc $out" "drop"
run drop -C "$tmp/b" "$ref"; eq "0 none" "$rc $out" "drop again"
run resume -C "$tmp/b" "acme/tools#99"; eq "0 none" "$rc $out" "resume with no branch"

# drop-commit: a stuck ticket's unpushed commit and its revert leave the history, the files stay (optivem/claude-skills#1002).
git clone -q "$tmp/origin.git" "$tmp/e" 2>/dev/null
e() { git -C "$tmp/e" "$@"; }
add() { printf '%s\n' "$2" > "$tmp/e/$1"; e add "$1"; e commit -qm "$3"; }
dc() { run drop-commit -C "$tmp/e" "acme/tools#50" "$@"; }
dc; eq "0 none" "$rc $out" "drop-commit with nothing unpushed"
add s.txt stuck "Stuck work (acme/tools#50)"; stuck="$(e rev-parse HEAD)"
add o.txt other "Other session's work"
dc; eq 4 "$rc" "drop-commit without a revert is refused"
grep -q 'revert' "$tmp/err"; eq 0 $? "the refusal says to revert first"
e revert --no-edit "$stuck" >/dev/null
add p.txt more "Good work (acme/tools#500)"
head="$(e rev-parse HEAD)"; tree="$(e rev-parse 'HEAD^{tree}')"
echo "implement run OTHER" > "$tmp/e/.git/optivem-push-hold"
dc --who "implement run R"; eq "4 $head" "$rc $(e rev-parse HEAD)" "refused while another run holds the clone"
dc; eq 4 "$rc" "refused on a held clone without --who"
echo "implement run R" > "$tmp/e/.git/optivem-push-hold"
printf 'local\n' > "$tmp/e/s.txt"
dc --who "implement run R"; eq "4 $head local" "$rc $(e rev-parse HEAD) $(cat "$tmp/e/s.txt")" "refused with an uncommitted change in a file it covers"
rm "$tmp/e/s.txt"; printf 'wip\n' >> "$tmp/e/o.txt"; before="$(e status --porcelain | tr -d '\r')"
dc --who "implement run R"
eq 0 "$rc" "drop-commit exit"
eq 2 "$(grep -c '^dropped ' <<<"$out")" "drop-commit names the commit and its revert"
eq "Good work (acme/tools#500)|Other session's work|" "$(e log --format=%s '@{u}..HEAD' | tr -d '\r' | tr '\n' '|')" "the other commits stay"
eq "$tree" "$(e rev-parse 'HEAD^{tree}')" "the end tree is identical"
eq "$before wip" "$(e status --porcelain | tr -d '\r') $(tail -n1 "$tmp/e/o.txt")" "the working tree is untouched"
backup="$(sed -n 's/^backup //p' <<<"$out")"
eq "$head" "$(e rev-parse "$backup")" "the backup ref named in the output holds the old HEAD"
# A replay that conflicts leaves HEAD where it was.
e checkout -q -- o.txt; rm "$tmp/e/.git/optivem-push-hold"
add c.txt one "Stuck (acme/tools#51)"; c1="$(e rev-parse HEAD)"
add c.txt two "Builds on it"
e rm -q c.txt; e commit -qm "Undo (acme/tools#51)"
head="$(e rev-parse HEAD)"
run drop-commit -C "$tmp/e" "acme/tools#51"
eq "6 conflict $head" "$rc $(cut -d' ' -f1 <<<"$out") $(e rev-parse HEAD)" "a conflicting replay is refused"

# A git that can't list a commit's files, and a hold file that can't be read: both fail, never "nothing to check".
mkdir -p "$tmp/badgit" "$tmp/badhead"
printf '#!/bin/sh\ncase "$*" in *diff-tree*) exit 128 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$tmp/badgit/git"
printf '#!/bin/sh\ncase "$*" in *optivem-push-hold) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v head)" > "$tmp/badhead/head"
chmod +x "$tmp/badgit/git" "$tmp/badhead/head"
stuck_and_revert() {
  git clone -q "$tmp/origin.git" "$tmp/$1" 2>/dev/null
  printf 'stuck\n' > "$tmp/$1/s.txt"; git -C "$tmp/$1" add s.txt; git -C "$tmp/$1" commit -qm "Stuck work (acme/tools#60)"
  git -C "$tmp/$1" revert --no-edit HEAD >/dev/null
}
stuck_and_revert e3; head="$(git -C "$tmp/e3" rev-parse HEAD)"
PATH="$tmp/badgit:$PATH" run drop-commit -C "$tmp/e3" "acme/tools#60"
eq "1 $head" "$rc $(git -C "$tmp/e3" rev-parse HEAD)" "a failed diff-tree stops the drop"
stuck_and_revert e4; head="$(git -C "$tmp/e4" rev-parse HEAD)"
echo "implement run OTHER" > "$tmp/e4/.git/optivem-push-hold"
PATH="$tmp/badhead:$PATH" run drop-commit -C "$tmp/e4" "acme/tools#60"
eq "1 $head" "$rc $(git -C "$tmp/e4" rev-parse HEAD)" "an unreadable hold file stops the drop"

# Only a commit whose subject names the ticket alone is its commit (optivem/claude-skills#1002).
git clone -q "$tmp/origin.git" "$tmp/e2" 2>/dev/null
e() { git -C "$tmp/e2" "$@"; }
add() { printf '%s\n' "$2" > "$tmp/e2/$1"; e add "$1"; e commit -qm "$3"; }
dc() { run drop-commit -C "$tmp/e2" "acme/tools#60" "$@"; }
add m.txt mention "$(printf 'Other fix (acme/tools#61)\n\nUnblocks acme/tools#60')"
head="$(e rev-parse HEAD)"
dc; eq "0 none $head" "$rc $out $(e rev-parse HEAD)" "a commit naming the ref only in its body is left alone"
add s.txt stuck "Stuck work (acme/tools#60)"; stuck="$(e rev-parse HEAD)"
add u.txt two "Fix X (acme/tools#7), unblocks acme/tools#60"; multi="$(e rev-parse --short HEAD)"
e revert --no-edit "$stuck" >/dev/null; head="$(e rev-parse HEAD)"
dc; eq "4 $head" "$rc $(e rev-parse HEAD)" "a commit of several tickets refuses the drop"
grep -q "$multi Fix X.*other tickets.*never dropped" "$tmp/err"; eq 0 $? "the refusal names the commit and why"
# A revert with a subject of its own is the ticket's only when it is exact; a replayed commit is unchanged byte for byte.
e reset -q --hard HEAD~3
add s.txt stuck "Stuck work (acme/tools#60)"; stuck="$(e rev-parse HEAD)"
printf 'kept\n' > "$tmp/e2/k2.txt"; e add k2.txt
kept="$(printf 'Kept (acme/tools#62)\n\nbody  \n\n\n' | GIT_AUTHOR_NAME="Ann" GIT_AUTHOR_EMAIL="ann@example.com" \
  GIT_AUTHOR_DATE="@1700000000 -0330" e commit-tree "$(e write-tree)" -p HEAD)"
e reset -q --hard "$kept"
raw() { e cat-file commit "$1" | sed -E '1,/^$/{/^(tree|parent|committer) /d}'; }
raw "$kept" > "$tmp/raw-before"
e revert --no-commit "$stuck" && e commit -qm "$(printf 'Take it back\n\nThis reverts commit %s.' "$stuck")"
dc; eq "0 2" "$rc $(grep -c '^dropped ' <<<"$out")" "an exact revert with a subject of its own is dropped with its commit"
raw HEAD > "$tmp/raw-after"
cmp -s "$tmp/raw-before" "$tmp/raw-after"; eq 0 $? "the replayed commit keeps message, author and date byte for byte"
# A commit that claims to revert it but changes more is not an exact revert.
add s.txt stuck "Stuck work (acme/tools#60)"; stuck="$(e rev-parse HEAD)"
e revert --no-commit "$stuck"; add x.txt extra "$(printf 'Take it back\n\nThis reverts commit %s.' "$stuck")"
dc; eq "0 dropped Stuck work (acme/tools#60)|Take it back" "$rc $(grep "^dropped " <<<"$out" | cut -d" " -f1,3-)|$(e log -1 --format=%s)" "a revert that is not exact is not the ticket's: it stays"

echo "stuck-branch.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
