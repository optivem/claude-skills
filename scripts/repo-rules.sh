#!/usr/bin/env bash
# Print which file holds a repo's verification gate, so no skill reads a file that may not exist (optivem/claude-skills#312).
#
# Usage: repo-rules.sh [--check-gate] [clone-dir]
#   clone-dir     the repo (default: the current directory)
#   --check-gate  instead, check that the commands the gate source (CLAUDE.md or CONTRIBUTING.md) names still exist,
#                 without running them (optivem/claude-skills#516): one `warn gate <file>: `<command>`: <what> not found`
#                 line per missing script (a relative path, e.g. scripts/tests/run.sh, not a file in the clone) or tool
#                 (a usual build or test tool as the first word, e.g. go or npm, not on the PATH), else `ok gate <file>: <N> commands found`; a ci or
#                 none source prints `ok gate: no gate file to check`. A command is a backtick code span of two or more
#                 words naming test, lint, build, validate, verify or check, whose first word is a tool or a path; spans with a
#                 placeholder (<...>, $VAR) and ones led by a flag or a bare file name (`x.sh --check`) are skipped.
# Prints one line and exits 0 in every case (a missing file is an expected case, not an error):
#   source CLAUDE.md                          the repo has a CLAUDE.md: read it for the gate
#   source CONTRIBUTING.md                    no CLAUDE.md, but a CONTRIBUTING.md that names a gate (see below), or that
#                                             names none and there are no CI workflow files either
#   source ci .github/workflows/a.yml ...     neither: the CI workflow files (point at them, don't parse them); also when
#                                             CONTRIBUTING.md names no gate (optivem/claude-skills#383)
#   source none                               none of the three
# "Names a gate" (heuristic, CONTRIBUTING.md only): a backtick code span, or a 4-space/tab indented line, containing the
# word test, lint, build, validate, verify or check. Plain prose mentioning those words does not count.
# A CLAUDE.md that states no gate is a judgment for the caller: it then falls back to the next source itself.
# Exit codes: 0 ok, 2 bad arguments or the directory does not exist.
set -euo pipefail

usage() { sed -n '3,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
dir="" check_gate=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage ;;
    --check-gate) check_gate=1; shift ;;
    -*) usage ;;
    *) if [ -z "$dir" ]; then dir="$1"; else usage; fi; shift ;;
  esac
done
dir="${dir:-.}"
[ -d "$dir" ] || { echo "repo-rules.sh: not a directory: $dir" >&2; exit 2; }

ci_files=""
for f in "$dir"/.github/workflows/*; do
  [ -f "$f" ] && ci_files="$ci_files .github/workflows/${f##*/}"
done

# CONTRIBUTING.md "names a gate" when a code span (`...`) or an indented/fenced command line mentions test, lint, build,
# validate, verify or check as a word; prose that only says "please test your changes" does not count.
names_gate() {
  grep -Eiq '`[^`]*\b(test|tests|lint|build|validate|verify|check)\b[^`]*`|^(    |	)[^[:space:]].*\b(test|tests|lint|build|validate|verify|check)\b' "$1"
}

source_of() {
  if [ -f "$dir/CLAUDE.md" ]; then
    echo "source CLAUDE.md"
  elif [ -f "$dir/CONTRIBUTING.md" ] && { names_gate "$dir/CONTRIBUTING.md" || [ -z "$ci_files" ]; }; then
    echo "source CONTRIBUTING.md"
  elif [ -n "$ci_files" ]; then
    echo "source ci$ci_files"
  else
    echo "source none"
  fi
}

if [ -z "$check_gate" ]; then source_of; exit 0; fi

# --check-gate: each command-like code span of the gate file; a relative path among its words must be a file in the
# clone, else its first word must be on the PATH. Nothing is run.
src="$(source_of)"; file="${src#source }"
case "$file" in CLAUDE.md|CONTRIBUTING.md) ;; *) echo "ok gate: no gate file to check"; exit 0 ;; esac
n=0 missing=0
# Bare first words checked on the PATH: the usual build and test tools (other words may be prose in a code span).
tools="bash sh pwsh make go npm npx yarn pnpm node deno bun dotnet mvn gradle java cargo rustc python python3 pip pytest tox ruby bundle rake php composer swift docker claude gh git jq"
# A relative path is found when it is a file in the clone, or a tracked file ending with it (a command run in a
# subfolder, e.g. ./gradlew in each of a multi-language repo's projects).
tracked="$(git -C "$dir" ls-files 2>/dev/null | tr -d '\r' || true)"
path_found() {
  local p="${1#./}"
  [ -e "$dir/$p" ] || awk -v p="$p" '$0 == p || substr($0, length($0) - length(p)) == "/" p { f = 1 } END { exit !f }' <<<"$tracked"
}
while IFS= read -r span; do
  cmd="${span#\`}"; cmd="${cmd%\`}"
  case "$cmd" in *'<'*|*'$'*|*'...'*|*' == '*|*' / '*) continue ;; esac
  read -r -a w <<<"$cmd"
  [ "${#w[@]}" -ge 2 ] || continue
  grep -Eiq '\b(test|tests|lint|build|validate|verify|check)\b' <<<"$cmd" || continue
  first="${w[0]}"
  [[ "$first" =~ ^[A-Za-z0-9._/][A-Za-z0-9._/-]*$ ]] || continue   # not a flag or a symbol
  [[ "$first" == */* || "$first" != *.* ]] || continue               # a bare `x.sh` names a script, not a command line
  n=$((n + 1)) what=""
  for x in "${w[@]}"; do
    case "$x" in
      /*|-*) ;;
      ./*|*/*) if [[ "$x" =~ \.(sh|py|js|ts|ps1|cmd|bat|mjs)$ || "$x" == ./* ]] && ! path_found "$x"; then what="$x"; break; fi ;;
    esac
  done
  if [ -z "$what" ] && [[ " $tools " == *" $first "* ]] && ! command -v "$first" >/dev/null 2>&1; then what="$first"; fi
  if [ -n "$what" ]; then missing=$((missing + 1)); echo "warn gate $file: \`$cmd\`: $what not found"; fi
done < <(tr -d '\r' <"$dir/$file" | grep -o '`[^`]*`' | sort -u)
[ "$missing" -gt 0 ] || echo "ok gate $file: $n commands found"
exit 0
