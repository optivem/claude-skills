#!/usr/bin/env bash
# Is a ticket still waiting on a release? (optivem/claude-skills#209)
# Usage: not-before.sh [-C <dir>] [<owner/repo>] [<version>]   compare <version> with the repo's released version
#        <issue body> | not-before.sh [-C <dir>]  read it from the body's `Not before: [<owner/repo>] <version>` line
#        not-before.sh [-C <dir>] --wait [--interval S] [--timeout S] [<owner/repo>] [<version>]   (or a body on stdin)
# The released version is the repo's latest GitHub release, else its highest semver tag (only prefixed tags: those of
# their one prefix; several prefixes fail, exit 4, naming them, optivem/claude-skills#932), else the version file of
# the clone (.claude-plugin/plugin.json, package.json or VERSION). The repo is <owner/repo> when given (a version of
# another repo, e.g. `Not before: optivem/gh-optivem 1.7.0`, optivem/claude-skills#595; its version file is read
# only when it is the clone's repo), else the clone's origin remote (-C, default: the current directory). REST only.
# A release tag with a prefix (`meta-v1.0.233`) is compared by its version; a latest release whose tag has no readable
# version fails, naming the tag, never `waiting` (optivem/claude-skills#908).
# A date or date-time value (`Not before: 2026-12-17`, `2026-12-17 16:00 UTC`, `2026-12-17T16:00:00Z`; UTC when no zone
# is written) is compared with the current time instead (optivem/claude-skills#851): `released <date> (now <now>)` once it
# has passed, else `waiting until <date> (now <now>)`, exit 1; --wait sleeps until it passes. NOT_BEFORE_NOW (an epoch
# second) fixes the clock for tests.
# Prints one line: nothing (no marker), `released <version> (latest <current>)` or
# `waiting on release <version> (latest <current|none>)`.
#
# --wait (optivem/claude-skills#829): wait until the version is a final release instead of reporting once (the waiting
# side of `--after-release`): re-read every --interval seconds (default 120), print `released ...` and exit 0 once it
# is (at once when it already is: safe to re-run). It only reads; it never starts a workflow (the pipeline starts its
# own release stage). It stops (exit 3, an `optivem: ...` line naming the run or the version) when a release-stage run
# (a workflow named `*release-stage`, not `post-release`) newer than the version's newest RC (`v<version>-rc.N`
# pre-release) failed, or when the version has no RC, no pipeline run (commit, acceptance or release workflow) is
# queued or running, and an acceptance run finished since the wait started. --timeout S (default 21600: 6 hours):
# exit 1 still waiting.
#
# Exit codes: 0 no marker or released, 1 waiting on the release, 2 bad arguments, 3 the release failed or will not
# come (--wait), 4 the latest release's tag has no readable version, or only tags of several prefixes, 5 the repo isn't attached to this session (cloud session): attach it.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,5p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
gh_time_limit

dir=. wait=false interval=120 timeout=21600 pos=()
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --wait) wait=true; shift ;;
    --interval) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; interval="$2"; shift 2 ;;
    --timeout) [[ "${2:-}" =~ ^[0-9]+$ ]] || usage; timeout="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) pos+=("$1"); shift ;;
  esac
done
set -- ${pos[@]+"${pos[@]}"}
[ $# -le 2 ] || usage

date_re='[0-9]{4}-[0-9]{2}-[0-9]{2}([ T][0-9]{2}:[0-9]{2}(:[0-9]{2})?)?([[:space:]]*((UTC|GMT)[+-][0-9]{1,2}(:?[0-9]{2})?|UTC|Z|[+-][0-9]{2}:?[0-9]{2}|[A-Z]{2,5}))?'
semver_re='v?[0-9]+(\.[0-9]+){0,2}(-[0-9A-Za-z.-]+)?'
repo_re='[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+'
other=""
datewant=""
if [ $# -eq 0 ]; then
  # A date-style marker: the first `Not before: <date>` line; else the body goes on to the version parse below.
  input="$(tr -d '\r')"
  datewant="$(sed -nE "s#^[[:space:]]*(- )?(\*\*)?[Nn]ot [Bb]efore:?(\*\*)?:?[[:space:]]*\`?($date_re)\`?([^0-9A-Za-z].*)?\$#\4#p" <<<"$input" | head -n1)"
elif [ $# -eq 1 ] && [[ "$1" =~ ^${date_re}$ ]]; then datewant="$1"
elif [ $# -eq 2 ] && [[ "$2" =~ ^${date_re}$ ]]; then datewant="$2"; fi  # a date is the same for every repo
if [ -n "$datewant" ]; then
  # UTC, Z and a +hh:mm / +hhmm offset are read; any other zone name (CET, PST...) is refused, never dropped.
  [[ "$datewant" =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2})([ T]([0-9:]+))?[[:space:]]*(.*)$ ]]
  tz="${BASH_REMATCH[4]}"; tm="${BASH_REMATCH[3]:-00:00}"
  case "$tz" in
    ""|UTC|Z) tz=UTC ;;
    [+-][0-9][0-9]:[0-9][0-9]|[+-][0-9][0-9][0-9][0-9]) tz="${tz/:/}" ;;
    *) echo "optivem: the zone '$tz' of '$datewant' is not supported: write UTC, Z or an offset like +02:00" >&2; exit 2 ;;
  esac
  at="$(date -d "${BASH_REMATCH[1]} $tm $tz" +%s 2>/dev/null)" || { echo "optivem: '$datewant' is not a date" >&2; exit 2; }
  now_() { local n="${NOT_BEFORE_NOW:-0}"; [ "$n" != 0 ] || n="$(date +%s)"; echo "$n"; }
  stamp_now() { date -u -d "@$(now_)" +%Y-%m-%dT%H:%M:%SZ; }
  if $wait; then
    t0="$(now_)"
    while [ "$(now_)" -lt "$at" ] && [ $(( $(now_) - t0 + interval )) -le "$timeout" ]; do
      ${OPTIVEM_SLEEP:-sleep} "$interval"; [ -z "${NOT_BEFORE_NOW:-}" ] || NOT_BEFORE_NOW=$(( NOT_BEFORE_NOW + interval ))
    done
  fi
  if [ "$(now_)" -ge "$at" ]; then echo "released $datewant (now $(stamp_now))"; exit 0; fi
  echo "waiting until $datewant (now $(stamp_now))"; exit 1
fi
if [ $# -eq 2 ]; then
  [[ "$1" =~ ^${repo_re}$ ]] || { echo "optivem: '$1' is not a repo (owner/repo)" >&2; exit 2; }
  other="$1"; want="$2"
elif [ $# -eq 1 ]; then
  want="$1"
else
  # The first `Not before: [<owner/repo>] <version>` line (optional list dash, bold or v prefix; case-insensitive).
  line="$(sed -nE "s#^[[:space:]]*(- )?(\*\*)?[Nn]ot [Bb]efore:?(\*\*)?:?[[:space:]]*\`?(($repo_re)[[:space:]]+\`?)?($semver_re)\`?.*\$#\5 \6#p" <<<"${input:-}" | head -n1)"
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

# The version a release tag carries, without a leading v or prefix (empty: none readable). A prefixed version needs
# a dot, so a dated or numbered name (nightly-2) is not read as one.
tag_version() {
  if [[ "$1" =~ ^${semver_re}$ ]]; then echo "${1#v}"
  elif [[ "$1" =~ [-_/@]v?([0-9]+\.[0-9]+(\.[0-9]+)?(-[0-9A-Za-z.-]+)?)$ ]]; then echo "${BASH_REMATCH[1]}"; fi
}

# The repo's released version, without a leading v (empty: none found).
latest_version() {
current="$(gh_or_5 api "repos/$repo/releases/latest" --jq .tag_name || true)"
if [ -n "$current" ]; then
  local tag="$current"
  current="$(tag_version "$tag")"
  [ -n "$current" ] || { echo "optivem: the latest release of $repo has the tag '$tag', which has no readable version" >&2; exit 4; }
fi
if [ -z "$current" ]; then
  best=""
  local t v p
  local -A top=() top_tag=()   # per prefix of a prefixed tag: its highest version and that version's tag
  while IFS= read -r t; do
    v="$(tag_version "$t")"
    [ -n "$v" ] || continue
    if [[ "$t" =~ ^${semver_re}$ ]]; then
      if [ -z "$best" ] || [ "$(cmp "$v" "$best")" = 1 ]; then best="$v"; fi
    else
      p="${t%"$v"}"; p="${p%v}"
      if [ -z "${top[$p]:-}" ] || [ "$(cmp "$v" "${top[$p]}")" = 1 ]; then top[$p]="$v"; top_tag[$p]="$t"; fi
    fi
  done < <(gh_or_5 api --paginate "repos/$repo/tags?per_page=100" --jq '.[].name' || true)
  # No unprefixed version tag: the one prefix there is; several are several components, and the marker names none.
  if [ -z "$best" ] && [ "${#top[@]}" -gt 1 ]; then
    echo "optivem: $repo has no release and version tags of several prefixes, which can't be compared: $(printf "'%s'\n" "${top_tag[@]}" | sort | paste -sd' ' -)" >&2
    exit 4
  fi
  if [ -z "$best" ] && [ "${#top[@]}" -eq 1 ]; then best="${top[*]}"; fi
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
}
is_released() { [ -n "$current" ] && [[ "$current" =~ ^${semver_re}$ ]] && [ "$(cmp "$current" "$want")" != -1 ]; }

# --wait: why the release will not come, or nothing. $1: the wait's start (ISO 8601 UTC).
release_stopped() {
  local rc_at runs
  # The version's newest RC: a pre-release tagged v<want>-rc.N.
  rc_at="$(gh_or_5 api "repos/$repo/releases?per_page=50" \
    --jq "[.[] | select(.prerelease and (.tag_name | test(\"(^|[-_/@])v?${want//./[.]}-rc\")))] | map(.created_at) | max // empty" || true)"
  runs="$(gh_or_5 api "repos/$repo/actions/runs?per_page=50" \
    --jq '[.workflow_runs[] | {name: (.name // ""), status, conclusion, created_at, updated_at, html_url}]' || true)"
  [ -n "$runs" ] || runs="[]"
  if [ -n "$rc_at" ]; then
    jqr --arg rc "$rc_at" '[.[] | select((.name | test("release-stage"; "i")) and (.name | test("post-release"; "i") | not) and .created_at >= $rc)]
      | sort_by(.created_at) | last // empty | select(.status == "completed" and .conclusion == "failure")
      | "the release-stage run for '"$want"' failed: \(.html_url)"' <<<"$runs"
    return
  fi
  jqr --arg start "$1" '
    if any(.[]; .status != "completed" and (.name | test("commit|acceptance|release"; "i"))) then empty
    elif any(.[]; .status == "completed" and (.name | test("acceptance"; "i")) and .updated_at >= $start)
    then "no RC for '"$want"' (no v'"$want"'-rc.N pre-release) and acceptance has finished: the release will not come; check the acceptance run"
    else empty end' <<<"$runs"
}

latest_version
if is_released; then
  echo "released $want (latest $current)"
  exit 0
fi
if $wait; then
  start="$(date -u +%Y-%m-%dT%H:%M:%SZ)" t0="$(date +%s)"
  while :; do
    why="$(release_stopped "$start")"
    [ -z "$why" ] || { echo "optivem: $why ($repo)" >&2; exit 3; }
    [ $(( $(date +%s) - t0 + interval )) -le "$timeout" ] || break
    ${OPTIVEM_SLEEP:-sleep} "$interval"
    latest_version
    if is_released; then echo "released $want (latest $current)"; exit 0; fi
  done
fi
echo "waiting on release $want (latest ${current:-none})"
exit 1
