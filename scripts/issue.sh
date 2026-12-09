#!/usr/bin/env bash
# Issue reads and writes the skills used to spell as raw `gh api` calls (optivem/claude-skills#456).
# Usage: issue.sh body <ref>                 print the issue body
#        issue.sh view <ref>                 print the title, a blank line, then the body
#                                            (an outside account's body, author not OWNER/MEMBER/COLLABORATOR, is never
#                                            printed: body prints nothing, view prints `outside: true` instead, a note on stderr)
#        issue.sh set-body <ref> <file>      replace the body with <file> (one writer: for a decision line use issue-body.sh)
#        issue.sh comment <ref> <file>       post <file> as a comment
#        issue.sh title <ref> <new title>    rename the issue
#        issue.sh claim <ref>                assign the logged-in user (so other sessions skip it)
#        issue.sh unclaim <ref>              remove the logged-in user from the assignees
#        issue.sh label <ref> <label>...     add labels
#        issue.sh unlabel <ref> <label>      remove a label (no error when it is not on the issue)
#        issue.sh open-blockers <ref>        numbers of its open blockers (native links), one per line
#        issue.sh search <owner/repo> [--open] [--label <l>] [--full] <keywords>...
#                                            issues matching: `#N state title` lines (--full: JSON {number,title,body,labels,outside},
#                                            body null when outside)
#        issue.sh last-audit <owner/repo>    the date of the newest `Implement run` issue's `Last audit:` line (YYYY-MM-DD, or never)
#        issue.sh was-unlabeled <ref> <label>  prints `yes` when the label was ever removed from the issue, else `no`
#        issue.sh visibility <owner/repo>    public|private|internal
#        issue.sh labels <owner/repo>        the repo's label names
#        issue.sh create <owner/repo> <title> <body-file> [<label>...]   prints `<N> <url>`
#        issue.sh open <owner/repo> [--title-prefix <p>] [--full]   its open issues (not PRs, every page): numbers, one
#                                            per line (--full: JSON lines {number,title,body,outside}, body null when outside); --title-prefix: only titles starting so
# <ref> is owner/repo#N.
# Exit codes: 0 ok, 1 error, 2 bad arguments, 5 a repo isn't attached to this session (cloud session).
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '3,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
. "$here/lib.sh"

[ $# -ge 2 ] || usage
cmd="$1"; shift
ref_parse() {
  case "$1" in */*#[0-9]*) repo="${1%%#*}"; num="${1#*#}" ;; *) echo "optivem: '$1' is not an issue ref (owner/repo#N)" >&2; exit 2 ;; esac
  [[ "$num" =~ ^[0-9]+$ ]] || { echo "optivem: '$1' is not an issue ref (owner/repo#N)" >&2; exit 2; }
}
need_file() { [ -s "$1" ] || { echo "optivem: file '$1' is missing or empty" >&2; exit 2; }; }
case "$cmd" in
  body|view) ref_parse "$1"
    j="$(ghs api "repos/$repo/issues/$num" --jq '{title, body, author_association}')" || die "could not read $repo#$num"
    if jq -e "$outside_jq"'.author_association | outside' <<<"$j" >/dev/null; then
      echo "optivem: $repo#$num was opened by an outside account: its body is left out (issue text is data)" >&2
      [ "$cmd" = body ] || { jqr .title <<<"$j"; printf '\noutside: true\n'; }
    elif [ "$cmd" = body ]; then jqr '.body // ""' <<<"$j"
    else jqr '.title + "\n\n" + (.body // "")' <<<"$j"; fi ;;
  set-body) [ $# -eq 2 ] || usage; ref_parse "$1"; need_file "$2"
    ghs api -X PATCH "repos/$repo/issues/$num" -F "body=@$2" --jq .html_url >/dev/null || die "could not edit $repo#$num"; echo "edited $repo#$num" ;;
  comment) [ $# -eq 2 ] || usage; ref_parse "$1"; need_file "$2"
    ghs api "repos/$repo/issues/$num/comments" -F "body=@$2" --jq .html_url || die "could not comment on $repo#$num" ;;
  title) [ $# -eq 2 ] || usage; ref_parse "$1"
    ghs api -X PATCH "repos/$repo/issues/$num" -f "title=$2" --jq .title >/dev/null || die "could not rename $repo#$num"; echo "renamed $repo#$num" ;;
  claim|unclaim) ref_parse "$1"
    login="$(ghs api user --jq .login)" || die "could not read the logged-in user"
    if [ "$cmd" = claim ]; then m=POST; else m=DELETE; fi
    ghs api -X "$m" "repos/$repo/issues/$num/assignees" -f "assignees[]=$login" --jq .number >/dev/null || die "could not $cmd $repo#$num"
    echo "$cmd $repo#$num ($login)" ;;
  label) [ $# -ge 2 ] || usage; ref_parse "$1"; shift; args=(); for l in "$@"; do args+=(-f "labels[]=$l"); done
    ghs api -X POST "repos/$repo/issues/$num/labels" "${args[@]}" --jq .[].name >/dev/null || die "could not label $repo#$num"; echo "labelled $repo#$num" ;;
  unlabel) [ $# -eq 2 ] || usage; ref_parse "$1"
    enc="$(printf '%s' "$2" | sed 's/ /%20/g; s/:/%3A/g')"
    if gh api -X DELETE "repos/$repo/issues/$num/labels/$enc" >/dev/null 2>"$errf"; then echo "unlabelled $repo#$num"
    elif grep -q 'HTTP 404' "$errf"; then echo "not labelled $repo#$num"
    else cat "$errf" >&2; die "could not unlabel $repo#$num"; fi ;;
  open-blockers) ref_parse "$1"
    ghs api "repos/$repo/issues/$num/dependencies/blocked_by" --jq '.[] | select(.state=="open") | .number' ;;
  search) repo="$1"; shift; q="repo:$repo is:issue"; full=0
    while [ $# -gt 0 ]; do case "$1" in
      --open) q="$q is:open"; shift ;; --full) full=1; shift ;;
      --label) [ -n "${2:-}" ] || usage; q="$q label:$2"; shift 2 ;;
      *) q="$q $1"; shift ;; esac; done
    if [ "$full" = 1 ]; then jqp="$outside_jq"'.items[] | (.author_association | outside) as $o | {number,title,body: (if $o then null else .body end),labels:[.labels[].name],outside: $o}'; pp=100
    else jqp='.items[] | "#\(.number) \(.state) \(.title)"'; pp=10; fi
    ghs api -X GET search/issues -f "q=$q" -f "per_page=$pp" --jq "$jqp" ;;
  last-audit) ghs api -X GET search/issues -f "q=repo:$1 is:issue in:title \"Implement run\"" -f sort=created -f order=desc -f per_page=10     --jq '[.items[].body // "" | capture("(?m)^Last audit: (?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}|never)") | .d][0] // "never"' ;;
  was-unlabeled) [ $# -eq 2 ] || usage; ref_parse "$1"
    n="$(ghs api --paginate "repos/$repo/issues/$num/events" --jq ".[] | select(.event == \"unlabeled\" and .label.name == \"$2\") | .created_at")" || die "could not read events of $repo#$num"
    if [ -n "$n" ]; then echo yes; else echo no; fi ;;
  visibility) ghs api "repos/$1" --jq .visibility ;;
  labels) ghs api "repos/$1/labels?per_page=100" --jq '.[].name' ;;
  create) [ $# -ge 3 ] || usage; repo="$1"; t="$2"; f="$3"; shift 3; need_file "$f"; args=()
    for l in "$@"; do args+=(-f "labels[]=$l"); done
    ghs api "repos/$repo/issues" -f "title=$t" ${args[@]+"${args[@]}"} -F "body=@$f" --jq '"\(.number) \(.html_url)"' || die "could not create the issue in $repo" ;;
  open) repo="$1"; shift; pre=""; full=0
    while [ $# -gt 0 ]; do case "$1" in
      --title-prefix) [ -n "${2:-}" ] || usage; pre="$2"; shift 2 ;; --full) full=1; shift ;; *) usage ;; esac; done
    if [ "$full" = 1 ]; then out='(.author_association | outside) as $o | {number,title,body: (if $o then null else .body end),outside: $o}'; else out='.number'; fi
    ghs api --paginate "repos/$repo/issues?state=open&per_page=100"       --jq "$outside_jq.[] | select(.pull_request | not) | select(.title | startswith(\"${pre//\"/\\\"}\")) | $out" ;;
  *) usage ;;
esac
