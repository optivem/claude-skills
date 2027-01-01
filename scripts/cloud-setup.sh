#!/usr/bin/env bash
# The plugin's part of a cloud environment's setup script (optivem/claude-skills#617): one line there,
#   bash ~/.claude/plugins/marketplaces/claude-skills/scripts/cloud-setup.sh || true
# then the rest lives in git, where it can be fixed and reviewed:
#   1. gh-optivem: `gh extension install optivem/gh-optivem` fails in a cloud session (HTTP 403 on the releases API:
#      the session's GitHub proxy serves the API only for repositories attached to the session). So this finds the
#      latest release tag with an anonymous `git ls-remote` (pre-release tags skipped), clones that tag, builds it with
#      Go, and puts it where `gh extension install` puts a release binary (the binary plus a manifest.yml naming
#      optivem/gh-optivem and the tag), so `gh extension list`, `version.sh` and `gh optivem --version` see the
#      release, not a `dev` build. Skipped when gh-optivem is installed and new enough (`gh-optivem.sh check`); an older
#      copy, and a locally linked one (no repo in `gh extension list`), is replaced.
#   2. Each repo's own setup: every repo checkout in the given folders (default: the current folder, where the
#      environment's setup script starts, and its subfolders) that has `.claude/cloud-setup.sh` gets it run, from the
#      repo's root (e.g. a .NET repo installs its SDK there). A failing repo script doesn't stop the others.
#
#   3. `draft <clone> [--write]` (optivem/claude-skills#712, for /optivem:setup; not part of the environment's run):
#      drafts the repo's own `.claude/cloud-setup.sh` from its build files, the toolchains its gate needs as
#      `preflight.sh --needs` detects them (dotnet, java, node, go, python; docker is named in a comment, it can't run in a cloud
#      session), each with preflight's install line (at the version the repo pins), run when `command -v` doesn't find it,
#      and the download hosts the environment must allow. Prints the script; with --write, writes it to <clone>/.claude/ when
#      that file is missing (an existing one is never overwritten: `cloud-setup: ... exists, left as it is`).
#      No toolchain found: one `cloud-setup: ... nothing to draft` line, nothing written.
#
# Usage: cloud-setup.sh [<dir>...]     both steps
#        cloud-setup.sh gh-optivem      only step 1
#        cloud-setup.sh draft <clone> [--write]
# Prints one `cloud-setup: ...` line per step; exit 0 when every step worked, 1 when one failed (each failure names
# what failed). Tested by scripts/tests/cloud-setup.test.sh (gh, git and go stubbed).
set -uo pipefail

repo_url="${OPTIVEM_GH_OPTIVEM_URL:-https://github.com/optivem/gh-optivem}"
ext_dir="${XDG_DATA_HOME:-$HOME/.local/share}/gh/extensions/gh-optivem"
failed=0
fail() { echo "cloud-setup: $*" >&2; failed=1; }
OPTIVEM_GH_LIB_ONLY=1 . "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

gh_optivem() {
  local list tag work ver why
  command -v gh >/dev/null 2>&1 || { fail "gh-optivem not installed: gh is not on PATH"; return; }
  list="$(gh extension list 2>&1 | tr -d '\r')" || { fail "gh-optivem not installed: 'gh extension list' failed: $(tail -n1 <<<"$list")"; return; }
  if awk -F'\t' '$2 == "optivem/gh-optivem" {f=1} END {exit !f}' <<<"$list"; then
    ver="$(awk -F'\t' '$2 == "optivem/gh-optivem" {print $3}' <<<"$list")"
    if why="$(bash "$(dirname "${BASH_SOURCE[0]}")/gh-optivem.sh" check 2>&1)"; then
      echo "cloud-setup: gh-optivem already installed ($ver)"; return
    fi
    why="${why#optivem: }"; echo "cloud-setup: replacing gh-optivem $ver: ${why%%; fix:*}"   # kept until the new one is built
  elif grep -q '^gh optivem' <<<"$list"; then
    OPTIVEM_GH_TIMEOUT=0 gh_t extension remove optivem >/dev/null 2>&1 || { fail "gh-optivem not installed: could not remove the locally linked copy ('gh extension remove optivem')"; return; }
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

draft() { # <clone> [--write]
  local clone="${1:-}" write=false bin needs t line pins pin hosts="" body="" docker=false f nl=$'\n'
  [ "${2:-}" = --write ] && write=true
  [ -n "$clone" ] && { [ "$#" = 1 ] || { [ "$#" = 2 ] && $write; }; } || { echo "Usage: cloud-setup.sh draft <clone> [--write]" >&2; exit 2; }
  # Host probes are skipped (OPTIVEM_PROBE_CURL=true): the draft only needs the toolchains, their install lines and hosts.
  needs="$(OPTIVEM_PROBE_CURL=true bash "$(dirname "${BASH_SOURCE[0]}")/preflight.sh" --needs "$clone" 2>/dev/null)" \
    || { fail "draft: $clone is not a git clone"; return; }
  pins="$(grep '^pin ' <<<"$needs" || true)"
  while read -r _ t _ line; do
    [ -n "$t" ] || continue
    if [ "$t" = docker ]; then docker=true; continue; fi
    pin="$(awk -v t="$t" '$2 == t {print $3 " (" $4 ")"; exit}' <<<"$pins")"
    hosts="$hosts $(awk -v t="toolchain:$t" '$1 == "host" && $4 == t {printf "%s ", $2}' <<<"$needs")"
    bin="$t"; [ "$t" = python ] && bin=python3
    body+="$nl# $t${pin:+, the repo pins $pin}${nl}command -v $bin >/dev/null 2>&1 || { $line; }$nl"
  done < <(grep '^toolchain ' <<<"$needs" || true)
  f="$clone/.claude/cloud-setup.sh"
  [ -n "$body" ] || { echo "cloud-setup: $clone: no toolchain to install, nothing to draft"; return; }
  $docker && body+="$nl# docker: the repo has compose files, but Docker can't run in a cloud session; its system tests run in CI.$nl"
  hosts="$(tr ' ' '\n' <<<"$hosts" | sed '/^$/d' | sort -u | paste -sd' ' -)"
  body="#!/usr/bin/env bash
# This repo's own cloud session setup, drafted by /optivem:setup from its build files (optivem/claude-skills#712).
# The cloud environment's setup script runs it from the repo root through the plugin's scripts/cloud-setup.sh;
# edit and review it like code. The environment's network settings must allow: ${hosts:-no extra host}.
set -euo pipefail
$body"
  if ! $write; then printf '%s' "$body"; return; fi
  if [ -e "$f" ]; then echo "cloud-setup: $f exists, left as it is"; return; fi
  mkdir -p "$clone/.claude" && printf '%s' "$body" > "$f" && chmod +x "$f" || { fail "draft: could not write $f"; return; }
  echo "cloud-setup: wrote $f"
}

case "${1:-}" in
  draft) shift; draft "$@" ;;
  gh-optivem) [ "$#" = 1 ] || { echo "Usage: cloud-setup.sh [<dir>...] | cloud-setup.sh gh-optivem | cloud-setup.sh draft <clone> [--write]" >&2; exit 2; }; gh_optivem ;;
  -h|--help) sed -n '2,/^set -uo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
  *) gh_optivem; if [ "$#" = 0 ]; then repo_scripts .; else repo_scripts "$@"; fi ;;
esac
exit "$failed"
