#!/usr/bin/env bash
# Lists every inline command in skill-like files, as script candidates for /optivem:audit (its token audit) (optivem/claude-skills#442).
# Usage: inline-commands.sh <file|dir>...      (a directory is searched for *.md; read-only, no network)
# Prints one line per command: `<file>:<line> <kind> <snippet>`, then `count <file> <N>` per file with any, then `total <N>`.
#   kind  gh | jq | git | curl: an inline `span` that starts with that raw tool (gh api, gh run, ...)
#         chain: an inline span of two or more commands (`&&`, `|`, `;`) starting with another common command
#         block: a fenced bash/sh block (its first line is shown), unless every line is a plugin script call
# Skipped: spans that are already `bash "$S/<script>.sh" ...` (or a path to one): the cheap path, even with a long argument list.
# Exit codes: 0 ok (also when nothing is found), 2 bad arguments or a path that doesn't exist.
set -euo pipefail
usage() { sed -n '3,4p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -gt 0 ] || usage
files=()
for a in "$@"; do
  case "$a" in -h|--help) usage ;; esac
  if [ -d "$a" ]; then while IFS= read -r f; do files+=("$f"); done < <(find "$a" -name '*.md' -type f | sort)
  elif [ -f "$a" ]; then files+=("$a")
  else echo "optivem: '$a' is not a file or directory" >&2; exit 2; fi
done
[ "${#files[@]}" -gt 0 ] || { echo "total 0"; exit 0; }
tr -d '\r' < /dev/null
for f in "${files[@]}"; do tr -d '\r' <"$f" | awk -v F="$f" '
function script(s) { return s ~ /^bash +"?[^ ]*(\$S|scripts|<[^>]*>)[^ ]*\.sh/ || s ~ /^bash +"?\$\{?[A-Z_]+\}?\/[^ ]*\.sh/ }
function show(n, kind, snip) { if (length(snip) > 90) snip = substr(snip, 1, 90) "..."; print F ":" n " " kind " " snip; cnt++ }
BEGIN { cnt = 0; infence = 0 }
{
  line = $0
  if (line ~ /^[ \t]*(```|~~~)/) {
    if (infence) {
      if (blockcmds > 0) show(startn, "block", first)
      infence = 0
    } else {
      infence = 1; startn = NR; first = ""; blockcmds = 0
      isbash = (line ~ /(```|~~~)[ \t]*(bash|sh|shell|console)/)
    }
    next
  }
  if (infence) {
    t = line; sub(/^[ \t]+/, "", t)
    if (isbash && t != "" && t !~ /^#/ && t !~ /^S=/ && !script(t)) { blockcmds++; if (first == "") first = t }
    next
  }
  n = split(line, parts, "`")
  for (i = 2; i <= n; i += 2) {
    s = parts[i]; sub(/^[ \t]+/, "", s)
    if (s == "" || script(s)) continue
    w = s; sub(/[ \t].*/, "", w)
    if (w == "gh" || w == "jq" || w == "git" || w == "curl") show(NR, w, s)
    else if (w ~ /^(grep|sed|awk|cat|echo|date|ls|find|rm|mkdir|cd|sleep|mv|cp|claude|bash)$/ && s ~ /( && | \| |; )/) show(NR, "chain", s)
  }
}
END { if (cnt > 0) print "count " F " " cnt }
'; done | awk '{ if ($1 == "count") c = c $0 "\n"; else print; if ($1 == "count") t += $3 } END { printf "%s", c; print "total " t + 0 }'
