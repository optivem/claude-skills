#!/usr/bin/env bash
# Continuous improvement: file the plugin gaps a run hit as issues in the `improvementRepo` setting (REST).
# Usage: improve.sh [-C <dir>] version                       the installed plugin version
#        improve.sh [-C <dir>] search <words>                open issues in improvementRepo matching 2/3 of the words (one
#                                                            cached list call, matched locally; no search API):
#                                                            "#<N> <title>" per line (dedupe before filing)
#        improve.sh [-C <dir>] file [--type <T>] [--priority P0-P3] <title> <body-file>
#                                                            file it, labelled from-users and P2 (or --priority; dropped
#                                                            if the repo lacks it), of issue type <T> (Bug, Feature, Task); prints the issue URL, then puts it in
#                                                            the improvement repo's Backlog status (gh optivem tickets)
#        improve.sh [-C <dir>] plus-one <N> [<body-file>]    a +1 reaction on #N, and the file as a comment
#        improve.sh [-C <dir>] link <title> <body-file>      print a prefilled issues/new link instead
#        improve.sh [-C <dir>] count                         from-users issues: last 7 days, open, open by skill
# The only way to file in the improvement repo: never a raw `gh api .../issues` POST (optivem/claude-skills#159).
# -C picks the repo whose settings apply (default: the current directory). Titles start with the skill name
# ("implement: ..."), so `count` can group by it.
#
# Exit codes: 0 ok, 1 error, 2 bad arguments, 3 improvementRepo is null (the feature is off: do nothing),
# 4 (file, plus-one) not filed: the prefilled link (file) or the reason is printed, hand it to the user.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '3,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"
. "$here/public-text.sh"
gh_time_limit

dir=.
if [ "${1:-}" = -C ]; then [ $# -ge 2 ] || usage; dir="$2"; shift 2; fi
[ $# -ge 1 ] || usage
cmd="$1"; shift
case "$cmd" in -h|--help) usage ;; esac

version() { jqr '.version' "$here/../.claude-plugin/plugin.json"; }
target() {
  local r
  r="$(bash "$here/config.sh" "$dir" | jqr '.improvementRepo // empty')" || die "could not read the settings"
  [ -n "$r" ] || { echo "optivem: improvementRepo is null: continuous improvement is off" >&2; exit 3; }
  echo "$r"
}
# A prefilled new-issue link; GitHub refuses very long URLs, so the body is cut to 4000 characters.
link() {
  local body
  body="$(head -c 4000 "$2")"
  [ "$(wc -c <"$2")" -le 4000 ] || body="$body"$'\n\n(cut to fit the link)'
  jqr -n --arg r "$repo" --arg t "$1" --arg b "$body" \
    '"https://github.com/\($r)/issues/new?labels=from-users&title=\($t | @uri)&body=\($b | @uri)"'
}

# Set a filed issue to Backlog in the improvement repo. Its settings apply only in that repo's own clone (elsewhere:
# defaults and ~/.claude/optivem.json). Best effort: most users can't write to that repo, so a failure leaves the
# issue with no status, which triage reads as intake.
intake() {
  local c=/ out
  [ "$(repo_of "$dir" 2>/dev/null)" != "$repo" ] || c="$dir"
  if out="$(bash "$here/gh-optivem.sh" tickets -C "$c" -R "$repo" move "$1" backlog 2>&1)"; then
    echo "optivem: set to Backlog on $repo (${out#* })" >&2
  else
    echo "optivem: not set to Backlog on $repo ($(tail -1 <<<"$out" | sed 's/^optivem: //')); triage reads it as intake" >&2
  fi
}

case "$cmd" in
  version) [ $# -eq 0 ] || usage; version; exit 0 ;;
esac
repo="$(target)"

case "$cmd" in
  search)
    [ $# -ge 1 ] || usage
    # One list call per repo, cached for 10 minutes and matched locally: the search API's secondary rate limit
    # refuses several searches in a row (optivem/claude-skills#117). Ranked by how many words hit title or body.
    cache="${TMPDIR:-/tmp}/optivem-improve-${repo//\//_}.json"
    if [ -z "$(find "$cache" -mmin -10 2>/dev/null)" ]; then
      : > "$cache.tmp"
      for page in 1 2 3; do
        out="$(ghs api "repos/$repo/issues?state=open&per_page=100&page=$page" \
          --jq '[.[] | select(.pull_request | not) | {number, title, body: (.body // "")}]')" \
          || { rm -f "$cache.tmp"; die "could not list the issues of $repo"; }
        echo "$out" >> "$cache.tmp"
        [ "$(jqr 'length' <<<"$out")" -eq 100 ] || break
      done
      jqr -s 'add' "$cache.tmp" > "$cache" && rm -f "$cache.tmp"
    fi
    jqr -r --arg w "$*" '($w | ascii_downcase | [splits("[^a-z0-9#-]+")] | map(select(length > 2))) as $ws
      | ($ws | length) as $n
      | map(. as $i | ($i.title + " " + $i.body | ascii_downcase) as $t
          | {i: $i, s: ([$ws[] | select(. as $x | $t | contains($x))] | length)})
      | map(select(.s > 0 and .s * 3 >= $n * 2 and (.s >= 2 or $n == 1))) | sort_by(-.s) | .[:10][] | "#\(.i.number) \(.i.title)"' "$cache"
    ;;
  file)
    type=""; prio=P2
    while [ "${1:-}" = --type ] || [ "${1:-}" = --priority ]; do
      [ $# -ge 2 ] || usage
      if [ "$1" = --type ]; then [[ "$2" =~ ^(Bug|Feature|Task)$ ]] || usage; type="$2"
      else [[ "$2" =~ ^P[0-3]$ ]] || usage; prio="$2"; fi
      shift 2
    done
    [ $# -eq 2 ] && [ -f "$2" ] || usage
    check_public_text "$repo" "$dir" title "$1" body "$(cat "$2")" || exit 1
    args=(api -X POST "repos/$repo/issues" -f title="$1" -F body=@"$2" -f 'labels[]=from-users')
    # REST takes the issue type in the create call; an owner without issue types refuses it, and a repo without the
    # priority label refuses that (optivem/claude-skills#208): retry without the type, then without the label.
    url=""
    for try in tp p t n; do
      [[ "$try" != *t* || -n "$type" ]] || continue
      cargs=("${args[@]}" --jq .html_url)
      [[ "$try" != *t* ]] || cargs+=(-f type="$type")
      [[ "$try" != *p* ]] || cargs+=(-f "labels[]=$prio")
      if url="$(ghs "${cargs[@]}" 2>/dev/null)"; then
        [ -z "$type" ] || [[ "$try" == *t* ]] || echo "optivem: filed without the issue type $type ($repo refused it)" >&2
        [[ "$try" == *p* ]] || echo "optivem: filed without the priority label $prio ($repo has no such label)" >&2
        break
      fi
      url=""
    done
    if [ -n "$url" ]; then
      echo "$url"
      intake "$url"
    else
      echo "optivem: could not file the issue in $repo; open this link to file it yourself:" >&2
      link "$1" "$2"
      exit 4
    fi
    ;;
  plus-one)
    [ $# -ge 1 ] && [ $# -le 2 ] && [[ "$1" =~ ^#?[0-9]+$ ]] || usage
    n="${1#\#}"
    [ $# -eq 1 ] || check_public_text "$repo" "$dir" comment "$(cat "$2")" || exit 1
    ghs api -X POST "repos/$repo/issues/$n/reactions" -f content=+1 >/dev/null 2>&1 \
      || { echo "optivem: could not react on $repo#$n; add a thumbs-up at https://github.com/$repo/issues/$n" >&2; exit 4; }
    if [ $# -eq 2 ]; then
      ghs api -X POST "repos/$repo/issues/$n/comments" -F body=@"$2" >/dev/null 2>&1 \
        || { echo "optivem: could not comment on $repo#$n; paste the case at https://github.com/$repo/issues/$n" >&2; exit 4; }
    fi
    echo "https://github.com/$repo/issues/$n"
    ;;
  link)
    [ $# -eq 2 ] && [ -f "$2" ] || usage
    check_public_text "$repo" "$dir" title "$1" body "$(cat "$2")" || exit 1
    link "$1" "$2"
    ;;
  count)
    [ $# -eq 0 ] || usage
    ghs api -X GET search/issues -f q="repo:$repo is:issue label:from-users sort:created-desc" -f per_page=100 \
      --jq '(now - 7 * 86400 | todate) as $since | .items | "from-users: \(map(select(.created_at >= $since)) | length) in the last 7 days, \(map(select(.state == "open")) | length) open"
        + (map(select(.state == "open") | .title | capture("^(?<s>[a-z-]+):").s // "other") | group_by(.)
           | map("\(.[0]) \(length)") | if length > 0 then " (" + join(", ") + ")" else "" end)' \
      || die "could not count the from-users issues of $repo"
    ;;
  *) usage ;;
esac
