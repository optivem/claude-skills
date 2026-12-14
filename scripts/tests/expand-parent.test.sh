#!/usr/bin/env bash
# Tests for scripts/expand-parent.sh (optivem/claude-skills#802) with `gh` stubbed by path: a plain ticket comes back
# unchanged, a parent becomes its open sub-issues (a closed one left out), a nested parent is expanded recursively with
# one GraphQL query per level, a bare #N resolves to the clone's repo, --report names each parent, a ref named twice is
# printed once, and a failed query exits 1 with nothing printed. Throwaway git clone, no network.
# Run: bash scripts/tests/expand-parent.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
eq() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  want: $(printf '%s' "$2" | tr '\n' '|')"; echo "  got:  $(printf '%s' "$3" | tr '\n' '|')"; fi; }
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export STUB="$tmp/stub"; mkdir -p "$STUB" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
# gh stub: `api graphql -f query=<q>` answers each `iK:repository(owner:"o",name:"r"){issue(number:N)` alias with the
# nodes in $STUB/o_r-N.json (default: none); each query is logged to $STUB/calls; $STUB/fail makes it fail.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
[ ! -f "$STUB/fail" ] || { echo "gh: HTTP 502" >&2; exit 1; }
q=""
for a in "$@"; do case "$a" in query=*) q="${a#query=}" ;; esac; done
echo "$q" >> "$STUB/calls"
printf '{"data":{'
first=true
while IFS=' ' read -r k o r n; do
  [ -n "$k" ] || continue
  f="$STUB/${o}_${r}-$n.json"; nodes="[]"; [ -f "$f" ] && nodes="$(cat "$f")"
  $first || printf ','; first=false
  printf '"%s":{"issue":{"subIssues":{"nodes":%s}}}' "$k" "$nodes"
done <<<"$(grep -oE 'i[0-9]+:repository\(owner:"[^"]+",name:"[^"]+"\)\{issue\(number:[0-9]+\)' <<<"$q" \
  | sed -E 's/^(i[0-9]+):repository\(owner:"([^"]+)",name:"([^"]+)"\)\{issue\(number:([0-9]+)\)$/\1 \2 \3 \4/')"
printf '}}\n'
SH
chmod +x "$tmp/bin/gh"
repo="$tmp/repo"; mkdir -p "$repo"
git -C "$repo" init -q; git -C "$repo" remote add origin https://github.com/o/r.git

node() { printf '{"number":%s,"state":"%s","repository":{"nameWithOwner":"%s"},"subIssuesSummary":{"total":%s,"completed":%s}}' "$@"; }
# o/r#1 parent: #2 open, #3 closed, #4 open parent of #5 (open) and #6 (closed), x/y#7 open (another repo).
echo "[$(node 2 OPEN o/r 0 0),$(node 3 CLOSED o/r 0 0),$(node 4 OPEN o/r 2 1),$(node 7 OPEN x/y 0 0)]" > "$STUB/o_r-1.json"
echo "[$(node 5 OPEN o/r 0 0),$(node 6 CLOSED o/r 0 0)]" > "$STUB/o_r-4.json"
# o/r#8: every sub-issue closed: not a parent.
echo "[$(node 9 CLOSED o/r 0 0)]" > "$STUB/o_r-8.json"

run() { bash "$scripts/expand-parent.sh" -C "$repo" "$@"; }

out="$(run o/r#10)"; rc=$?
eq "plain ticket: unchanged" "o/r#10" "$out"
eq "plain ticket: exit 0" 0 "$rc"
eq "plain ticket: one query" 1 "$(wc -l < "$STUB/calls" | tr -d ' ')"

out="$(run o/r#8)"
eq "all sub-issues closed: not a parent" "o/r#8" "$out"

rm -f "$STUB/calls"
out="$(run o/r#1)"
eq "nested parent: open leaves in order, closed left out" "$(printf 'o/r#2\no/r#5\nx/y#7')" "$out"
eq "nested parent: one query per level" 2 "$(wc -l < "$STUB/calls" | tr -d ' ')"
eq "nested parent: level 2 asks only the open parent" 1 "$(sed -n 2p "$STUB/calls" | grep -o 'issue(number:' | wc -l | tr -d ' ')"

out="$(run --report '#1' 10 o/r#2)"
eq "report, bare refs and dedupe" "$(printf 'parent o/r#1: o/r#2, o/r#5, x/y#7\no/r#2\no/r#5\nx/y#7\n10')" "$out"

out="$(run --report o/r#10)"
eq "report: no parent, no note" "o/r#10" "$out"

touch "$STUB/fail"
out="$(run o/r#1 2>/dev/null)"; rc=$?
eq "failed query: exit 1" 1 "$rc"
eq "failed query: nothing printed" "" "$out"
rm -f "$STUB/fail"

bash "$scripts/expand-parent.sh" >/dev/null 2>&1; eq "no refs: exit 2" 2 "$?"

echo "expand-parent: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
