#!/usr/bin/env bash
# Set up a fresh workspace for a headless dashboard build (optivem/claude-skills#638): the tools and the scope.json repos
# side by side, as on a developer machine, so dashboard.sh works on a build server (e.g. Cloudflare Pages) or any new machine.
# Usage: dashboard-setup.sh --into <dir> [-C <home repo>] [--owner <owner>] [--repo <name>]...
#   --into <dir>   the workspace to set up (created): <dir>/bin gets missing tools, <dir>/root the repos
#   -C <dir>       the home repo, the one with scope.json (default: the current repo)
#   --owner <x>    the owner of scope.json's bare repo names (default: the owner of the home repo's origin remote)
#   --repo <name>  only these scope.json repos (repeatable; each must be in scope.json); default: all of them
# Tools: jq and gh when missing from PATH, pinned Linux x86_64 builds downloaded into <dir>/bin (a build image may lack
#   them); elsewhere a missing tool is an error. Versions: OPTIVEM_JQ_VERSION, OPTIVEM_GH_VERSION.
# Repos: the home repo is copied with its .git (its settings and scope.json come along); every other repo is cloned with gh,
#   shallow and blob-less (the plugin reads only .claude/ settings and the origin remote). GH_TOKEN, or gh's own login,
#   must read every repo.
# Prints `bin <dir>/bin` and `home <dir>/root/<home>`: put bin first on PATH, then run dashboard.sh -C <home>.
# Exit codes: 0 ready, 1 a tool, scope.json, the copy or a clone failed (message on stderr), 2 bad arguments.
set -uo pipefail
usage() { sed -n '4,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die() { echo "optivem: dashboard-setup: $*" >&2; exit 1; }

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
  curl -fsSL -o "$into/bin/jq" "https://github.com/jqlang/jq/releases/download/jq-$jq_version/jq-linux-amd64" \
    && chmod +x "$into/bin/jq" || die "could not download jq $jq_version"
fi
if ! command -v gh >/dev/null; then
  $linux || die "gh is not installed; install it (https://cli.github.com)"
  echo "optivem: dashboard-setup: installing gh $gh_version" >&2
  curl -fsSL "https://github.com/cli/cli/releases/download/v$gh_version/gh_${gh_version}_linux_amd64.tar.gz" | tar -xz -C "$into" \
    && mv "$into/gh_${gh_version}_linux_amd64/bin/gh" "$into/bin/gh" && rm -rf "$into/gh_${gh_version}_linux_amd64" \
    || die "could not download gh $gh_version"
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
  gh repo clone "$ref" "$into/root/$name" -- --depth 1 --filter=blob:none --quiet \
    || die "could not clone $ref (does GH_TOKEN read it?)"
done <<<"$names"

echo "bin $into/bin"
echo "home $into/root/$self"
