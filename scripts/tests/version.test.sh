#!/usr/bin/env bash
# Tests for the setup drift check on a plugin update (optivem/claude-skills#582): `version.sh update` prints the new
# copy's `preflight.sh --drift` lines (none when nothing is needed), and the session-start hook (unattended) only
# reports them under "Needs your attention" and writes nothing. No network: claude, gh and curl are stubbed on PATH.
# Also: a gh-optivem linked from a local clone is reported as dev, never missing, and not installed over (optivem/claude-skills#611).
# Also: one line when the new version changes a working rule, none when it doesn't, `unknown` when the versions can't be
# compared; `version.sh rules` lists the rules with their hashes (optivem/claude-skills#999).
# Run: bash scripts/tests/version.test.sh
# Covers: scripts/version.sh scripts/preflight.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

export HOME="$tmp/home"; unset CLAUDE_CONFIG_DIR CLAUDE_CODE_REMOTE XDG_DATA_HOME
export GH_DATA_DIR="$tmp/ghdata"   # never the real gh extensions folder
mkdir -p "$HOME/.claude" "$tmp/bin"
cache="$HOME/.claude/plugins/cache/claude-skills/optivem/2.0.0"
new="$tmp/new"   # the installed new copy: a preflight stub whose --drift output the test sets
mkdir -p "$cache/scripts" "$cache/.claude-plugin" "$cache/config" "$new/scripts"
cp "$src/scripts/version.sh" "$src/scripts/lib.sh" "$src/scripts/config.sh" "$cache/scripts/"; cp -r "$src/config/." "$cache/config/"
printf '{"version":"2.0.0","repository":"https://github.com/o/r"}\n' > "$cache/.claude-plugin/plugin.json"
cat > "$new/scripts/preflight.sh" <<'SH'
#!/usr/bin/env bash
[ -z "${STUB_WAIT_FILE:-}" ] || echo "${OPTIVEM_GH_WAIT:-unset}" > "$STUB_WAIT_FILE"
[ "$1" = --drift ] && [ -n "${STUB_DRIFT:-}" ] && printf '%s\n' "$STUB_DRIFT"
exit 0
SH
cat > "$tmp/bin/claude" <<SH
#!/usr/bin/env bash
case "\$*" in
  "plugin update"*) echo '{"oldVersion":"2.0.0"}' ;;
  "plugin list"*) echo '[{"id":"optivem@claude-skills","version":"2.1.0","installPath":"$new"}]' ;;
esac
exit 0
SH
printf '#!/usr/bin/env bash\necho "{\\"version\\":\\"2.1.0\\"}"\n' > "$tmp/bin/curl"
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/bin/gh"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" TMPDIR="$tmp"
printf '{"permissions":{"allow":[]}}\n' > "$HOME/.claude/settings.json"
before="$(cat "$HOME/.claude/settings.json")"

upd() { out="$(bash "$cache/scripts/version.sh" update 2>&1)"; }
hook() { rm -f "$tmp"/optivem-version-* "$tmp/optivem-gh-optivem-checked"; rm -rf "$tmp/optivem-update.lock.d"; out="$(cd "$tmp" && bash "$cache/scripts/version.sh" --check --hook 2>&1)"; }

# Silent case: nothing needed, no drift line.
STUB_DRIFT="" upd
check "update, nothing needed: no drift line" '! grep -q "^drift " <<<"$out"'
STUB_DRIFT="" hook
check "hook, nothing needed: no Needs your attention" '! grep -q "Needs your attention" <<<"$out" && grep -q "optivem plugin updated from 2.0.0 to 2.1.0" <<<"$out"'

# Listed case: each step the new version needs is one drift line.
d=$'drift label-rename a: the parked label should be deferred\ndrift allow-rules b: missing allow rules: Bash(x*)'
STUB_DRIFT="$d" upd
check "update, drift: both lines listed" '[ "$(grep -c "^drift " <<<"$out")" -eq 2 ] && grep -q "^drift label-rename a:" <<<"$out"'

# Unattended: only reported, nothing written.
STUB_DRIFT="$d" hook
check "hook, drift: reported under Needs your attention" 'grep -q "Needs your attention after the update (nothing was changed" <<<"$out" && grep -q "label-rename a:" <<<"$out" && grep -q "allow-rules b:" <<<"$out"'
check "hook, drift: settings.json untouched" '[ "$(cat "$HOME/.claude/settings.json")" = "$before" ]'

# A hook never waits at a GitHub rate limit, its drift check included (optivem/claude-skills#1106).
rm -f "$tmp/wait"; STUB_WAIT_FILE="$tmp/wait" STUB_DRIFT="" hook
check "hook: the drift check runs with OPTIVEM_GH_WAIT=0" '[ "$(cat "$tmp/wait")" = 0 ]'
rm -f "$tmp/wait"; STUB_WAIT_FILE="$tmp/wait" STUB_DRIFT="" upd
check "update by hand: the drift check waits as usual" '[ "$(cat "$tmp/wait")" = unset ]'

# Working rules (optivem/claude-skills#999): the update compares the old and the new copy, never a CLAUDE.md.
printf 'My own rules.\n' > "$HOME/.claude/CLAUDE.md"
for d in "$cache" "$new"; do
  mkdir -p "$d/hooks" "$d/skills/issues/implement"
  printf 'intro:\n- Fail fast: stop at the first error.\n- Cheaper tool first: edit directly.\n' > "$d/hooks/session-rules.md"
  printf '# Shared rules\n\n## Epics\n\n**One epic in flight** (why): finish it first.\n' > "$d/skills/issues/shared-rules.md"
  printf '# Schedule\n\n- **Lanes**: tickets on the same file\n  run side by side.\n' > "$d/skills/issues/implement/schedule.md"
done
rule_lines() { grep -c '^working rules' <<<"$out"; }
sched="$new/skills/issues/implement/schedule.md"
STUB_DRIFT="" upd
check "rules, none changed: no line" '[ "$(rule_lines)" -eq 0 ] && grep -qx "installed=2.1.0" <<<"$out"'
printf '# Schedule\r\n\r\n- **Lanes**: tickets on the same file run\r\n  side by side.\r\n' > "$sched"
STUB_DRIFT="" upd
check "rules, only line breaks differ: no line" '[ "$(rule_lines)" -eq 0 ]'
printf '# Schedule\n\n- **Lanes**: tickets on the same file wait.\n' > "$sched"
STUB_DRIFT="" upd
check "rules, one changed: one line naming it and setup" '[ "$(rule_lines)" -eq 1 ] && grep -qx "working rules changed: Schedule: Lanes; run /optivem:setup claude-rules to check your CLAUDE.md files against it" <<<"$out"'
STUB_DRIFT="" hook
check "hook, one changed: named in the message" 'grep -q "working rules changed: Schedule: Lanes; run /optivem:setup claude-rules" <<<"$out"'
printf 'intro:\n- Fail fast: stop at the first error.\n- Ask once: never twice.\n' > "$new/hooks/session-rules.md"
STUB_DRIFT="" upd
check "rules, one added and one dropped: both named" 'grep -q "^working rules changed: Ask once | Cheaper tool first | Schedule: Lanes; " <<<"$out"'
check "rules: CLAUDE.md untouched" '[ "$(cat "$HOME/.claude/CLAUDE.md")" = "My own rules." ]'
mv "$new/hooks" "$new/hooks.off"; mv "$new/skills" "$new/skills.off"
STUB_DRIFT="" upd
check "rules, new copy without rule files: unknown" '[ "$(rule_lines)" -eq 1 ] && grep -q "^working rules: unknown whether 2.1.0 changes one (2.1.0 has none" <<<"$out"'
mv "$new/hooks.off" "$new/hooks"; mv "$new/skills.off" "$new/skills"
sed -i.bak 's/2\.0\.0/1.9.0/' "$cache/.claude-plugin/plugin.json"   # this copy is no longer the old version
STUB_DRIFT="" upd
check "rules, old version not found: unknown, not silent" '[ "$(rule_lines)" -eq 1 ] && grep -q "^working rules: unknown .*old version 2.0.0 was not found.*/optivem:setup claude-rules" <<<"$out"'
mv "$cache/.claude-plugin/plugin.json.bak" "$cache/.claude-plugin/plugin.json"

# version.sh rules: the hash follows the rule's text, not its line breaks, and an unreadable file is an error.
printf '# Mine\n\n- Lanes: same\n  file waits.\n- Other: x.\n' > "$tmp/a.md"; printf '# Mine\r\n\r\n- Lanes: same file\r\n  waits.\r\n- Other: y.\r\n' > "$tmp/b.md"
rules() { out="$(bash "$cache/scripts/version.sh" rules "$@" 2>&1)"; rc=$?; }
hash_of() { awk -F'\t' -v r="$1" '$3 == r {print $1}' <<<"$out"; }
rules "$tmp/a.md"; l1="$(hash_of "Mine: Lanes")"; o1="$(hash_of "Mine: Other")"
rules "$tmp/b.md"
check "rules <file>: same text, same hash; changed text, other hash" '[ -n "$l1" ] && [ "$l1" = "$(hash_of "Mine: Lanes")" ] && [ -n "$o1" ] && [ "$o1" != "$(hash_of "Mine: Other")" ]'
rules
check "rules: the plugin's own files" '[ "$rc" -eq 0 ] && [ "$(cut -f2 <<<"$out" | sort -u | grep -c .)" -eq 3 ] && [ -n "$(hash_of "Fail fast")" ]'
rules "$tmp/none.md"
check "rules, missing file: an error naming it" '[ "$rc" -eq 1 ] && grep -q "cannot read the rules file .*none.md" <<<"$out"'
out="$(bash "$src/scripts/version.sh" rules 2>&1)"; rc=$?
check "rules: every working rule file of this repo is there" '[ "$rc" -eq 0 ] && [ "$(cut -f2 <<<"$out" | sort -u | grep -c .)" -eq 3 ]'

# A gh-optivem linked from a local clone (`gh extension install .`, optivem/claude-skills#611): gh lists it with no
# optivem/gh-optivem repo; it is dev with the linked path, never missing, and no release install is tried over it.
mkdir -p "$tmp/devbin" "$tmp/ghdata/extensions" "$tmp/clone"
cat > "$tmp/devbin/gh" <<SH
#!/usr/bin/env bash
case "\$1 \$2" in
  "extension list") printf 'gh optivem\t\t\n' ;;
  "extension install") echo "install \$3" >> "$tmp/gh-calls"; echo 'there is already an installed extension that provides the "optivem" command' >&2; exit 1 ;;
  "extension upgrade") echo upgrade >> "$tmp/gh-calls"; exit 1 ;;
  "optivem --version") echo "gh-optivem dev-abc1234" ;;
  "api repos/optivem/gh-optivem/releases/latest") echo v1.7.2 ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/devbin/gh"
export GH_DATA_DIR="$tmp/ghdata"
printf '%s\n' "$tmp/clone" > "$tmp/ghdata/extensions/gh-optivem"   # the link file gh writes on Windows
devrun() { rm -f "$tmp/gh-calls"; out="$(PATH="$tmp/devbin:$PATH" bash "$cache/scripts/version.sh" "$@" 2>&1)"; }

devrun gh-optivem --check
check "dev link: status dev with the linked path, not missing" 'grep -qx "gh_optivem=dev" <<<"$out" && grep -qx "gh_optivem_status=dev" <<<"$out" && grep -qx "gh_optivem_path=$tmp/clone" <<<"$out" && ! grep -q missing <<<"$out"'
devrun gh-optivem
check "dev link: gh-optivem skips the release install, one line naming the switch" '[ "$(grep -c . <<<"$out")" -eq 1 ] && grep -q "^gh-optivem: dev install linked to $tmp/clone" <<<"$out" && grep -qF "gh extension remove optivem && gh extension install optivem/gh-optivem" <<<"$out" && [ ! -f "$tmp/gh-calls" ]'
STUB_DRIFT="" devrun update
check "dev link: update skips the release install" 'grep -q "^gh-optivem: dev install" <<<"$out" && ! grep -q "warning" <<<"$out" && [ ! -f "$tmp/gh-calls" ]'
rm -f "$tmp/ghdata/extensions/gh-optivem"
devrun gh-optivem --check
check "dev by --version only: status dev, path unknown" 'grep -qx "gh_optivem_status=dev" <<<"$out" && grep -qx "gh_optivem_path=unknown" <<<"$out"'
mkdir -p "$tmp/ghdata/extensions/gh-optivem"   # a release install's folder, not a link
sed -i 's/dev-abc1234/v1.7.2/' "$tmp/devbin/gh"
devrun gh-optivem --check
check "no link, no dev version: still missing" 'grep -qx "gh_optivem_status=missing" <<<"$out"'
unset GH_DATA_DIR

echo "version: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
