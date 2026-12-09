#!/usr/bin/env bash
# The plugin's part of a cloud environment's setup script (optivem/claude-skills#617): one line there,
#   bash ~/.claude/plugins/marketplaces/claude-skills/scripts/cloud-setup.sh || true
# then the rest lives in git, where it can be fixed and reviewed:
#   1. gh-optivem: `gh extension install optivem/gh-optivem` fails in a cloud session (HTTP 403 on the releases API:
#      the session's GitHub proxy serves the API only for repositories attached to the session). So this finds the
#      latest release tag with an anonymous `git ls-remote` (pre-release tags skipped), clones that tag, builds it with
#      Go, and puts it where `gh extension install` puts a release binary (the binary plus a manifest.yml naming
#      optivem/gh-optivem and the tag), so `gh extension list`, `version.sh` and `gh optivem --version` see the
#      release, not a `dev` build. Skipped when gh-optivem is installed; a locally linked copy (no repo in
#      `gh extension list`) is replaced.
#   2. Each repo's own setup: every repo checkout in the given folders (default: the current folder, where the
#      environment's setup script starts, and its subfolders) that has `.claude/cloud-setup.sh` gets it run, from the
#      repo's root (e.g. a .NET repo installs its SDK there). A failing repo script doesn't stop the others.
#
# Usage: cloud-setup.sh [<dir>...]     both steps
#        cloud-setup.sh gh-optivem      only step 1
# Prints one `cloud-setup: ...` line per step; exit 0 when every step worked, 1 when one failed (each failure names
# what failed). Tested by scripts/tests/cloud-setup.test.sh (gh, git and go stubbed).
set -uo pipefail

repo_url="${OPTIVEM_GH_OPTIVEM_URL:-https://github.com/optivem/gh-optivem}"
ext_dir="${XDG_DATA_HOME:-$HOME/.local/share}/gh/extensions/gh-optivem"
failed=0
fail() { echo "cloud-setup: $*" >&2; failed=1; }

gh_optivem() {
  local list tag work
  command -v gh >/dev/null 2>&1 || { fail "gh-optivem not installed: gh is not on PATH"; return; }
  list="$(gh extension list 2>&1 | tr -d '\r')" || { fail "gh-optivem not installed: 'gh extension list' failed: $(tail -n1 <<<"$list")"; return; }
  if awk -F'\t' '$2 == "optivem/gh-optivem" {f=1} END {exit !f}' <<<"$list"; then
    echo "cloud-setup: gh-optivem already installed ($(awk -F'\t' '$2 == "optivem/gh-optivem" {print $3}' <<<"$list"))"
    return
  fi
  if grep -q '^gh optivem' <<<"$list"; then
    gh extension remove optivem >/dev/null 2>&1 || { fail "gh-optivem not installed: could not remove the locally linked copy ('gh extension remove optivem')"; return; }
  fi
  tag="$(git ls-remote --tags --refs "$repo_url" 'v*' 2>/dev/null | awk -F/ '{print $3}' | grep -v -- - | sort -V | tail -n1)"
  [ -n "$tag" ] || { fail "gh-optivem not installed: no release tag found with 'git ls-remote --tags $repo_url' (offline or host blocked?)"; return; }
  command -v go >/dev/null 2>&1 || PATH="${OPTIVEM_GO_BIN:-/usr/local/go/bin}:$PATH"   # the cloud image keeps Go there
  command -v go >/dev/null 2>&1 || { fail "gh-optivem not installed: Go is not installed (needed to build $tag)"; return; }
  work="$(mktemp -d)" || { fail "gh-optivem not installed: mktemp failed"; return; }
  if ! git -c advice.detachedHead=false clone -q --depth 1 --branch "$tag" "$repo_url" "$work/src" >/dev/null 2>&1; then
    rm -rf "$work"; fail "gh-optivem not installed: 'git clone --branch $tag $repo_url' failed"; return
  fi
  if ! (cd "$work/src" && go build -ldflags "-X github.com/optivem/gh-optivem/internal/kernel/version.Version=${tag#v}" -o gh-optivem . >"$work/build.log" 2>&1); then
    fail "gh-optivem not installed: 'go build' of $tag failed: $(tail -n1 "$work/build.log")"; rm -rf "$work"; return
  fi
  rm -rf "$ext_dir" && mkdir -p "$ext_dir" && cp "$work/src/gh-optivem" "$ext_dir/gh-optivem" && chmod +x "$ext_dir/gh-optivem" \
    && printf 'owner: optivem\nname: gh-optivem\nhost: github.com\ntag: %s\nispinned: false\npath: %s\n' "$tag" "$ext_dir/gh-optivem" > "$ext_dir/manifest.yml" \
    || { rm -rf "$work"; fail "gh-optivem not installed: could not write $ext_dir"; return; }
  rm -rf "$work"
  echo "cloud-setup: gh-optivem $tag installed (built from source)"
}

repo_scripts() {
  local d c found=0
  for d in "$@"; do
    [ -d "$d" ] || { fail "no such folder: $d"; continue; }
    for c in "$d" "$d"/*/; do
      c="${c%/}"
      [ -d "$c/.git" ] && [ -f "$c/.claude/cloud-setup.sh" ] || continue
      found=1
      if (cd "$c" && bash .claude/cloud-setup.sh); then
        echo "cloud-setup: $c/.claude/cloud-setup.sh done"
      else
        fail "$c/.claude/cloud-setup.sh failed (exit $?)"
      fi
    done
  done
  [ "$found" = 1 ] || echo "cloud-setup: no repo with .claude/cloud-setup.sh in: $*"
}

case "${1:-}" in
  gh-optivem) [ "$#" = 1 ] || { echo "Usage: cloud-setup.sh [<dir>...] | cloud-setup.sh gh-optivem" >&2; exit 2; }; gh_optivem ;;
  -h|--help) sed -n '2,/^set -uo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
  *) gh_optivem; if [ "$#" = 0 ]; then repo_scripts .; else repo_scripts "$@"; fi ;;
esac
exit "$failed"
