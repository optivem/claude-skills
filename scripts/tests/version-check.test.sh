#!/usr/bin/env bash
# Tests for `version.sh --check` in a stale session (optivem/claude-skills#476), with a stubbed `curl` (on PATH) and a
# plugin cache copy in a temp dir. Interactive: one warning line, exit 0 (optivem/claude-skills#916, at the end). The rest
# runs as a script-started run (OPTIVEM_RUN=script), which keeps the stop: the line tells the user to run /optivem:update and /reload-plugins, and when a newer
# copy is already installed but not loaded, it names that copy and says only /reload-plugins is missing (plus the
# update when that copy is not the latest); silent when current. Exit 3 when stale, 0 when current, offline or pinned
# (optivem/claude-skills#639). No network.
# Run: bash scripts/tests/version-check.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export CLAUDE_CONFIG_DIR="$HOME/.claude"; mkdir -p "$CLAUDE_CONFIG_DIR/plugins"
export TMPDIR="$tmp/t"; mkdir -p "$TMPDIR" "$tmp/bin"
unset CLAUDE_CODE_REMOTE
export OPTIVEM_RUN=script
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

# A plugin cache copy running 2.11.2; main's manifest (the curl stub) says $LATEST.
copy="$tmp/plugins/cache/claude-skills/optivem/2.11.2"
mkdir -p "$copy/scripts" "$copy/.claude-plugin"
cp "$scripts/version.sh" "$scripts/lib.sh" "$scripts/config.sh" "$copy/scripts/"
printf '{"version":"2.11.2","repository":"https://github.com/optivem/claude-skills"}\n' > "$copy/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\nprintf '"'"'{"version":"%%s"}\n'"'"' "$LATEST"\n' > "$tmp/bin/curl"
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH"
on_disk() { printf '{"plugins":{"optivem@claude-skills":[{"version":"%s"}]}}\n' "$1" > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"; }
run() { rm -f "$TMPDIR"/optivem-version-*; LATEST="$1" bash "$copy/scripts/version.sh" --check 2>&1 | tr -d '\r'; }

on_disk 2.11.2
out="$(run 2.13.0)"
check "stale, nothing newer installed: names both versions, reload or update, then again ($out)" \
  '[[ "$out" == *"optivem plugin 2.11.2 is loaded (2.11.2 installed): a newer version is out, the latest is 2.13.0 on main. Run /optivem:update, then /reload-plugins, then run this command again."* ]]'

on_disk 2.12.1
out="$(run 2.13.0)"
check "a newer copy installed, not the latest: names it and the latest ($out)" \
  '[[ "$out" == *"optivem plugin 2.11.2 is loaded (2.12.1 installed): a newer version is out, the latest is 2.13.0 on main. Run /optivem:update, then /reload-plugins, then run this command again."* ]]'

on_disk 2.13.0
out="$(run 2.13.0)"
check "the latest already installed: names it ($out)" \
  '[[ "$out" == *"optivem plugin 2.11.2 is loaded (2.13.0 installed): a newer version is out, the latest is 2.13.0 on main. Run /reload-plugins, then run this command again."* ]]'

on_disk 2.11.2
out="$(run 2.11.2)"
check "current: silent ($out)" '[ -z "$out" ]'

# The stop (optivem/claude-skills#639): exit 3 with the line when stale, so a skill that changes things stops on it;
# exit 0 and no line when current; offline never stops; a pinned version (pluginAutoUpdate false) only warns.
rc_run() { rm -f "$TMPDIR"/optivem-version-*; out="$(LATEST="$1" bash "$copy/scripts/version.sh" --check 2>&1 | tr -d '\r'; exit "${PIPESTATUS[0]}")"; rc=$?; }
on_disk 2.11.2; rc_run 2.13.0
check "stale: exit 3 with one line (rc=$rc)" '[ "$rc" = 3 ] && [ "$(grep -c . <<<"$out")" = 1 ]'
on_disk 2.11.2; rc_run 2.11.2
check "current: exit 0, no line (rc=$rc, out=$out)" '[ "$rc" = 0 ] && [ -z "$out" ]'
on_disk 2.11.2; rc_run ""
check "offline: exit 0, no line, never a stop (rc=$rc, out=$out)" '[ "$rc" = 0 ] && [ -z "$out" ]'
on_disk 2.12.1; rc_run ""
check "offline, a newer copy installed: exit 3, names both (rc=$rc, out=$out)" \
  '[ "$rc" = 3 ] && [[ "$out" == "optivem plugin 2.11.2 is loaded (2.12.1 installed): a newer copy is installed. Run /reload-plugins, then run this command again." ]]'
on_disk 2.11.2; printf '{"pluginAutoUpdate": false}\n' > "$HOME/.claude/optivem.json"; rc_run 2.13.0
check "pinned (pluginAutoUpdate false), nothing newer installed: a warning, exit 0 (rc=$rc, out=$out)" \
  '[ "$rc" = 0 ] && [[ "$out" == *"a newer version is out, the latest is 2.13.0 on main."*"Not a stop"* ]]'
on_disk 2.12.1; rc_run 2.13.0
check "pinned, a newer copy installed: still a stop (rc=$rc)" '[ "$rc" = 3 ]'
rm -f "$HOME/.claude/optivem.json"

# This session's own release (optivem/claude-skills#701): the current directory is a clone of the plugin's repo whose
# manifest is already main's version: a warning, exit 0, naming the one command; elsewhere it stays a stop.
clone="$tmp/clone"; mkdir -p "$clone/.claude-plugin"; git -C "$clone" init -q
printf '{"name":"optivem","version":"2.13.0"}\n' > "$clone/.claude-plugin/plugin.json"
printf '{"name":"optivem","version":"2.11.2","repository":"https://github.com/optivem/claude-skills"}\n' > "$copy/.claude-plugin/plugin.json"
on_disk 2.11.2; cd "$clone"; rc_run 2.13.0; cd "$tmp"
check "own release: a warning naming update then reload, exit 0 (rc=$rc, out=$out)" \
  '[ "$rc" = 0 ] && [[ "$out" == *"2.13.0, released from this clone"*"/optivem:update, then /reload-plugins"*"Not a stop"* ]]'
on_disk 2.13.0; cd "$clone"; rc_run 2.13.0; cd "$tmp"
check "own release, latest installed: names /reload-plugins alone, exit 0 (rc=$rc, out=$out)" \
  '[ "$rc" = 0 ] && [[ "$out" == *"Run /reload-plugins when you want it"* ]]'
printf '{"name":"optivem","version":"2.12.0"}\n' > "$clone/.claude-plugin/plugin.json"
on_disk 2.11.2; cd "$clone"; rc_run 2.13.0; cd "$tmp"
check "a clone not at the latest version is no own release: stop (rc=$rc)" '[ "$rc" = 3 ]'

# The stopped command (optivem/claude-skills#729): --command "<text>" ends the stop line with the command, ready to paste;
# a long or multi-line text is saved to a file the line names; without it the line is unchanged.
printf '{"name":"optivem","version":"2.11.2","repository":"https://github.com/optivem/claude-skills"}\n' > "$copy/.claude-plugin/plugin.json"
bt='`'
cmd_run() { rm -f "$TMPDIR"/optivem-version-*; out="$(LATEST=2.13.0 bash "$copy/scripts/version.sh" --check --command "$1" 2>&1 | tr -d '\r'; exit "${PIPESTATUS[0]}")"; rc=$?; }
on_disk 2.11.2; cmd_run '/optivem:create whenever implement finishes, post it'
check "command: the line ends with it, ready to paste (rc=$rc, out=$out)" \
  '[ "$rc" = 3 ] && [[ "$out" == *"Run /optivem:update, then /reload-plugins, then run: ${bt}/optivem:create whenever implement finishes, post it${bt}" ]]'
on_disk 2.13.0; cmd_run '/optivem:sync'
check "command, latest installed (rc=$rc, out=$out)" '[[ "$out" == *"Run /reload-plugins, then run: ${bt}/optivem:sync${bt}" ]]'
on_disk 2.12.1; rm -f "$TMPDIR"/optivem-version-*; out="$(LATEST="" bash "$copy/scripts/version.sh" --check --command "/optivem:sync" 2>&1 | tr -d '\r')"
check "command, offline newer copy: the line ends with it ($out)" '[[ "$out" == *"Run /reload-plugins, then run: ${bt}/optivem:sync${bt}" ]]'
long="/optivem:create $(printf 'x%.0s' $(seq 1 250))"
on_disk 2.11.2; cmd_run "$long"
check "long command: saved to a file the line names, text intact (out=$out)" \
  'f="$TMPDIR/optivem-stopped-command.txt"; [[ "$out" == *"then run: the command saved in $f"* ]] && [ "$(tr -d "\r\n" < "$f")" = "$long" ] && [ "$(grep -c . <<<"$out")" = 1 ]'
ml=$'/optivem:create line one\nline two'
on_disk 2.11.2; cmd_run "$ml"
check "multi-line command: saved to the file, both lines kept" '[ "$(grep -c . "$TMPDIR/optivem-stopped-command.txt")" = 2 ] && [[ "$out" == *"saved in"* ]]'
on_disk 2.11.2; rc_run 2.13.0
check "no command: the line is unchanged ($out)" '[[ "$out" == *"then run this command again." ]]'

# An interactive session (optivem/claude-skills#916, replacing the stop of #639): one marked warning, exit 0, with the
# loaded and latest versions and the command to run when convenient; no escape codes in a pipe; silent when current.
unset OPTIVEM_RUN; cd "$tmp"
warns() { [ "$rc" = 0 ] && [ "$(grep -c . <<<"$out")" = 1 ] && [[ "$out" == "⚠ Warning: "* && "$out" != *$'\033'* && "$out" != *"again"* ]]; }
on_disk 2.11.2; rc_run 2.13.0
check "interactive, stale: a warning, exit 0, both versions, update then reload (rc=$rc, out=$out)" \
  'warns && [[ "$out" == *"optivem plugin 2.11.2 is loaded; a newer version is out, the latest is 2.13.0 on main. Going on with 2.11.2; when convenient, run /optivem:update, then /reload-plugins." ]]'
on_disk 2.12.1; rc_run 2.13.0
check "interactive, a newer copy installed, not the latest: update then reload ($out)" 'warns && [[ "$out" == *"the latest is 2.13.0 on main."*"run /optivem:update, then /reload-plugins." ]]'
on_disk 2.13.0; rc_run 2.13.0
check "interactive, the latest installed: reload alone ($out)" 'warns && [[ "$out" == *"the latest is 2.13.0 on main."*"when convenient, run /reload-plugins." ]]'
on_disk 2.12.1; rc_run ""
check "interactive, offline, a newer copy installed: a warning naming it ($out)" 'warns && [[ "$out" == *"2.11.2 is loaded; a newer copy, 2.12.1, is installed."*"run /reload-plugins." ]]'
on_disk 2.11.2; rc_run 2.11.2
check "interactive, current: exit 0, no line (rc=$rc, out=$out)" '[ "$rc" = 0 ] && [ -z "$out" ]'
rc_run ""
check "interactive, offline: exit 0, no line (rc=$rc, out=$out)" '[ "$rc" = 0 ] && [ -z "$out" ]'
rc_run 2.10.0
check "interactive, ahead of main: exit 0, no line (rc=$rc, out=$out)" '[ "$rc" = 0 ] && [ -z "$out" ]'
printf '{"pluginAutoUpdate": false}\n' > "$HOME/.claude/optivem.json"; rc_run 2.13.0
check "interactive, pinned: the warning says so ($out)" 'warns && [[ "$out" == *"the installed version is pinned"* ]]'
rm -f "$HOME/.claude/optivem.json"
rm -f "$TMPDIR/optivem-stopped-command.txt"; cmd_run "$long"
check "interactive, --command: the same warning, no file saved ($out)" 'warns && [ ! -e "$TMPDIR/optivem-stopped-command.txt" ]'

echo "version-check: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
