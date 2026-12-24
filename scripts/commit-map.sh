#!/usr/bin/env bash
# The commit-to-ticket map a triage pass hands to its classify subagents (optivem/claude-skills#809): fetch once, read
# `git log origin/<default branch> --since=<since>` once, and print which commits name which ticket, so no subagent
# re-runs `git log` per ticket.
# Usage: commit-map.sh [-C <clone>] [--since <iso>]
#   -C <clone>   the clone (default: the current directory)
#   --repo       the clone's owner/repo (default: from its origin remote)
#   --since      only commits after this time (the incremental pass's `since=`); default: all of the branch
# Output: a first line `ref=origin/<branch> behind=<N>` (N commits origin has that the clone's HEAD lacks; behind=0 is
# current; `behind=unknown` when the fetch or the ref failed: the map then holds only what was fetched before, so it never proves that no later commit exists), then one line per ticket `#<N><TAB><sha7> <subject>[; <sha7> <subject>...]`,
# newest commit first. Only a bare `#N` or this repo's own `<owner/repo>#N` counts, never another repo's `<owner>/<other>#N`.
# Plan-local numbers are not refs (optivem/claude-skills#958): a commit that only touches `plans/` directories names no
# ticket, and a bare `#N` in a commit older than open issue #N does not name it (the creation times are one REST list,
# read only when the log has a bare ref; when it fails, stderr says so and the bare refs are kept).
# Exit codes: 0 ok, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
dir=.; since=""; repo=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ $# -ge 2 ] || usage; dir="$2"; shift 2 ;;
    --repo) [ $# -ge 2 ] || usage; repo="$2"; shift 2 ;;
    --since) [ $# -ge 2 ] || usage; since="$2"; shift 2 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done
[ -n "$repo" ] || repo="$(repo_of "$dir" 2>/dev/null || true)"
fetched=true
ferr="$(git -C "$dir" fetch -q origin 2>&1)" || { fetched=false; echo "optivem: git fetch origin failed in $dir (the map below may miss newer commits): $(head -n1 <<<"$ferr" | tr -d '\r')" >&2; }
branch="$(git -C "$dir" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | tr -d '\r' || true)"
[ -n "$branch" ] || branch=origin/main
if ! git -C "$dir" rev-parse -q --verify "$branch" >/dev/null 2>&1; then echo "ref=$branch behind=unknown"; exit 0; fi
behind="$(git -C "$dir" rev-list --count "HEAD..$branch" 2>/dev/null | tr -d '\r' || echo unknown)"
$fetched || behind=unknown
echo "ref=$branch behind=${behind:-unknown}"
range=("$branch")
[ -z "$since" ] || range+=(--since="$since")
# The commits whose every changed file lies under a plans/ directory (a merge lists no files, so it stays).
plans="$(git -C "$dir" -c core.quotepath=false log "${range[@]}" --name-only --format=$'%x01%h' | tr -d '\r' | awk '
  function flush() { if (h != "" && files && !other) print h }
  /^\001/ { flush(); h = substr($0, 2); files = 0; other = 0; next }
  NF { files++; if ($0 !~ /(^|\/)plans\//) other++ }
  END { flush() }')"
log="$(TZ=UTC0 git -C "$dir" log "${range[@]}" --date=format-local:%Y-%m-%dT%H:%M:%SZ --format=$'%x01%cd%x02%h %s%x02%B%x03' | tr -d '\r')"
created=""
if [ -n "$repo" ] && grep -qE '(^|[^A-Za-z0-9_./-])#[0-9]+' <<<"$log"; then
  gh_time_limit
  created="$(gh_t api --paginate "repos/$repo/issues?state=open&per_page=100" --jq '.[] | [.number, .created_at] | @tsv' | tr -d '\r')" || {
    created=""
    echo "optivem: could not read the issue creation times of $repo: a bare #N below may be an old plan item, check the commit's date" >&2
  }
fi
PLANS="$plans" CREATED="$created" awk -v repo="$repo" '
  BEGIN {
    RS = "\003"; FS = "\002"
    m = split(ENVIRON["PLANS"], p, "\n"); for (i = 1; i <= m; i++) if (p[i] != "") plan[p[i]] = 1
    m = split(ENVIRON["CREATED"], p, "\n"); for (i = 1; i <= m; i++) { if (split(p[i], f, "\t") == 2) born[f[1]] = f[2] }
  }
  {
    sub(/^[\n\001]+/, "", $0)
    split($0, parts, "\002"); date = parts[1]; head = parts[2]; body = parts[3]
    if (head == "") next
    sha = head; sub(/ .*/, "", sha)
    if (sha in plan) next
    text = head "\n" body
    while (match(text, /[A-Za-z0-9_.\/-]*#[0-9]+/)) {
      tok = substr(text, RSTART, RLENGTH); text = substr(text, RSTART + RLENGTH)
      n = tok; sub(/^.*#/, "", n); pre = tok; sub(/#[0-9]+$/, "", pre)
      if (pre != "" && pre != repo) continue
      if (pre == "" && (n in born) && date < born[n]) continue
      if (seen[n, head]++) continue
      if (!(n in line)) { order[++c] = n; line[n] = head } else line[n] = line[n] "; " head
    }
  }
  END { for (i = 1; i <= c; i++) printf "#%s\t%s\n", order[i], line[order[i]] }' <<<"$log"
