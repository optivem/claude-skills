#!/usr/bin/env bash
# Is a ticket still waiting on a release? (optivem/claude-skills#209)
# Usage: not-before.sh [-C <dir>] [<owner/repo>] [<version>]   compare <version> with the repo's released version
#        <issue body> | not-before.sh [-C <dir>]  read it from the body's `Not before: [<owner/repo>] <version>` line
# The released version is the repo's latest GitHub release, else its highest semver tag, else the version file of
# the clone (.claude-plugin/plugin.json, package.json or VERSION). The repo is <owner/repo> when given (a version of
# another repo, e.g. `Not before: optivem/gh-optivem 1.7.0`, optivem/claude-skills#595; its version file is read
# only when it is the clone's repo), else the clone's origin remote (-C, default: the current directory). REST only.
# Prints one line: nothing (no marker), `released <version> (latest <current>)` or
# `waiting on release <version> (latest <current|none>)`.
#
# Exit codes: 0 no marker or released, 1 waiting on the release, 2 bad arguments, 5 the repo isn't attached to
# this session (cloud session): attach it.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,4p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

dir=.
if [ "${1:-}" = -C ]; then [ $# -ge 2 ] || usage; dir="$2"; shift 2; fi
case "${1:-}" in -h|--help) usage ;; esac
[ $# -le 2 ] || usage

semver_re='v?[0-9]+(\.[0-9]+){0,2}(-[0-9A-Za-z.-]+)?'
repo_re='[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+'
other=""
if [ $# -eq 2 ]; then
  [[ "$1" =~ ^${repo_re}$ ]] || { echo "optivem: '$1' is not a repo (owner/repo)" >&2; exit 2; }
  other="$1"; want="$2"
elif [ $# -eq 1 ]; then
  want="$1"
else
  # The first `Not before: [<owner/repo>] <version>` line (optional list dash, bold or v prefix; case-insensitive).
  line="$(tr -d '\r' | sed -nE "s#^[[:space:]]*(- )?(\*\*)?[Nn]ot [Bb]efore:?(\*\*)?:?[[:space:]]*\`?(($repo_re)[[:space:]]+\`?)?($semver_re)\`?.*\$#\5 \6#p" | head -n1)"
  [ -n "$line" ] || exit 0
  other="${line%% *}"; want="${line#* }"
fi
[[ "$want" =~ ^${semver_re}$ ]] || { echo "optivem: '$want' is not a version (e.g. 3.0.0)" >&2; exit 2; }
want="${want#v}"

# -1, 0 or 1 as $1 is lower than, equal to or higher than $2 (semver: a pre-release is lower than its release).
cmp() {
  local a="${1#v}" b="${2#v}" ac bc ap bp i x y
  ac="${a%%-*}"; bc="${b%%-*}"
  ap=""; bp=""; [ "$ac" = "$a" ] || ap="${a#*-}"; [ "$bc" = "$b" ] || bp="${b#*-}"
  IFS=. read -r -a A <<<"$ac"; IFS=. read -r -a B <<<"$bc"
  for i in 0 1 2; do
    x="${A[$i]:-0}"; y="${B[$i]:-0}"
    [ "$((10#$x))" -eq "$((10#$y))" ] || { [ "$((10#$x))" -lt "$((10#$y))" ] && echo -1 || echo 1; return; }
  done
  if [ "$ap" = "$bp" ]; then echo 0
  elif [ -z "$ap" ]; then echo 1
  elif [ -z "$bp" ]; then echo -1
  elif [[ "$ap" < "$bp" ]]; then echo -1
  else echo 1; fi
}

own="$(repo_of "$dir" 2>/dev/null || true)"
if [ -n "$other" ]; then repo="$other"
else repo="$own"; [ -n "$repo" ] || die "could not resolve the repo of '$dir' from its origin remote"; fi
gherr="$(mktemp)"; trap 'rm -f "$errf" "$gherr"' EXIT
# ghs, quiet on a miss (no release: 404), but a repo not attached to the session still exits 5 with its message.
gh_or_5() {
  local out rc=0
  out="$(ghs "$@" 2>"$gherr")" || rc=$?
  [ "$rc" -ne 5 ] || { cat "$gherr" >&2; exit 5; }
  [ "$rc" -eq 0 ] || return 1
  printf '%s\n' "$out"
}

current="$(gh_or_5 api "repos/$repo/releases/latest" --jq .tag_name || true)"
if [ -z "$current" ]; then
  best=""
  while IFS= read -r t; do
    [[ "$t" =~ ^${semver_re}$ ]] || continue
    if [ -z "$best" ] || [ "$(cmp "$t" "$best")" = 1 ]; then best="$t"; fi
  done < <(gh_or_5 api --paginate "repos/$repo/tags?per_page=100" --jq '.[].name' || true)
  current="$best"
fi
if [ -z "$current" ] && [ "$repo" = "$own" ]; then
  for f in .claude-plugin/plugin.json package.json; do
    [ -f "$dir/$f" ] || continue
    current="$(jqr '.version // empty' "$dir/$f" 2>/dev/null || true)"; [ -z "$current" ] || break
  done
  [ -n "$current" ] || [ ! -f "$dir/VERSION" ] || current="$(head -n1 "$dir/VERSION" | tr -d '\r[:space:]')"
fi
current="${current#v}"

if [ -n "$current" ] && [[ "$current" =~ ^${semver_re}$ ]] && [ "$(cmp "$current" "$want")" != -1 ]; then
  echo "released $want (latest $current)"
  exit 0
fi
echo "waiting on release $want (latest ${current:-none})"
exit 1
