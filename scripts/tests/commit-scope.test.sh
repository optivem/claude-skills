#!/usr/bin/env bash
# Tests for scripts/commit-scope.sh, fed through guard-shell.sh as the hook runs it (optivem/claude-skills#974): a
# commit whose files do not overlap the `Touches:` line of the ticket it names is stopped. gh is a stub.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/guard-shell.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; export CLAUDE_CONFIG_DIR="$tmp"
mkdir -p "$tmp/bin" "$tmp/body"
# The body of o/r#N is the file body/N; no file: the read fails.
cat > "$tmp/bin/gh" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$tmp/gh.log"
[ ! -f "$tmp/limit" ] || { echo "gh: API rate limit exceeded (HTTP 403)" >&2; exit 1; }
n="\${2##*/}"
cat "$tmp/body/\$n" 2>/dev/null || { echo "HTTP 404" >&2; exit 1; }
STUB
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
printf 'Why.\r\n\r\nTouches: scripts/a.sh, scripts/tests/, docs/*.md (build unit: plugin)\r\n' > "$tmp/body/1"
printf '**Touches**: `skills/x/SKILL.md`\n' > "$tmp/body/2"
printf 'No such line.\n' > "$tmp/body/3"
git init -q "$tmp/r"; git -C "$tmp/r" remote add origin https://github.com/o/r.git
pass=0; fail=0 out="" rc=0

run() {  # $1 command, $2 tool name
  out="$(jq -n --arg c "$1" --arg t "${2:-Bash}" --arg d "$tmp/r" '{tool_name:$t,cwd:$d,tool_input:{command:$c}}' | bash "$hook" 2>&1)"; rc=$?
}
ok() { pass=$((pass + 1)); }
ko() { fail=$((fail + 1)); printf 'FAIL: %s (exit %s): %s\n' "$1" "$rc" "$out"; }
allow() { run "$@"; if [ "$rc" = 0 ] && [ -z "$out" ]; then ok; else ko "expected a silent allow of: $1"; fi; }
block() { run "$@"; if [ "$rc" = 2 ]; then ok; else ko "expected a block of: $1"; fi; }
note() { run "${@:2}"; if [ "$rc" = 0 ] && [[ "$out" == *systemMessage*"$1"* ]]; then ok; else ko "expected an allow noting '$1' of: $2"; fi; }
c="gh optivem commit --yes --repo $tmp/r --paths"

# Overlap: a file, a directory, a glob, a directory committed around a named file.
allow "$c \"scripts/a.sh other\" \"Fix (o/r#1)\""
allow "$c \"scripts/tests/b.test.sh\" \"Fix (o/r#1)\""
allow "$c \"docs/settings.md\" \"Fix (o/r#1)\""
allow "$c \"skills/x\" \"Fix (o/r#2)\""
# No overlap: stopped, with both lists and the way on.
block "$c \"skills/x/SKILL.md y.txt\" \"Fix (o/r#1)\""
if [[ "$out" == *"skills/x/SKILL.md y.txt"* && "$out" == *"scripts/a.sh scripts/tests docs/*.md"* && "$out" == *o/r#1* && "$out" == *"Touches:"* ]]; then ok; else ko "the refusal shows both lists"; fi
block "cd x && $c scripts/a.sh 'Fix (o/r#2)'"
block "$c scripts/a.sh \"\$(cat <<'M'
Fix \"quoted\" thing (o/r#2)

Co-Authored-By: x
M
)\""
block "gh optivem commit --yes --repo $tmp/r --paths=scripts/a.sh --no-push \"Fix (o/r#2)\"" PowerShell
block "my-commit --yes --repo $tmp/r --paths scripts/a.sh \"Fix (o/r#2)\""
# Several tickets: any overlap, or a ticket without a Touches line, lets it through.
allow "$c scripts/a.sh \"Fix (o/r#2, o/r#1)\""
allow "$c scripts/a.sh \"Fix (o/r#3)\""
block "$c scripts/z \"Fix (o/r#1, o/r#2)\""
# No read at all: no ticket named, the docs-row and version-bump commits, a command that commits nothing.
rm -f "$tmp/gh.log"
allow "$c y.txt \"Fix\""
allow "$c \"LAYOUT.md README.md .claude-plugin/plugin.json\" \"Docs: Layout rows (o/r#2)\""
allow "$c scripts/a.sh \"Acceptance test: it works (o/r#2)\""
allow "bash stuck-branch.sh save -C r o/r#2 --paths \"y.txt\""
allow "echo 'gh optivem commit --paths y \"o/r#2\"'"
allow "cat > f <<'M'
$c y.txt \"Fix (o/r#2)\"
M"
if [ ! -e "$tmp/gh.log" ]; then ok; else ko "no gh call expected: $(cat "$tmp/gh.log")"; fi
# What can't be checked is allowed with a note, never silently.
note "o/r#9" "$c y.txt \"Fix (o/r#9)\""
note "o/other#2" "$c y.txt \"Fix (o/other#2)\""
note 'FILES' "$c \"\$FILES\" \"Fix (o/r#2)\""
# Without --paths the changed tracked files are the ones compared.
git -C "$tmp/r" config user.email t@t; git -C "$tmp/r" config user.name t
: > "$tmp/r/y.txt"; git -C "$tmp/r" add y.txt; git -C "$tmp/r" commit -qm init; echo 1 > "$tmp/r/y.txt"
block "gh optivem commit --yes --all \"Fix (o/r#2)\""

git -C "$tmp/r" checkout -q y.txt

# A substitution or variable in --paths, quoted or not, and braces: noted, never silent.
note 'substitution' "$c \$(git diff --name-only) \"Fix (o/r#2)\""
note 'substitution' "$c \"\$(cat list)\" \"Fix (o/r#2)\""
note 'substitution' "$c \`cat list\` \"Fix (o/r#2)\""
note 'braces' "$c scripts/{a,b}.sh \"Fix (o/r#2)\""
block "x=\$($c y.txt \"Fix (o/r#2)\")"
# `**/` matches no directory too.
printf 'Touches: src/**/*.md\n' > "$tmp/body/4"
allow "$c src/a.md \"Fix (o/r#4)\""
allow "$c src/x/y/a.md \"Fix (o/r#4)\""
block "$c src/a.txt \"Fix (o/r#4)\""
# Another repo's or an unreadable ref: this repo's refs still judge; then the first line decides.
block "$c y.txt \"Fix (o/r#2)

See o/other#5 and o/r#9\""
block "$c y.txt \"\$(cat <<'M'
Fix (o/r#2)

See o/other#5
M
)\""
allow "$c skills/x/SKILL.md \"Fix (o/other#5, o/r#2)\""
note "o/other#5" "$c y.txt \"Fix (o/r#2, o/other#5)\""
note "o/r#9" "$c y.txt \"Fix (o/r#9)

After o/r#2\""
# Docs commits pass; the refusal says what to do with another small edit.
allow "$c \"CONTRIBUTING.md README.md\" \"Docs (o/r#2)\""
block "$c y.txt \"Fix (o/r#2)\""
if [[ "$out" == *"add the file to the ticket's Touches line"* ]]; then ok; else ko "the refusal names the Touches line way"; fi
# `.` and a glob stand for the changed files they match; a rename counts under both names.
mkdir -p "$tmp/r/scripts" "$tmp/r/other"
: > "$tmp/r/scripts/a.sh"; : > "$tmp/r/scripts/b.sh"; echo keep > "$tmp/r/other/old.txt"
git -C "$tmp/r" add -A; git -C "$tmp/r" commit -qm files
echo 1 > "$tmp/r/scripts/a.sh"
allow "$c . \"Fix (o/r#1)\""
allow "$c scripts/*.sh \"Fix (o/r#1)\""
allow "$c \"*.sh\" \"Fix (o/r#1)\""
block "$c . \"Fix (o/r#2)\""
note "matches no changed file" "$c nothing/* \"Fix (o/r#2)\""
git -C "$tmp/r" checkout -q scripts/a.sh
printf 'Touches: other/old.txt\n' > "$tmp/body/5"
git -C "$tmp/r" mv other/old.txt other/new.txt
allow "gh optivem commit --yes --all \"Fix (o/r#5)\""

# A failed awk or git call: noted, never silent.
real_awk="$(command -v awk)"; real_git="$(command -v git)"
mkdir -p "$tmp/noawk" "$tmp/nounit" "$tmp/nols"
printf '#!/usr/bin/env bash\nexit 3\n' > "$tmp/noawk/awk"
printf '#!/usr/bin/env bash\ncase "$*" in *"[Uu]nit"*) exit 3 ;; esac\nexec "%s" "$@"\n' "$real_awk" > "$tmp/nounit/awk"
printf '#!/usr/bin/env bash\ncase "$*" in *ls-files*) exit 3 ;; esac\nexec "%s" "$@"\n' "$real_git" > "$tmp/nols/git"
chmod +x "$tmp/noawk/awk" "$tmp/nounit/awk" "$tmp/nols/git"
broken() {  # $1 stub dir, $2 text of the note, $3 command
  out="$(jq -n --arg c "$3" --arg d "$tmp/r" '{tool_name:"Bash",cwd:$d,tool_input:{command:$c}}' | PATH="$1:$PATH" bash "${hook%/*}/commit-scope.sh" 2>&1)"; rc=$?
  if [ "$rc" = 0 ] && [[ "$out" == *"$2"* ]]; then ok; else ko "expected a note '$2' of: $3"; fi
}
broken "$tmp/noawk" "awk can't read the command line" "$c y.txt \"Fix (o/r#2)\""
broken "$tmp/nounit" "awk can't read the Touches line" "$c y.txt \"Fix (o/r#2)\""
broken "$tmp/nols" "untracked files" "gh optivem commit --yes --include-untracked \"Fix (o/r#2)\""

# From a subdirectory: a new file is compared by its path from the repo root, as a changed one is.
printf 'Touches: sub/deep/*.md\n' > "$tmp/body/1"
mkdir -p "$tmp/r/sub/deep"; echo x > "$tmp/r/sub/deep/new.md"
allow "gh optivem commit --yes --repo $tmp/r/sub/deep --paths . \"Fix (o/r#1)\""
rm -r "$tmp/r/sub"

# optivem/claude-skills#1106: at a rate limit the hook never waits: it allows at once and says why.
: > "$tmp/limit"
export OPTIVEM_GH_SLEEP="$tmp/bin/nap" OPTIVEM_GH_WAIT_LOG="$tmp/waits.log"
printf '#!/usr/bin/env bash\necho "$1" >>"%s"\n' "$tmp/naps" > "$tmp/bin/nap"; chmod +x "$tmp/bin/nap"
note "GitHub rate limit (hourly): giving up after 0 waits" "$c y.txt \"Fix (o/r#2)\""
if [ ! -f "$tmp/naps" ]; then ok; else ko "the hook waited at a rate limit: $(cat "$tmp/naps")"; fi
rm "$tmp/limit"

echo "commit-scope: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
