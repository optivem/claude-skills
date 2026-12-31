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

echo "commit-scope: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
