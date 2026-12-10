#!/usr/bin/env bash
# Tests for the setup drift check on a plugin update (optivem/claude-skills#582): `version.sh update` prints the new
# copy's `preflight.sh --drift` lines (none when nothing is needed), and the session-start hook (unattended) only
# reports them under "Needs your attention" and writes nothing. No network: claude, gh and curl are stubbed on PATH.
# Also: a gh-optivem linked from a local clone is reported as dev, never missing, and not installed over (optivem/claude-skills#611).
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
cp "$src/scripts/version.sh" "$src/scripts/config.sh" "$cache/scripts/"; cp -r "$src/config/." "$cache/config/"
printf '{"version":"2.0.0","repository":"https://github.com/o/r"}\n' > "$cache/.claude-plugin/plugin.json"
cat > "$new/scripts/preflight.sh" <<'SH'
#!/usr/bin/env bash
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
