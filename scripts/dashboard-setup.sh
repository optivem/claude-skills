#!/usr/bin/env bash
# Set up a fresh workspace for a headless dashboard build (optivem/claude-skills#638): the tools and the scope.json repos
# side by side, as on a developer machine, so `gh optivem dashboard` works on a build server (e.g. Cloudflare Pages) or any new machine.
# Usage: dashboard-setup.sh --into <dir> [-C <home repo>] [--owner <owner>] [--repo <name>]...
#   --into <dir>   the workspace to set up (created): <dir>/bin gets missing tools, <dir>/root the repos
#   -C <dir>       the home repo, the one with scope.json (default: the current repo)
#   --owner <x>    the owner of scope.json's bare repo names (default: the owner of the home repo's origin remote)
#   --repo <name>  only these scope.json repos (repeatable; each must be in scope.json); default: all of them
# Tools: jq and gh when missing from PATH, pinned Linux x86_64 builds downloaded into <dir>/bin (a build image may lack
#   them); elsewhere a missing tool is an error. Versions: OPTIVEM_JQ_VERSION, OPTIVEM_GH_VERSION. Each download is
#   checked against a pinned SHA-256 before it is used (optivem/claude-skills#654); a mismatch fails loudly and leaves
#   nothing behind. Another version needs its checksum too: OPTIVEM_JQ_SHA256, OPTIVEM_GH_SHA256 (from the release's
#   checksum file), else the script fails rather than run an unchecked download.
# Repos: the home repo is copied with its .git (its settings and scope.json come along); every other repo is cloned with gh,
#   shallow and blob-less (the plugin reads only .claude/ settings and the origin remote). GH_TOKEN, or gh's own login,
#   must read every repo.
# Prints `bin <dir>/bin` and `home <dir>/root/<home>`: put bin first on PATH, then run `gh optivem dashboard` in <home>. gh-optivem itself is the
#   caller's to install (gh extension install optivem/gh-optivem), so it picks the version and the folder.
# Exit codes: 0 ready, 1 a tool, scope.json, the copy or a clone failed (message on stderr), 2 bad arguments.
set -uo pipefail
usage() { sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die() { echo "optivem: dashboard-setup: $*" >&2; exit 1; }
OPTIVEM_GH_LIB_ONLY=1 . "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

into="" dir=. owner="" want=()
while [ $# -gt 0 ]; do
  case "$1" in
    --into) [ -n "${2:-}" ] || usage; into="$2"; shift 2 ;;
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --owner) [ -n "${2:-}" ] || usage; owner="$2"; shift 2 ;;
    --repo) [ -n "${2:-}" ] || usage; want+=("$2"); shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$into" ] || usage
jq_version="${OPTIVEM_JQ_VERSION:-1.7.1}"
gh_version="${OPTIVEM_GH_VERSION:-2.106.1}"
# The pinned checksums: jq-linux-amd64 of jq 1.7.1 (its sha256sum.txt) and gh_2.106.1_linux_amd64.tar.gz (its checksums.txt).
jq_sha="${OPTIVEM_JQ_SHA256:-}"; [ -n "$jq_sha" ] || [ "$jq_version" != 1.7.1 ] || jq_sha=5942c9b0934e510ee61eb3e30273f1b3fe2590df93933a93d7c58b81d19c8ff5
gh_sha="${OPTIVEM_GH_SHA256:-}"; [ -n "$gh_sha" ] || [ "$gh_version" != 2.106.1 ] || gh_sha=1bbab1a7006c882dcfb729ea48dd592958b0a681b38da26692018f941955266d

# fetch <name> <url> <sha256> <file>: download to <file> and check its SHA-256; on any failure remove it and stop.
fetch() {
  local name="$1" url="$2" want="$3" f="$4" got
  [ -n "$want" ] || die "no pinned SHA-256 for $name; set OPTIVEM_$(tr a-z A-Z <<<"$name")_SHA256 from the release's checksum file"
  curl -fsSL -o "$f" "$url" || { rm -f "$f"; die "could not download $name from $url"; }
  if command -v sha256sum >/dev/null; then got="$(sha256sum "$f" | cut -d' ' -f1)"
  else got="$(shasum -a 256 "$f" | cut -d' ' -f1)"; fi
  if [ "$got" != "$(tr '[:upper:]' '[:lower:]' <<<"$want")" ]; then
    rm -f "$f"
    die "$name download failed its checksum: SHA-256 $got, expected $want ($url); not installed"
  fi
}

home="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || die "'$dir' is not in a git repo"
[ -f "$home/scope.json" ] || die "no scope.json in $home"
mkdir -p "$into/bin" "$into/root" || die "cannot create $into"
into="$(cd "$into" && pwd)"
export PATH="$into/bin:$PATH"

# Tools.
linux=false
[ "$(uname -s)" = Linux ] && [ "$(uname -m)" = x86_64 ] && linux=true
if ! command -v jq >/dev/null; then
  $linux || die "jq is not installed; install it (https://jqlang.org/download/)"
  echo "optivem: dashboard-setup: installing jq $jq_version" >&2
  fetch jq "https://github.com/jqlang/jq/releases/download/jq-$jq_version/jq-linux-amd64" "$jq_sha" "$into/jq.download"
  mv "$into/jq.download" "$into/bin/jq" && chmod +x "$into/bin/jq" || die "could not install jq $jq_version"
fi
if ! command -v gh >/dev/null; then
  $linux || die "gh is not installed; install it (https://cli.github.com)"
  echo "optivem: dashboard-setup: installing gh $gh_version" >&2
  fetch gh "https://github.com/cli/cli/releases/download/v$gh_version/gh_${gh_version}_linux_amd64.tar.gz" "$gh_sha" "$into/gh.tar.gz"
  tar -xzf "$into/gh.tar.gz" -C "$into" && rm -f "$into/gh.tar.gz" \
    && mv "$into/gh_${gh_version}_linux_amd64/bin/gh" "$into/bin/gh" && rm -rf "$into/gh_${gh_version}_linux_amd64" \
    || die "could not install gh $gh_version"
fi

# The repos of scope.json (or the named ones).
all="$(jq -r '.repos[]' "$home/scope.json" | tr -d '\r')" || die "cannot read $home/scope.json (expected {\"repos\": [...]})"
if [ "${#want[@]}" -gt 0 ]; then
  for w in "${want[@]}"; do grep -qx -- "$w" <<<"$all" || die "$w is not in $home/scope.json"; done
  names="$(printf '%s\n' "${want[@]}")"
else
  names="$all"
fi
url="$(git -C "$home" remote get-url origin 2>/dev/null)"
slug="$(sed -nE 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\2#p' <<<"${url%.git}")"
[ -n "$owner" ] || owner="${slug%%/*}"
[ -n "$owner" ] || die "cannot tell the owner of scope.json's repos from $home's origin remote; pass --owner"
self="${slug#*/}"; [ -n "$self" ] || self="${home##*/}"

# The workspace: home and the repos side by side (workspace.sh finds the repos next to home).
rm -rf "${into:?}/root/$self"
cp -R "$home" "$into/root/$self" || die "could not copy $home"
while IFS= read -r n; do
  [ -n "$n" ] || continue
  name="${n##*/}"
  [ "$name" = "$self" ] && continue
  case "$n" in */*) ref="$n" ;; *) ref="$owner/$n" ;; esac
  [ -e "$into/root/$name/.git" ] && continue
  OPTIVEM_GH_TIMEOUT=0 gh_t repo clone "$ref" "$into/root/$name" -- --depth 1 --filter=blob:none --quiet \
    || die "could not clone $ref (does GH_TOKEN read it?)"
done <<<"$names"

echo "bin $into/bin"
echo "home $into/root/$self"
