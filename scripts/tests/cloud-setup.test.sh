#!/usr/bin/env bash
# Tests for cloud-setup.sh (optivem/claude-skills#617) with `gh`, `git` and `go` stubbed on PATH: gh-optivem is built
# from the latest non-pre-release tag and installed as a release binary with its manifest; an installed copy is left
# alone, one older than the plugin needs is replaced; a locally linked copy is replaced; no tag or no Go fails loudly (exit 1); each repo's .claude/cloud-setup.sh
# runs from its root, and one failing doesn't stop the others. No network. Finishes when `rm` on PATH is itself a wrapper
# script (a sandbox's guard, optivem/claude-skills#725): the tool wrappers resolve real binaries.
# Run: bash scripts/tests/cloud-setup.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
# The cleanup never waits: no stdin (a guard that refuses rm may prompt) and a message when it can't remove the dir
# (optivem/claude-skills#719).
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" </dev/null 2>/dev/null || echo "cloud-setup.test: could not remove $tmp (refused?); remove it by hand" >&2' EXIT
export HOME="$tmp/home" XDG_DATA_HOME="$tmp/data"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

# gh stub: `extension list` prints $STUB_DIR/list, or the installed manifest's repo and tag; `extension remove` records it.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
m="$XDG_DATA_HOME/gh/extensions/gh-optivem/manifest.yml"
case "$1 $2" in
  "extension list")
    if [ -f "$STUB_DIR/list" ]; then cat "$STUB_DIR/list"
    elif [ -f "$m" ]; then printf 'gh optivem\toptivem/gh-optivem\t%s\n' "$(sed -n 's/^tag: //p' "$m")"; fi ;;
  "optivem --version") echo "gh-optivem $(sed -n 's/^tag: //p' "$m")" ;;
  "extension remove") echo "remove $3" >> "$STUB_DIR/calls"; rm -f "$STUB_DIR/list" ;;
  *) echo "gh stub: unexpected $*" >&2; exit 1 ;;
esac
SH
# git stub: ls-remote prints $STUB_DIR/tags; clone makes the target folder and records the branch.
cat > "$tmp/bin/git" <<'SH'
#!/usr/bin/env bash
args=" $* "
case "$args" in
  *" ls-remote "*) cat "$STUB_DIR/tags" 2>/dev/null ;;
  *" clone "*) dest="${@: -1}"; mkdir -p "$dest"; b="$(sed -n 's/.* --branch \([^ ]*\) .*/\1/p' <<<"$args")"; echo "clone $b" >> "$STUB_DIR/calls" ;;
  *) echo "git stub: unexpected $*" >&2; exit 1 ;;
esac
SH
# go stub: build writes the -o file and records the ldflags.
cat > "$tmp/bin/go" <<'SH'
#!/usr/bin/env bash
echo "go $*" >> "$STUB_DIR/calls"; printf '#!/bin/sh\necho built\n' > gh-optivem
SH
chmod +x "$tmp/bin/"*
# PATH holds only the stubs and the tools the script needs (wrapped), so a Go installed on the machine never shows.
mkdir -p "$tmp/tools"
# Each tool wrapper runs the file PATH resolves the tool to (`type -P`: a shell function named rm, as a sandbox defines, would
# make `exec rm` call this wrapper again; a guard script stays in the way, so a refusing rm still refuses). A
# resolved wrapper script runs with the original PATH, so what it calls resolves outside these wrappers (optivem/claude-skills#725).
orig_path="$PATH"
for t in bash sh env sed grep sort cat mkdir rm mv cp mktemp tail head dirname basename tr chmod find ls awk cut uniq tee wc touch pwd readlink; do
  p="$(type -P "$t" 2>/dev/null)"; [ -n "$p" ] && [ ! -e "$tmp/tools/$t" ] || continue
  if [ "$(head -c2 "$p" 2>/dev/null)" = '#!' ]; then
    printf '#!/bin/sh\nPATH="%s" exec "%s" "$@"\n' "$orig_path" "$p" > "$tmp/tools/$t"
  else
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$p" > "$tmp/tools/$t"
  fi
  chmod +x "$tmp/tools/$t"
done
export PATH="$tmp/bin:$tmp/tools"
ext="$XDG_DATA_HOME/gh/extensions/gh-optivem"
# A sandbox's rm guard defined as an exported shell function: `command -v rm` then names the function, and a wrapper that
# ran `exec rm` called itself forever. The nested run of this file must get past the first reset and install.
tmo="$(PATH="$orig_path" command -v timeout)"
if [ -z "${OPTIVEM_RM_GUARD_NESTED:-}" ] && [ -n "$tmo" ]; then
  out="$(OPTIVEM_RM_GUARD_NESTED=1 PATH="$orig_path" "$tmo" 120 bash -c 'rm() { command rm "$@"; }; export -f rm; exec bash "$0"' "$0" </dev/null 2>&1)"; rc=$?
  check "finishes when rm is a shell function (a sandbox's guard, optivem/claude-skills#725)" '[ "$rc" = 0 ] && grep -q " 0 failed" <<<"$out"'
fi
reset() { rm -rf "$STUB_DIR"/* "$XDG_DATA_HOME"; printf 'abc\trefs/tags/v1.9.1\nabd\trefs/tags/v1.17.2\nabe\trefs/tags/v1.17.2-rc.351\nabf\trefs/tags/v1.20.0-rc.1\n' > "$STUB_DIR/tags"; }

reset
out="$(bash "$scripts/cloud-setup.sh" gh-optivem 2>&1)"; rc=$?
check "fresh install exits 0" '[ "$rc" = 0 ]'
check "fresh install says the tag" 'grep -q "gh-optivem v1.17.2 installed" <<<"$out"'
check "clones the latest non-pre-release tag" 'grep -qx "clone v1.17.2" "$STUB_DIR/calls"'
check "stamps the version into the build" 'grep -q "version.Version=1.17.2 " "$STUB_DIR/calls"'
check "binary is installed" '[ -x "$ext/gh-optivem" ]'
check "manifest names the repo and tag" 'grep -qx "owner: optivem" "$ext/manifest.yml" && grep -qx "tag: v1.17.2" "$ext/manifest.yml"'
# The nested run (behind a wrapper rm guard) only needs to get past the first reset and install.
if [ -n "${OPTIVEM_RM_GUARD_NESTED:-}" ]; then echo "cloud-setup.test.sh (nested): $pass passed, $fail failed"; [ "$fail" = 0 ]; exit; fi

rm -f "$STUB_DIR/calls"
out="$(bash "$scripts/cloud-setup.sh" gh-optivem 2>&1)"; rc=$?
check "installed copy: exit 0" '[ "$rc" = 0 ]'
check "installed copy: says so, builds nothing" 'grep -q "already installed (v1.17.2)" <<<"$out" && [ ! -f "$STUB_DIR/calls" ]'

sed -i 's/^tag: .*/tag: v1.7.0/' "$ext/manifest.yml"
out="$(bash "$scripts/cloud-setup.sh" gh-optivem 2>&1)"; rc=$?
check "a copy older than the minimum is replaced by the latest release" '[ "$rc" = 0 ] && grep -q "replacing gh-optivem v1.7.0: gh-optivem 1.7.0 is installed, but .* or newer is needed$" <<<"$out" && grep -q "gh-optivem v1.17.2 installed" <<<"$out" && grep -qx "tag: v1.17.2" "$ext/manifest.yml"'
sed -i 's/^tag: .*/tag: v1.7.0/' "$ext/manifest.yml"; mv "$STUB_DIR/tags" "$STUB_DIR/tags.off"
out="$(bash "$scripts/cloud-setup.sh" gh-optivem 2>&1)"; rc=$?
check "an old copy that can't be replaced: exit 1, the old one kept" '[ "$rc" = 1 ] && grep -q "no release tag found" <<<"$out" && grep -qx "tag: v1.7.0" "$ext/manifest.yml" && ! grep -qx "remove optivem" "$STUB_DIR/calls"'

reset; printf 'gh optivem\t\t\n' > "$STUB_DIR/list"
out="$(bash "$scripts/cloud-setup.sh" gh-optivem 2>&1)"; rc=$?
check "linked copy is removed and replaced" '[ "$rc" = 0 ] && grep -qx "remove optivem" "$STUB_DIR/calls" && grep -q "v1.17.2 installed" <<<"$out"'

reset; : > "$STUB_DIR/tags"
out="$(bash "$scripts/cloud-setup.sh" gh-optivem 2>&1)"; rc=$?
check "no tag: exit 1 with the reason" '[ "$rc" = 1 ] && grep -q "no release tag found" <<<"$out"'

reset; mv "$tmp/bin/go" "$tmp/go.off"
out="$(OPTIVEM_GO_BIN="$tmp/nogo" bash "$scripts/cloud-setup.sh" gh-optivem 2>&1)"; rc=$?
check "no Go: exit 1 with the reason" '[ "$rc" = 1 ] && grep -q "Go is not installed" <<<"$out"'
mkdir -p "$tmp/gobin"; mv "$tmp/go.off" "$tmp/gobin/go"; reset
out="$(OPTIVEM_GO_BIN="$tmp/gobin" bash "$scripts/cloud-setup.sh" gh-optivem 2>&1)"; rc=$?
check "Go not on PATH: found in the image's Go folder" '[ "$rc" = 0 ] && grep -q "v1.17.2 installed" <<<"$out"'
mv "$tmp/gobin/go" "$tmp/bin/go"

# Repo scripts: a repo with a working script, one with a failing script, a repo without one, a folder that isn't a repo.
reset
w="$tmp/work"; mkdir -p "$w/a/.git" "$w/a/.claude" "$w/b/.git" "$w/b/.claude" "$w/c/.git" "$w/d/.claude"
echo 'pwd > ran' > "$w/a/.claude/cloud-setup.sh"
echo 'exit 3' > "$w/b/.claude/cloud-setup.sh"
echo 'touch ran' > "$w/d/.claude/cloud-setup.sh"
out="$(cd "$w" && bash "$scripts/cloud-setup.sh" 2>&1)"; rc=$?
check "repo script runs from the repo root" '[ "$(cat "$w/a/ran" 2>/dev/null)" = "$w/a" ]'
check "a failing repo script fails the run, naming it" '[ "$rc" = 1 ] && grep -q "b/.claude/cloud-setup.sh failed (exit 3)" <<<"$out"'
check "the others still ran" 'grep -q "a/.claude/cloud-setup.sh done" <<<"$out"'
check "a folder that is not a repo is skipped" '[ ! -f "$w/d/ran" ]'
check "gh-optivem installed in the full run too" 'grep -q "v1.17.2 installed" <<<"$out"'

rm -rf "$w/b"
out="$(bash "$scripts/cloud-setup.sh" "$w" 2>&1)"; rc=$?
check "explicit folder, all green: exit 0" '[ "$rc" = 0 ]'

out="$(bash "$scripts/cloud-setup.sh" "$tmp/empty" 2>&1)"; rc=$?
check "missing folder: exit 1 naming it" '[ "$rc" = 1 ] && grep -q "no such folder" <<<"$out"'

echo "cloud-setup.test.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
