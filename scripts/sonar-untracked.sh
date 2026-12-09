#!/usr/bin/env bash
# Which SonarCloud findings are not yet tracked by an open ticket? (optivem/claude-skills#604; implement/sonar.md step 3)
# SonarCloud re-keys findings on a re-analysis, so a key match alone files the same finding again: a finding is tracked
# when its `key` appears in the bodies, or a body line holds its `<rule> <path>:<line>`, or `<rule> <path>` (the line moved).
# Usage: sonar-untracked.sh --bodies <file> < findings
#   --bodies <file>  the open SonarCloud tickets' bodies, concatenated (issue.sh open ... --title-prefix "SonarCloud:" --full)
#   stdin            the findings: JSON lines (or one JSON array) with key, rule, line and component (`<project>:<path>`)
#                    or path
# Prints the untracked findings as JSON lines, in input order. Read-only. Exit 2: bad arguments; 3: jq failed.
set -uo pipefail
usage() { sed -n '5,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
bodies=""
while [ $# -gt 0 ]; do
  case "$1" in
    --bodies) [ -n "${2:-}" ] || usage; bodies="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$bodies" ] && [ -r "$bodies" ] || usage
jq -c -n --rawfile bodies "$bodies" '
  def norm: gsub("(?<p>[^ ]):[0-9]+(?= |$)"; .p);          # drop a trailing :<line> from each token
  ($bodies | gsub("\r"; "")) as $b
  | ($b | split("\n") | map(" " + norm + " ")) as $lines
  | inputs | (if type == "array" then .[] else . end)
  | (.path // (.component | sub("^[^:]*:"; ""))) as $p
  | (.key // "") as $k | .rule as $r
  | select(($k != "" and ($b | contains($k))) | not)
  | select(([$lines[] | select(contains(" " + $r + " " + $p + " "))] | length) == 0)
' || exit 3
