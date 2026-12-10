#!/usr/bin/env bash
# Tests for version.sh keeping gh-optivem current (optivem/claude-skills#501) with a stubbed `gh` and `curl` (on PATH):
# `version.sh gh-optivem` installs it when missing, upgrades it when stale, says when it is current, and turns a failure
# (or no gh at all) into a warning line with exit 0; the session-start hook does the same at most once an hour, stays
# silent when gh-optivem is current, and does nothing when pluginAutoUpdate is false; `version.sh gh-optivem --check`
# says missing, stale, current or unknown without changing anything. No network.
# Run: bash scripts/tests/version-gh-optivem.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export TMPDIR="$tmp/t"; mkdir -p "$TMPDIR"
export GH_DATA_DIR="$tmp/ghdata"; mkdir -p "$GH_DATA_DIR"   # never the developer's own gh extensions dir (a dev link, optivem/claude-skills#611)
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }

# gh stub: `extension list` prints $STUB_DIR/list (empty: not installed), `extension upgrade` prints $STUB_DIR/upgrade
# (exit 1 when $STUB_DIR/upgrade-fail exists), `extension install` records the call and fills the list.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$1 $2" in
  "extension list") cat "$STUB_DIR/list" 2>/dev/null; exit 0 ;;
  "extension upgrade") echo upgrade >> "$STUB_DIR/calls"; cat "$STUB_DIR/upgrade"; [ ! -f "$STUB_DIR/upgrade-fail" ] ;;
  "extension install") echo "install $3" >> "$STUB_DIR/calls"; printf 'gh optivem\toptivem/gh-optivem\tv1.7.1\n' > "$STUB_DIR/list"; exit 0 ;;
  "api repos/optivem/gh-optivem/releases/latest") [ ! -f "$STUB_DIR/api-fail" ] || exit 1; echo v1.7.2; exit 0 ;;
  *) echo "gh stub: unexpected $*" >&2; exit 1 ;;
esac
SH
printf '#!/usr/bin/env bash\nexit 7\n' > "$tmp/bin/curl"   # offline: the plugin check finds no newer version
chmod +x "$tmp/bin/gh" "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH"

reset() { rm -f "$STUB_DIR"/* "$TMPDIR/optivem-gh-optivem-checked"; }
installed() { printf 'gh optivem\toptivem/gh-optivem\t%s\n' "$1" > "$STUB_DIR/list"; }

# Stale: upgraded, old → new.
reset; installed v1.7.0; echo "[optivem]: upgraded from v1.7.0 to v1.7.1" > "$STUB_DIR/upgrade"
out="$(bash "$scripts/version.sh" gh-optivem)"; rc=$?
check "stale: upgraded line" '[ "$out" = "gh-optivem: v1.7.0 → v1.7.1" ] && [ $rc -eq 0 ]'

# Current: up to date with the version.
reset; installed v1.7.1; echo "[optivem]: already up to date" > "$STUB_DIR/upgrade"
out="$(bash "$scripts/version.sh" gh-optivem)"
check "current: up to date line" '[ "$out" = "gh-optivem: up to date (v1.7.1)" ]'

# Missing: installed from optivem/gh-optivem.
reset
out="$(bash "$scripts/version.sh" gh-optivem)"
check "missing: installed line" '[ "$out" = "gh-optivem: installed v1.7.1" ]'
check "missing: install called with the repo" 'grep -qx "install optivem/gh-optivem" "$STUB_DIR/calls"'

# Upgrade fails: a warning, exit 0.
reset; installed v1.7.0; echo "HTTP 503" > "$STUB_DIR/upgrade"; : > "$STUB_DIR/upgrade-fail"
out="$(bash "$scripts/version.sh" gh-optivem)"; rc=$?
check "failure: warning line, exit 0" '[[ "$out" == "gh-optivem: warning: "*"HTTP 503" ]] && [ $rc -eq 0 ]'

# No gh: a warning, exit 0.
reset
nogh="/usr/bin:/bin"
if PATH="$nogh" command -v gh >/dev/null 2>&1; then
  echo "skip: gh is in /usr/bin or /bin, so 'no gh' cannot be simulated"
else
  out="$(PATH="$nogh" bash "$scripts/version.sh" gh-optivem)"; rc=$?
  check "no gh: warning line, exit 0" '[[ "$out" == "gh-optivem: warning: gh is not installed"* ]] && [ $rc -eq 0 ]'
fi

# Session-start hook: a stale gh-optivem is upgraded and named in the message.
reset; installed v1.7.0; echo "[optivem]: upgraded from v1.7.0 to v1.7.1" > "$STUB_DIR/upgrade"
out="$(cd "$tmp" && bash "$scripts/version.sh" --check --hook)"
check "hook: upgrade named in the message" '[[ "$out" == *"gh-optivem: v1.7.0 → v1.7.1."* ]]'
# Within the hour: not run again.
out="$(cd "$tmp" && bash "$scripts/version.sh" --check --hook)"
check "hook: once an hour" '[ "$(grep -c upgrade "$STUB_DIR/calls")" -eq 1 ] && [ -z "$out" ]'

# Hook with gh-optivem current: silent.
reset; installed v1.7.1; echo "[optivem]: already up to date" > "$STUB_DIR/upgrade"
out="$(cd "$tmp" && bash "$scripts/version.sh" --check --hook)"
check "hook: current stays silent" '[ -z "$out" ] && grep -q upgrade "$STUB_DIR/calls"'

# Hook with pluginAutoUpdate false: gh-optivem is not touched.
reset; installed v1.7.0; echo "[optivem]: upgraded from v1.7.0 to v1.7.1" > "$STUB_DIR/upgrade"
echo '{"pluginAutoUpdate": false}' > "$HOME/.claude/optivem.json"
out="$(cd "$tmp" && bash "$scripts/version.sh" --check --hook)"
check "hook: pinned leaves gh-optivem alone" '[ ! -f "$STUB_DIR/calls" ] && [ -z "$out" ]'
rm -f "$HOME/.claude/optivem.json"

# version.sh (no arguments, /optivem:version) also prints gh-optivem's installed and latest version (optivem/claude-skills#507).
# git and curl answer main's commit and manifest; the version check itself is not under test here.
printf '#!/usr/bin/env bash\necho "0123456789012345678901234567890123456789\trefs/heads/main"\n' > "$tmp/bin/git"
printf '#!/usr/bin/env bash\necho "{\\"version\\":\\"9.9.9\\"}"\n' > "$tmp/bin/curl"
chmod +x "$tmp/bin/git" "$tmp/bin/curl"
reset; installed v1.7.1
out="$(bash "$scripts/version.sh")"
check "version: gh-optivem installed and latest" 'grep -qx "gh_optivem=v1.7.1" <<<"$out" && grep -qx "gh_optivem_latest=v1.7.2" <<<"$out" && grep -qx "latest=9.9.9" <<<"$out"'
reset
out="$(bash "$scripts/version.sh")"
check "version: gh-optivem not installed" 'grep -qx "gh_optivem=none" <<<"$out"'
reset; installed v1.7.1; : > "$STUB_DIR/api-fail"
out="$(bash "$scripts/version.sh")"; rc=$?
check "version: latest release unreadable is empty, not an error" 'grep -qx "gh_optivem_latest=" <<<"$out" && [ $rc -eq 0 ]'

# version.sh gh-optivem --check (read-only, /optivem:setup, optivem/claude-skills#449): missing, stale, current, unknown.
reset
out="$(bash "$scripts/version.sh" gh-optivem --check)"
check "gh-optivem --check: missing" 'grep -qx "gh_optivem_status=missing" <<<"$out" && [ ! -f "$STUB_DIR/calls" ]'
reset; installed v1.7.1
out="$(bash "$scripts/version.sh" gh-optivem --check)"
check "gh-optivem --check: stale (v1.7.1 < v1.7.2)" 'grep -qx "gh_optivem_status=stale" <<<"$out" && [ ! -f "$STUB_DIR/calls" ]'
reset; installed v1.7.2
out="$(bash "$scripts/version.sh" gh-optivem --check)"
check "gh-optivem --check: current" 'grep -qx "gh_optivem_status=current" <<<"$out"'
reset; installed v1.7.1; : > "$STUB_DIR/api-fail"
out="$(bash "$scripts/version.sh" gh-optivem --check)"
check "gh-optivem --check: latest unreadable is unknown" 'grep -qx "gh_optivem_status=unknown" <<<"$out"'

echo "version-gh-optivem: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
