#!/usr/bin/env bash
# Which of the tickets it is given belong together (optivem/claude-skills#1087): the same parent, overlapping `Touches:`
# files or a shared label. Worked out on each run: it reads only, saves nothing and calls no GitHub.
#
# Usage: similar.sh [-R <owner/repo> | -C <clone>] [--json] [--to <ref>]... [<file>...]
#
# Input: JSON Lines, one open ticket each, from the files or stdin: the lines of `priority.sh open-list --body` or of
# `prework.sh` serve as they are (those of `gh-optivem.sh tickets list --json` carry only the labels). Read per line:
#   ref                "owner/repo#N"; or `number`, completed with -R, else with the repo of the clone -C (default .)
#   labels             strings, or {"name": ...}
#   touches            the `Touches:` text; a line without this key may carry `body`, whose `Touches:` line is read
#   parent_issue_url   the parent (a REST URL), or null
# A missing field means nothing to share there. A line with `error` (an unreadable ticket) is named on stderr and left out.
#
# Not grouped on, as they say nothing about belonging together:
#   labels  P0-P3, from-users, the kind labels (bug, enhancement, feature, story, task) and the plugin's state labels
#           (decision, discussion, spike, human, deferred, parked, live-check, setup, stuck, run, epic,
#           pending-verification)
#   files   README, CONTRIBUTING, LAYOUT, CHANGELOG, LICENSE and CLAUDE (.md): the index files many tickets add a line to
# Files overlap when they are the same (a `::part` is not compared), or a directory or glob covers the other.
#
# Output, without --to: one line per group of two or more tickets, parents first, then files, then labels:
#   <ref> <ref>...<TAB>parent <ref>; files <file>, ...; labels <label>, ...      (only the parts they share)
#   --json: {"tickets":[<ref>...],"parent":null|"<ref>","files":[...],"labels":[...]}
# A ticket can be in several groups. No group: no output.
#
# With --to <ref> (repeatable; its line must be in the input): the other tickets that share something with any of those,
# most similar first (same parent, then more shared files, then more shared labels, then the input order):
#   <ref><TAB><what it shares>      --json: {"ref":"<ref>","parent":null|"<ref>","files":[...],"labels":[...]}
#
# Exit codes: 0 ok (also nothing similar), 1 the input can't be read or a --to ticket is not in it, 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"

usage() { sed -n '/^# Usage:/s/^# //p' "${BASH_SOURCE[0]}" >&2; exit 2; }

repo="" dir=. json=false to=() files=()
while [ $# -gt 0 ]; do
  case "$1" in
    -R) [ -n "${2:-}" ] || usage; repo="$2"; shift 2 ;;
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --to) [ -n "${2:-}" ] || usage; to+=("$2"); shift 2 ;;
    --json) json=true; shift ;;
    -*) usage ;;
    *) [ -f "$1" ] || die "no such file: $1"; files+=("$1"); shift ;;
  esac
done

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" "$errf"' EXIT
cat -- ${files[@]+"${files[@]}"} | jq -c . >"$tmp/in" 2>"$tmp/err" \
  || die "the input is not JSON Lines: $(tr -d '\r' <"$tmp/err" | head -n1)"

errors="$(jqr 'select(has("error")) | .ref // "a line without ref"' "$tmp/in")" || die "every input line must be a JSON object"
[ -z "$errors" ] || echo "optivem: not grouped, could not be read: $(paste -sd ' ' - <<<"$errors")" >&2

# A bare number (a line without `ref`, or --to) needs the repo.
need="$(jq -s 'any(.[]; (has("error") | not) and .ref == null)' "$tmp/in" | tr -d '\r')"
for t in ${to[@]+"${to[@]}"}; do [[ "$t" == *"/"*"#"* ]] || need=true; done
if [ "$need" = true ] && [ -z "$repo" ]; then
  repo="$(repo_of "$dir")" && [ -n "$repo" ] || die "could not resolve the repo of '$dir' for the tickets without a ref; pass -R owner/repo"
fi
jq -c --arg repo "$repo" 'select(has("error") | not) | if .ref != null then . elif .number == null then error("a line has neither ref nor number") else .ref = "\($repo)#\(.number)" end' \
  "$tmp/in" >"$tmp/tickets" 2>"$tmp/err" || die "$(tr -d '\r' <"$tmp/err" | head -n1)"

# The files of each ticket: `<ref><TAB><files>`. One jq picks the text (the `touches` line, else the body's first
# `Touches:` line, as lib.sh touches_line reads it) and one awk takes its words, no program start per ticket (#1136).
jqr 'def text: if has("touches") then (.touches // empty) | gsub("\r"; "") | split("\n")[]
    else (.body // "") | gsub("\r"; "") | first(split("\n")[] | select(test("^[[:space:]]*([*][*])?Touches([*][*])?[[:space:]]*:"; "i")))
      | sub("^[[:space:]]*([*][*])?[Tt][Oo][Uu][Cc][Hh][Ee][Ss]([*][*])?[[:space:]]*:([*][*])?"; "") end;
  .ref as $r | text | "\($r)\t\(.)"' "$tmp/tickets" >"$tmp/texts" || die "could not read the Touches: lines of the tickets"
awk "$touches_awk"' { i = index($0, "\t"); words(substr($0, i + 1), substr($0, 1, i)) }' "$tmp/texts" >"$tmp/words" \
  || die "could not read the Touches: lines of the tickets"
awk -F'\t' '!($1 in f) { o[++n] = $1; f[$1] = $2; next } { f[$1] = f[$1] " " $2 } END { for (i = 1; i <= n; i++) print o[i] "\t" f[o[i]] }' \
  "$tmp/words" >"$tmp/files" || die "could not list the files of the tickets"

want="$(printf '%s\n' ${to[@]+"${to[@]}"} | jq -Rnc --arg repo "$repo" \
  '[inputs | rtrimstr("\r") | select(. != "") | if test("/.*#") then . else "\($repo)#\(ltrimstr("#"))" end]')" || die "could not read the --to refs"

jq -rn --slurpfile t "$tmp/tickets" --rawfile f "$tmp/files" --argjson want "$want" --argjson json "$json" '
  def noise: test("^p[0-3]$") or IN("from-users", "bug", "enhancement", "feature", "story", "task", "decision", "discussion",
    "spike", "human", "deferred", "parked", "live-check", "setup", "stuck", "run", "epic", "pending-verification");
  def index_file: test("(^|/)(README|CONTRIBUTING|LAYOUT|CHANGELOG|LICENSE|CLAUDE)([.]md)?$");
  def clean: sub("::.*$"; "") | sub("^[.]/"; "") | sub("(/[*][*])?/?$"; "");
  def re: "^" + (gsub("(?<c>[\\\\^$.\\[\\]|()+{}])"; "\\\(.c)") | gsub("[*][*]"; "\u0001") | gsub("[*]"; "[^/]*")
    | gsub("[?]"; "[^/]") | gsub("\u0001"; ".*")) + "(/.*)?$";
  def overlaps($a; $b): $a == $b or ($b | test($a | re)) or ($a | test($b | re));
  (reduce ($f | gsub("\r"; "") | split("\n")[] | select(. != "") | split("\t")) as $r ({}; .[$r[0]] = ($r[1] | split(" ")))) as $files
  | (reduce $t[] as $x ([]; if any(.[]; .ref == $x.ref) then . else . + [{ref: $x.ref,
        parent: (($x.parent_issue_url // "") | if . == "" then null else sub("^.*/repos/"; "") | sub("/issues/"; "#") end),
        files: ([($files[$x.ref] // [])[] | clean | select(. != "" and (index_file | not))] | unique),
        labels: ([($x.labels // [])[] | (.name? // .) | ascii_downcase | select(noise | not)] | unique)}] end)) as $all
  | def what: [(if .parent then "parent \(.parent)" else empty end), (if .files != [] then "files \(.files | join(", "))" else empty end),
      (if .labels != [] then "labels \(.labels | join(", "))" else empty end)] | join("; ");
  if $want != [] then
    ($want - [$all[].ref]) as $miss
    | if $miss != [] then error("not in the input: \($miss | join(" ")); add its line") else . end
    | [$all[] | select(.ref | IN($want[]))] as $from
    | [$all | to_entries[] | .key as $i | .value | select(.ref | IN($want[]) | not) | . as $c
        | {ref, i: $i,
           parent: (if $c.parent != null and any($from[]; .parent == $c.parent) then $c.parent else null end),
           files: [$c.files[] | select(. as $a | any($from[].files[]; overlaps($a; .)))],
           labels: [$c.labels[] | select(. as $l | any($from[].labels[]; . == $l))]}
        | select(.parent != null or .files != [] or .labels != [])]
    | sort_by([(if .parent then 0 else 1 end), -(.files | length), -(.labels | length), .i])[]
    | del(.i) | if $json then tojson else "\(.ref)\t\(what)" end
  else
    ( [$all[] | .parent | select(. != null)] | unique
      | map(. as $p | {k: 0, parent: $p, files: [], labels: [], tickets: [$all[] | select(.parent == $p) | .ref]}) )
    + ( [$all[].files[]] | unique
      | map(. as $p | {k: 1, parent: null, files: [$p], labels: [], tickets: [$all[] | select(any(.files[]; overlaps($p; .))) | .ref]}) )
    + ( [$all[].labels[]] | unique
      | map(. as $p | {k: 2, parent: null, files: [], labels: [$p], tickets: [$all[] | select(.labels | index([$p])) | .ref]}) )
    | [.[] | select((.tickets | length) > 1)]
    | group_by(.tickets | sort)
    | map({k: (map(.k) | min), tickets: .[0].tickets, parent: (map(.parent | select(. != null)) | .[0]),
           files: (map(.files[]) | unique), labels: (map(.labels[]) | unique)})
    | sort_by([.k, -(.tickets | length), .tickets])[]
    | del(.k) | if $json then tojson else "\(.tickets | join(" "))\t\(what)" end
  end' >"$tmp/out" 2>"$tmp/err" || die "could not group the tickets: $(tr -d '\r' <"$tmp/err" | head -n1 | sed 's/^jq: error[^:]*: //')"
tr -d '\r' <"$tmp/out"
