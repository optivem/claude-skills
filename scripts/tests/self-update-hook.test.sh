#!/usr/bin/env bash
# Tests for scripts/self-update-hook.sh and the update lock in scripts/version.sh (optivem/claude-skills#158).
# No network: claude, curl and gh are stubbed on PATH. Run: bash scripts/tests/self-update-hook.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); }
no() { fail=$((fail + 1)); echo "FAIL: $1"; }
check() { if eval "$2"; then ok; else no "$1"; fi; }

export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
unset CLAUDE_CONFIG_DIR
s="$HOME/.claude/settings.json"
# gh is stubbed for the whole file, so no run installs or upgrades the computer's own gh-optivem
# (optivem/claude-skills#941): `extension list` prints $tmp/gh-list (none: not installed), install and upgrade are only
# recorded in $tmp/gh-calls, every other call fails.
mkdir -p "$tmp/bin" "$tmp/ghdata"; export GH_DATA_DIR="$tmp/ghdata"   # where version.sh looks for a dev link
cat > "$tmp/bin/gh" <<SH
#!/usr/bin/env bash
case "\$1 \${2:-}" in
  "extension list") cat "$tmp/gh-list" 2>/dev/null; exit 0 ;;
  "extension install") echo "install \$3" >> "$tmp/gh-calls"; printf 'gh optivem\toptivem/gh-optivem\tv1.15.2\n' > "$tmp/gh-list" ;;
  "extension upgrade") echo "upgrade \$3" >> "$tmp/gh-calls"; echo 'upgraded from v1.0.0 to v1.15.2' ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
check "gh is the stub" '[ "$(command -v gh)" = "$tmp/bin/gh" ]'
count() { jq '[.hooks.SessionStart[]?.hooks[]?.command | select(contains("claude-skills/scripts/version.sh"))] | length' "$s"; }

# --check on a fresh home: not installed
bash "$scripts/self-update-hook.sh" --check >/dev/null 2>&1; check "--check fails without the hook" '[ $? -eq 1 ]'

# install into a missing file
bash "$scripts/self-update-hook.sh" >/dev/null
check "creates settings.json with one hook" '[ "$(count)" = 1 ]'
check "hook has a timeout" '[ "$(jq ".hooks.SessionStart[0].hooks[0].timeout" "$s")" = 120 ]'
bash "$scripts/self-update-hook.sh" --check >/dev/null; check "--check passes after install" '[ $? -eq 0 ]'

# idempotent, and other settings and hooks are kept
jq '.enabledPlugins = {"optivem@claude-skills": true} | .hooks.SessionStart += [{hooks: [{type: "command", command: "echo other"}]}]' "$s" > "$s.t" && mv "$s.t" "$s"
bash "$scripts/self-update-hook.sh" >/dev/null
bash "$scripts/self-update-hook.sh" >/dev/null
check "still one optivem hook after re-runs" '[ "$(count)" = 1 ]'
check "other SessionStart hook kept" 'jq -e "[.hooks.SessionStart[].hooks[].command] | index(\"echo other\")" "$s" >/dev/null'
check "other settings kept" 'jq -e ".enabledPlugins[\"optivem@claude-skills\"] == true" "$s" >/dev/null'
check "no empty hook groups" 'jq -e "all(.hooks.SessionStart[]; (.hooks | length) > 0)" "$s" >/dev/null'

# invalid JSON is left alone
printf '{ broken' > "$s"
bash "$scripts/self-update-hook.sh" >/dev/null 2>&1; rc=$?
check "invalid settings: exit 1" '[ $rc -eq 1 ]'
check "invalid settings: file unchanged" '[ "$(cat "$s")" = "{ broken" ]'

# --print and bad args
check "--print names version.sh" 'bash "$scripts/self-update-hook.sh" --print | grep -q "claude-skills/scripts/version.sh" && bash "$scripts/self-update-hook.sh" --print | grep -q -- "--check --hook"'
bash "$scripts/self-update-hook.sh" --nope >/dev/null 2>&1; check "bad argument: exit 2" '[ $? -eq 2 ]'

# version.sh lock: a cached (old) copy whose install another hook already updated stays silent and doesn't update.
cache="$tmp/home/.claude/plugins/cache/claude-skills/optivem/1.0.0"
mkdir -p "$cache/scripts" "$cache/.claude-plugin" "$tmp/bin"
cp "$scripts/version.sh" "$scripts/lib.sh" "$cache/scripts/"
# preflight.sh is stubbed (optivem/claude-skills#256): it prints $RULES_OUT, or fails when RULES_FAIL is set.
stub_preflight() { printf '#!/usr/bin/env bash\n[ -n "${RULES_FAIL:-}" ] && { echo boom >&2; exit 3; }\nprintf "%%s" "${RULES_OUT:-}"\n' > "$1/preflight.sh"; }
stub_preflight "$cache/scripts"
printf '{"version":"1.0.0","repository":"https://github.com/o/r"}\n' > "$cache/.claude-plugin/plugin.json"
printf '{"plugins":{"optivem@claude-skills":[{"version":"2.0.0"}]}}\n' > "$HOME/.claude/plugins/installed_plugins.json"
printf '#!/usr/bin/env bash\necho "{\\"version\\":\\"2.0.0\\"}"\n' > "$tmp/bin/curl"
printf '#!/usr/bin/env bash\necho "$*" >> "%s/claude.log"\necho "[]"\n' "$tmp" > "$tmp/bin/claude"
chmod +x "$tmp/bin/curl" "$tmp/bin/claude"
out="$(PATH="$tmp/bin:$PATH" TMPDIR="$tmp" CLAUDE_CODE_REMOTE=true bash "$cache/scripts/version.sh" --check --hook)"
check "already updated by the other hook: silent" '[ -z "$out" ]'
check "already updated by the other hook: no update run" '[ ! -s "$tmp/claude.log" ]'

# and when the install is still old, the cloud hook does run the update
printf '{"plugins":{"optivem@claude-skills":[{"version":"1.0.0"}]}}\n' > "$HOME/.claude/plugins/installed_plugins.json"
rm -f "$tmp"/optivem-version-*
PATH="$tmp/bin:$PATH" TMPDIR="$tmp" CLAUDE_CODE_REMOTE=true bash "$cache/scripts/version.sh" --check --hook >/dev/null
check "stale install: update runs" 'grep -q "plugin marketplace update claude-skills" "$tmp/claude.log"'
out="$(PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$cache/scripts/version.sh" --check)"
check "stale, plain --check: names the latest version" 'printf "%s" "$out" | grep -q "a newer version is out, the latest is 2.0.0 on main"'

# Always say the version: the user-level hook (marketplace clone) prints it when current; the cached copy stays silent.
mkt="$tmp/home/.claude/plugins/marketplaces/claude-skills"
mkdir -p "$mkt/scripts" "$mkt/.claude-plugin"
cp "$scripts/version.sh" "$scripts/lib.sh" "$mkt/scripts/"
stub_preflight "$mkt/scripts"
printf '{"version":"2.0.0","repository":"https://github.com/o/r"}\n' > "$mkt/.claude-plugin/plugin.json"
printf '{"plugins":{"optivem@claude-skills":[{"version":"2.0.0"}]}}\n' > "$HOME/.claude/plugins/installed_plugins.json"
rm -f "$tmp"/optivem-version-* "$tmp/claude.log"
out="$(PATH="$tmp/bin:$PATH" TMPDIR="$tmp" CLAUDE_CODE_REMOTE=true bash "$mkt/scripts/version.sh" --check --hook)"
check "user-level hook, current: prints the version" 'printf "%s" "$out" | jq -e ".systemMessage == \"optivem plugin 2.0.0: the latest version (main is 2.0.0).\"" >/dev/null'
check "user-level hook, current: no update run" '[ ! -s "$tmp/claude.log" ]'
out="$(unset CLAUDE_CODE_REMOTE; PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$mkt/scripts/version.sh" --check --hook)"
check "computer, user-level hook, current: silent (optivem/claude-skills#177)" '[ -z "$out" ]'
printf '{"version":"2.0.0","repository":"https://github.com/o/r"}\n' > "$cache/.claude-plugin/plugin.json"
out="$(PATH="$tmp/bin:$PATH" TMPDIR="$tmp" CLAUDE_CODE_REMOTE=true bash "$cache/scripts/version.sh" --check --hook)"
check "plugin's own hook, current: silent" '[ -z "$out" ]'
out="$(PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$mkt/scripts/version.sh" --check)"
check "plain --check, current: silent (skills' first step)" '[ -z "$out" ]'
printf '{"version":"2.1.0","repository":"https://github.com/o/r"}\n' > "$mkt/.claude-plugin/plugin.json"; rm -f "$tmp"/optivem-version-*
out="$(PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$mkt/scripts/version.sh" --check)"
check "CDN behind the refreshed marketplace clone: the clone's version counts" 'printf "%s" "$out" | grep -q "the latest is 2.1.0 on main"'
printf '{"version":"2.0.0","repository":"https://github.com/o/r"}\n' > "$mkt/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\nexit 7\n' > "$tmp/bin/curl"; rm -f "$tmp"/optivem-version-*
out="$(PATH="$tmp/bin:$PATH" TMPDIR="$tmp" CLAUDE_CODE_REMOTE=true bash "$mkt/scripts/version.sh" --check --hook)"
check "user-level hook, offline: says main could not be checked" 'printf "%s" "$out" | grep -q "could not check main"'

# Short cache (optivem/claude-skills#157): a check made at session start must not mute a release made minutes later.
printf '{"version":"2.0.0","repository":"https://github.com/o/r"}\n' > "$cache/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\necho "{\\"version\\":\\"$STUB_LATEST\\"}"\n' > "$tmp/bin/curl"; rm -f "$tmp"/optivem-version-*
out="$(STUB_LATEST=2.0.0 PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$cache/scripts/version.sh" --check)"
check "cache: current at session start" '[ -z "$out" ]'
out="$(STUB_LATEST=2.1.0 PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$cache/scripts/version.sh" --check)"
check "cache: a fresh answer is reused" '[ -z "$out" ]'
touch -d "@$(( $(date +%s) - 360 ))" "$tmp/optivem-version-2.0.0"
out="$(STUB_LATEST=2.1.0 PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$cache/scripts/version.sh" --check)"
check "cache: 6 minutes later a new release is seen" 'printf "%s" "$out" | grep -q "the latest is 2.1.0 on main"'

# version.sh update prints the new copy's path, so a running skill can follow its files.
cat > "$tmp/bin/claude" <<SH
#!/usr/bin/env bash
case "\$*" in
  "plugin update"*) echo '{"oldVersion":"2.0.0"}' ;;
  "plugin list"*) echo '[{"id":"optivem@claude-skills","version":"2.1.0","installPath":"$tmp/new"}]' ;;
esac
SH
out="$(PATH="$tmp/bin:$PATH" bash "$cache/scripts/version.sh" update)"
check "update: prints old, installed and path" 'printf "%s\n" "$out" | grep -qx "old=2.0.0" && printf "%s\n" "$out" | grep -qx "installed=2.1.0" && printf "%s\n" "$out" | grep -qx "path=$tmp/new"'

# version.sh update keeps gh-optivem current: installs it when missing, upgrades an old one (optivem/claude-skills#501).
rm -f "$tmp/gh-list" "$tmp/gh-calls"
out="$(PATH="$tmp/bin:$PATH" bash "$cache/scripts/version.sh" update)"
check "update: installs a missing gh-optivem" '[ "$(cat "$tmp/gh-calls")" = "install optivem/gh-optivem" ] && printf "%s\n" "$out" | grep -qx "gh-optivem: installed v1.15.2"'
rm -f "$tmp/gh-calls"; printf 'gh optivem\toptivem/gh-optivem\tv1.0.0\n' > "$tmp/gh-list"
out="$(PATH="$tmp/bin:$PATH" bash "$cache/scripts/version.sh" update)"
check "update: upgrades an old gh-optivem" '[ "$(cat "$tmp/gh-calls")" = "upgrade optivem" ] && printf "%s\n" "$out" | grep -q "^gh-optivem: v1.0.0 .* v1.15.2$"'

# Computer self-update (optivem/claude-skills#167): no CLAUDE_CODE_REMOTE, the hook still updates a stale install.
mkdir -p "$cache/config" && cp "$scripts/config.sh" "$cache/scripts/" && cp "$scripts/../config/"*.json "$cache/config/"
printf '{"plugins":{"optivem@claude-skills":[{"version":"2.0.0"}]}}\n' > "$HOME/.claude/plugins/installed_plugins.json"
hook() { rm -f "$tmp"/optivem-version-*; (unset CLAUDE_CODE_REMOTE; cd "$tmp" && STUB_LATEST=2.1.0 PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$cache/scripts/version.sh" --check --hook); }
out="$(hook | jq -r .systemMessage)"
check "computer, stale: one line with old, new and latest" 'printf "%s" "$out" | grep -q "^optivem plugin updated from 2.0.0 to 2.1.0 on this computer (the latest on main is 2.1.0)"'
check "computer, stale: hooks keep the old copy until /reload-plugins (optivem/claude-skills#541)" 'printf "%s" "$out" | grep -q "hooks (the guards) keep running 2.0.0.s copy until /reload-plugins or a new session"'
check "computer, stale: points at the new copy" 'printf "%s" "$out" | grep -q "$tmp/new/skills/\*/<name>/SKILL.md" && ! printf "%s" "${out%%Its hooks (the guards)*}" | grep -q reload-plugins'
printf '#!/usr/bin/env bash\ncase "$*" in "plugin marketplace"*) echo "network down" >&2; exit 1 ;; esac\n' > "$tmp/bin/claude"
out="$(hook | jq -r .systemMessage)"
check "failed update: says so and how to update by hand" 'printf "%s" "$out" | grep -q "the automatic update failed (optivem: .claude plugin marketplace update claude-skills. failed)" && printf "%s" "$out" | grep -q "/reload-plugins"'
printf '#!/usr/bin/env bash\necho "$*" >> "%s/claude.log"\nexit 1\n' "$tmp" > "$tmp/bin/claude"; rm -f "$tmp/claude.log"
printf '{"pluginAutoUpdate": false}\n' > "$HOME/.claude/optivem.json"
out="$(hook | jq -r .systemMessage)"
check "opt-out: no update run" '[ ! -s "$tmp/claude.log" ]'
check "opt-out: only warns, naming the setting" 'printf "%s" "$out" | grep -q "a newer version is out, the latest is 2.1.0 on main" && printf "%s" "$out" | grep -q "pluginAutoUpdate setting is false"'
rm -f "$HOME/.claude/optivem.json"

# Update lock (optivem/claude-skills#175): a portable mkdir lock, so two concurrent hooks update once (no flock needed).
cat > "$tmp/bin/claude" <<SH
#!/usr/bin/env bash
case "\$*" in
  "plugin marketplace"*) echo marketplace >> "$tmp/claude.log" ;;
  "plugin update"*) sleep 2; echo '{"plugins":{"optivem@claude-skills":[{"version":"2.1.0"}]}}' > "$HOME/.claude/plugins/installed_plugins.json"; echo '{"oldVersion":"2.0.0"}' ;;
  "plugin list"*) echo '[{"id":"optivem@claude-skills","version":"2.1.0","installPath":"$tmp/new"}]' ;;
esac
SH
printf '{"plugins":{"optivem@claude-skills":[{"version":"2.0.0"}]}}\n' > "$HOME/.claude/plugins/installed_plugins.json"
printf '#!/usr/bin/env bash\necho "{\\"version\\":\\"2.1.0\\"}"\n' > "$tmp/bin/curl"
rm -f "$tmp"/optivem-version-* "$tmp/claude.log"; rm -rf "$tmp/optivem-update.lock.d"
lockrun() { (unset CLAUDE_CODE_REMOTE; cd "$tmp" && PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$cache/scripts/version.sh" --check --hook); }
lockrun > "$tmp/o1" & p1=$!
lockrun > "$tmp/o2" & p2=$!
wait $p1 $p2
check "two concurrent hooks: one update only" '[ "$(grep -c marketplace "$tmp/claude.log")" = 1 ]'
check "two concurrent hooks: exactly one prints" '[ "$(cat "$tmp/o1" "$tmp/o2" | grep -c systemMessage)" = 1 ]'
check "lock released after the update" '[ ! -d "$tmp/optivem-update.lock.d" ]'
mkdir "$tmp/optivem-update.lock.d"; touch -d "@$(( $(date +%s) - 300 ))" "$tmp/optivem-update.lock.d"
printf '{"plugins":{"optivem@claude-skills":[{"version":"2.0.0"}]}}\n' > "$HOME/.claude/plugins/installed_plugins.json"; rm -f "$tmp"/optivem-version-* "$tmp/claude.log"
lockrun >/dev/null
check "stale lock (older than 120 s) is taken over" 'grep -q marketplace "$tmp/claude.log"'

# Allow rules a release needs (optivem/claude-skills#256): the hook only says so, never writes the settings.
mkdir -p "$tmp/repo" && git -C "$tmp/repo" init -q 2>/dev/null
printf '{"version":"2.0.0","repository":"https://github.com/o/r"}\n' > "$cache/.claude-plugin/plugin.json"
printf '{"plugins":{"optivem@claude-skills":[{"version":"2.0.0"}]}}\n' > "$HOME/.claude/plugins/installed_plugins.json"
printf '#!/usr/bin/env bash\necho "{\\"version\\":\\"2.0.0\\"}"\n' > "$tmp/bin/curl"
rules() { rm -f "$tmp"/optivem-version-*; (unset CLAUDE_CODE_REMOTE; cd "${RULES_CWD:-$tmp/repo}" && PATH="$tmp/bin:$PATH" TMPDIR="$tmp" bash "$cache/scripts/version.sh" --check "$@"); }
sum0="$(cksum < "$s")"
out="$(RULES_OUT= rules --hook)"
check "rules all there: silent" '[ -z "$out" ]'
out="$(RULES_OUT='Bash(bash */scripts/close.sh*)' rules --hook | jq -r .systemMessage)"
check "rule missing, current: says which and to run /optivem:setup" 'printf "%s" "$out" | grep -qF "2.0.0 needs 1 new allow rule (Bash(bash */scripts/close.sh*)): run \`/optivem:setup allow-rules\`."'
out="$(RULES_OUT=$'Bash(a*)\nBash(b*)' rules --hook | jq -r .systemMessage)"
check "two rules missing: both named" 'printf "%s" "$out" | grep -qF "needs 2 new allow rules (Bash(a*), Bash(b*))"'
out="$(RULES_FAIL=1 rules --hook | jq -r .systemMessage)"
check "preflight fails: one line naming the failure" 'printf "%s" "$out" | grep -qF "could not check for new allow rules (preflight.sh --allow-rules failed with exit 3: boom)"'
out="$(RULES_CWD="$tmp" RULES_OUT='Bash(a*)' rules --hook)"
check "not in a git clone: silent" '[ -z "$out" ]'
out="$(RULES_OUT='Bash(a*)' rules)"
check "plain --check (skills' first step): no rules check, silent" '[ -z "$out" ]'
check "settings.json not written by the hook" '[ "$(cksum < "$s")" = "$sum0" ]'
# after an update the new copy's preflight.sh is asked
mkdir -p "$tmp/new/scripts"; stub_preflight "$tmp/new/scripts"
printf '{"plugins":{"optivem@claude-skills":[{"version":"2.0.0"}]}}\n' > "$HOME/.claude/plugins/installed_plugins.json"
cat > "$tmp/bin/claude" <<SH
#!/usr/bin/env bash
case "\$*" in
  "plugin update"*) echo '{"oldVersion":"2.0.0"}' ;;
  "plugin list"*) echo '[{"id":"optivem@claude-skills","version":"2.1.0","installPath":"$tmp/new"}]' ;;
esac
SH
printf '#!/usr/bin/env bash\necho "{\\"version\\":\\"2.1.0\\"}"\n' > "$tmp/bin/curl"
out="$(RULES_OUT='Bash(bash */scripts/new.sh*)' rules --hook | jq -r .systemMessage)"
check "after an update: the new version's missing rule is said in the same message" 'printf "%s" "$out" | grep -q "^optivem plugin updated from 2.0.0 to 2.1.0" && printf "%s" "$out" | grep -qF "2.1.0 needs 1 new allow rule (Bash(bash */scripts/new.sh*)): run \`/optivem:setup allow-rules\`."'

echo "self-update-hook: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
