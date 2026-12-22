#!/usr/bin/env bash
# refine's per-repo steps run through each-repo.sh in one call (optivem/claude-skills#886): next-refine.sh and
# topics.sh over several clones give each repo's own refs in repo order, run side by side, and a failing repo is named
# while the others still report; the skills say so, and at most `directBelow` candidates stay in the session.
# No network (gh, gh-optivem.sh, priority.sh and fingerprints.sh are stubs). Run: bash scripts/tests/each-repo-refine.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
scripts="$src/scripts"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$2" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
eq() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '  want: %s\n  got:  %s\n' "$2" "$3"; fi; }

mkdir -p "$tmp/bin"
for r in a b c; do git init -q "$tmp/$r"; git -C "$tmp/$r" remote add origin "https://github.com/o/$r.git"; done
# gh: one decision ticket per repo, no sub-issues or blockers; GH_BAD names a repo whose calls fail.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
filter="" path=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac
done
[ -z "${GH_BAD:-}" ] || case "$path" in repos/o/"$GH_BAD"/*) echo "gh: HTTP 500" >&2; exit 1 ;; esac
case "$path" in
  user) data='{"login":"me"}' ;;
  repos/o/*/issues\?*) data='[{"number":2,"title":"Decide: x","body":"","labels":[],"assignees":[],"created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}]' ;;
  repos/o/*/dependencies/blocking) data='[]' ;;
  repos/o/*/issues/*) data='{}' ;;
  *) echo "gh stub: unexpected: $path" >&2; exit 1 ;;
esac
jq -cr "$filter" <<<"$data"
SH
chmod +x "$tmp/bin/gh"
# gh-optivem.sh tickets -C <clone> ...: one backlog ticket per clone. It answers only once all three clones' calls have
# started (up to 60 s): a loop over the clones fails, so passing proves the overlap, however loaded the machine is
# (optivem/claude-skills#942).
mkdir "$tmp/meet"
cat > "$tmp/gho.sh" <<'SH'
: > "$MEET/$(basename "$3")"; SECONDS=0
while met=("$MEET"/*); [ "${#met[@]}" -lt 3 ]; do
  [ "$SECONDS" -lt 60 ] || { echo "gho stub: the other repos did not start" >&2; exit 1; }
  sleep 0.1
done
echo '{"number":1,"title":"t","priority":"P2","created_at":"2026-01-01T00:00:00Z","workable":true,"labels":[]}'
SH
echo 'while [ $# -gt 0 ]; do [ "$1" = --out ] && : > "$2"; shift; done' > "$tmp/priority.sh"
echo ':' > "$tmp/fingerprints.sh"
export PATH="$tmp/bin:$PATH" OPTIVEM_GHO_SH="$tmp/gho.sh" OPTIVEM_PRIORITY_SH="$tmp/priority.sh" OPTIVEM_FINGERPRINTS_SH="$tmp/fingerprints.sh"
export HOME="$tmp" USERPROFILE="$tmp" MEET="$tmp/meet"
er() { bash "$scripts/each-repo.sh" --dir "$tmp/a" --dir "$tmp/b" --dir "$tmp/c" --timeout 120 --no-prefix -- "$@"; }

out="$(er bash "$scripts/next-refine.sh" -C {dir} --with-skipped --skip-unchanged 2>"$tmp/err" | tr -d '\r')"; rc=$?
ok "next-refine: side by side (every repo's call started before any answered), exit 0" "$rc"
eq "next-refine: each repo's own ref, in repo order" "$(printf 'o/a#1\tP2\tt\no/b#1\tP2\tt\no/c#1\tP2\tt')" "$out"

out="$(er bash "$scripts/topics.sh" -C {dir} 2>"$tmp/err" | cut -f1,2 | tr -d '\r')"
eq "topics: each repo's own ref" "$(printf 'o/a#2\tdecision\no/b#2\tdecision\no/c#2\tdecision')" "$out"

out="$(GH_BAD=b er bash "$scripts/topics.sh" -C {dir} 2>"$tmp/err" | cut -f1 | tr -d '\r')"
eq "a failing repo: the others still report" "$(printf 'o/a#2\no/c#2')" "$out"
ok "a failing repo is named" "$(grep -q 'each-repo: b exit 1' "$tmp/err"; echo $?)"

has() { ok "$1" "$(grep -qF -- "$2" "$src/$3"; echo $?)"; }
refine=skills/issues/refine/SKILL.md triage=skills/issues/triage/SKILL.md
has "refine syncs the scope in one call" '--jobs 4 --timeout 300 -- bash "$S/gh-optivem.sh" sync {dir}' "$refine"
has "refine lists candidates in one call" '--timeout 300 --no-prefix -- bash "$S/next-refine.sh" -C {dir}' "$refine"
has "refine scans topics in one call" '--timeout 120 --no-prefix -- bash "$S/topics.sh" -C {dir}' "$refine"
has "refine keeps the preflight output in a file" 'refine-preflight.txt' "$refine"
has "refine: at most directBelow stays in the session" 'here when there are at most `directBelow` candidates' "$refine"
has "triage syncs the scope in one call" '--jobs 4 --timeout 300 -- bash "$S/gh-optivem.sh" sync {dir}' "$triage"
has "triage: at most directBelow stays in the session" '**At most that many tickets in the triage set**' "$triage"
# An incremental pass (optivem/claude-skills#931): its own, higher limit, and the per-repo checks only where there is work.
has "triage: an incremental pass has its own limit" '--get triage.incrementalDirectBelow' "$triage"
has "triage: per-repo checks only for repos with triage-set tickets" 'run only for the repos with at least one triage-set ticket' "$triage"
has "triage: the one blockers call still covers every repo" 'still covers every open issue of every repo' "$triage"
git init -q "$tmp/cfg"; limit() { (cd "$tmp/cfg" && bash "$scripts/config.sh" --get "$1" | tr -d '\r'); }
eq "an incremental set of 8 is direct by default" 15 "$(limit triage.incrementalDirectBelow)"
eq "a full pass keeps directBelow" 5 "$(limit directBelow)"

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
