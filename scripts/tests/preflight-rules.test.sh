#!/usr/bin/env bash
# Tests for scripts/preflight.sh: the allow rules and --allow-rules (optivem/claude-skills#200, #234), the download-and-run
# deny list (#279), --write-allow-rules (#456) and a clone dir with --scope (#494), on the shared harness (preflight-harness.sh;
# `gh`, `claude` and `curl` stubbed, no network). Run: bash scripts/tests/preflight-rules.test.sh
# Covers: scripts/deny-rules.sh
. "$(dirname "$0")/preflight-harness.sh"

fast $stand_ins
gh_repo_stub

# Allow rules (optivem/claude-skills#200, #234): missing ones are info (never asked), and --allow-rules lists them for setup,
# including one per custom commitCommand/syncCommand.
base='Bash(gh optivem commit*)'$'\n''Bash(OPTIVEM_OWNER=* gh optivem commit*)'$'\n''Bash(bash */scripts/sync.sh*)'$'\n''Bash(bash */scripts/gh-optivem.sh*)'$'\n''Bash(gh optivem sync*)'$'\n''Bash(bash */scripts/close.sh*)'$'\n''Bash(bash */scripts/issue.sh*)'
three="$base"$'\n''Bash(gh workflow run*)'$'\n''Bash(gh run rerun*)'
rules() { out="$(bash "$plugin/scripts/preflight.sh" --allow-rules "$repo" 2>&1)"; }
rm -f "$HOME/.claude/settings.json" "$repo/.claude/settings.json" "$repo/.claude/optivem.json" "$HOME/.claude/optivem.json"
rules
check "--allow-rules, none set: the script rules, gh optivem commit and sync and the two workflow rules (optivem/claude-skills#607)" '[ "$out" = "$three" ]'
STUB_LATEST=2.1.0 run
check "missing rules: one info line, no warn" 'grep -q "^info allow rules a/b: missing Bash(gh optivem commit\*), .*fix: /optivem:setup allow-rules adds them to ~/.claude/settings.json once per computer" <<<"$out" && ! grep -q "^warn allow rules" <<<"$out"'
mkdir -p "$repo/.claude"; printf '{"commitCommand":"gh x commit","syncCommand":"gh x sync"}\n' > "$repo/.claude/optivem.json"
printf '{"permissions":{"allow":["Bash(gh optivem commit*)","Bash(OPTIVEM_OWNER=* gh optivem commit*)","Bash(bash */scripts/sync.sh*)","Bash(bash */scripts/gh-optivem.sh*)","Bash(gh optivem sync*)","Bash(bash */scripts/close.sh*)","Bash(bash */scripts/issue.sh*)","Bash(gh workflow run*)","Bash(gh run rerun*)"]},"model":"m"}\n' > "$HOME/.claude/settings.json"
rules
check "--allow-rules, custom commands: one rule each, the user file's rules not repeated" '[ "$out" = "Bash(gh x commit*)"$'"'"'\n'"'"'"Bash(gh x sync*)" ]'
printf '{"syncCommand":"gh optivem sync"}\n' > "$repo/.claude/optivem.json"; mv "$HOME/.claude/settings.json" "$tmp/user.json"
rules
check "--allow-rules, syncCommand is the default command: its rule is listed once" '[ "$(grep -cF "Bash(gh optivem sync*)" <<<"$out")" -eq 1 ]'
mv "$tmp/user.json" "$HOME/.claude/settings.json"; printf '{"commitCommand":"gh x commit","syncCommand":"gh x sync"}\n' > "$repo/.claude/optivem.json"
printf '{"permissions":{"allow":["Bash(gh x commit*)","Bash(gh x sync*)"]}}\n' > "$repo/.claude/settings.json"
rules
check "--allow-rules, all present across user and repo files: nothing" '[ -z "$out" ]'
STUB_LATEST=2.1.0 run
check "all present: ok line" 'grep -q "^ok allow rules a/b: commits, syncs and closes are allowed" <<<"$out"'
rm -f "$HOME/.claude/settings.json" "$repo/.claude/settings.json"; printf '{"triggerWorkflows":false}\n' > "$repo/.claude/optivem.json"
rules
check "--allow-rules, triggerWorkflows false: no workflow rules" '[ "$out" = "$base" ]'
rm -f "$HOME/.claude/settings.json" "$repo/.claude/settings.json" "$repo/.claude/optivem.json"

real deny-rules
# Download-and-run deny list (optivem/claude-skills#279): once per computer; missing: info with the fix, never a warn.
STUB_LATEST=2.1.0 run
n_deny=$(jq length "$plugin/config/deny-rules.json" | tr -d '\r')
check "deny rules missing: one info line with the fix" 'grep -q "^info deny rules: $n_deny of the download-and-run deny rules are missing .*fix: /optivem:setup deny-rules" <<<"$out" && ! grep -q "^warn deny rules" <<<"$out"'
bash "$plugin/scripts/deny-rules.sh" --write >/dev/null
STUB_LATEST=2.1.0 run
check "deny rules present: ok line" 'grep -q "^ok deny rules: download-and-run commands are denied" <<<"$out"'
printf 'not json' > "$HOME/.claude/settings.json"
STUB_LATEST=2.1.0 run
check "unreadable settings: a warn, not a silent ok" 'grep -q "^warn deny rules: can.t read" <<<"$out" && ! grep -q "^ok deny rules" <<<"$out"'
rm -f "$HOME/.claude/settings.json"

# --write-allow-rules (optivem/claude-skills#456): stdin rules merged into permissions.allow, other keys kept, no duplicates.
sf="$tmp/allow-settings.json"; printf '{"model":"m","permissions":{"allow":["B"]}}\n' > "$sf"
out="$(printf 'A\r\nB\n\n' | bash "$plugin/scripts/preflight.sh" --write-allow-rules "$sf" 2>&1)"
check "--write-allow-rules: merged, de-duplicated" '[ "$(jq -c .permissions.allow "$sf" | tr -d "\r")" = "[\"A\",\"B\"]" ]'
check "--write-allow-rules: other keys kept" '[ "$(jq -r .model "$sf" | tr -d "\r")" = m ]'
printf 'not json' > "$sf"; out="$(echo A | bash "$plugin/scripts/preflight.sh" --write-allow-rules "$sf" 2>&1)"; rc=$?
check "--write-allow-rules: invalid JSON left as it is, exit 1" '[ "$rc" = 1 ] && [ "$(cat "$sf")" = "not json" ]'

# A clone dir with --scope/--workspace (optivem/claude-skills#494): one line naming the right order, not the usage text.
out="$(bash "$plugin/scripts/preflight.sh" "$repo" --scope 2>&1)"; rc=$?
check "clone dir before --scope: one-line message, exit 2" '[ "$rc" = 2 ] && [ "$(wc -l <<<"$out")" -eq 1 ] && grep -q "take no clone dir" <<<"$out"'

finish preflight-rules
