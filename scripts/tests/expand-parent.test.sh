#!/usr/bin/env bash
# Tests for scripts/expand-parent.sh (optivem/claude-skills#802) with `gh` stubbed by path: a plain ticket comes back
# unchanged, a parent becomes its open sub-issues (a closed one left out), a nested parent is expanded recursively with
# one GraphQL query per level, a bare #N resolves to the clone's repo, --report names each parent, a ref named twice is
# printed once, and a failed query exits 1 with nothing printed; --roots ranks the epic's root blockers (one freeing 3
# sub-issues before one freeing 1; a blocker's own open blocker is the root, optivem/claude-skills#835). Throwaway git
# clone, no network.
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
# nodes in $STUB/o_r-N.json (default: none), a blockedBy query with $STUB/b_o_r-N.json; each query is logged to
# $STUB/calls; $STUB/fail makes it fail. A REST `api ... repos/o/r/issues/N --jq <f>` applies <f> to $STUB/i_o_r-N.json.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
[ ! -f "$STUB/fail" ] || { echo "gh: HTTP 502" >&2; exit 1; }
q="" path="" jqf="" prev=""
for a in "$@"; do
  case "$a" in query=*) q="${a#query=}" ;; repos/*/issues/*) path="$a" ;; esac
  [ "$prev" != --jq ] || jqf="$a"; prev="$a"
done
if [ -n "$path" ]; then
  f="$(sed -E 's#^repos/([^/]+)/([^/]+)/issues/([0-9]+)$#i_\1_\2-\3.json#' <<<"$path")"
  echo "rest $path" >> "$STUB/calls"; jq -c "${jqf:-.}" "$STUB/$f"; exit
fi
echo "$q" >> "$STUB/calls"
pre=""; field=subIssues; case "$q" in *blockedBy*) pre="b_"; field=blockedBy ;; esac
printf '{"data":{'
first=true
while IFS=' ' read -r k o r n; do
  [ -n "$k" ] || continue
  f="$STUB/$pre${o}_${r}-$n.json"; nodes="[]"; [ -f "$f" ] && nodes="$(cat "$f")"
  $first || printf ','; first=false
  printf '"%s":{"issue":{"%s":{"nodes":%s}}}' "$k" "$field" "$nodes"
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
out="$(run --report o/r#8)"
eq "closed parent for a rollup: itself only, no note, no closed sub-issue" "o/r#8" "$out"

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

# --roots: epic o/r#30 with sub-issues #31 #32 #33 #34. #31, #32 and #33 are blocked by x/y#40 (Ready, P2); #34 is blocked
# by x/y#50, which is itself blocked by x/y#51 (Backlog, P0): the root is #51, freeing 1, via #50. #32 is also blocked
# by #31, inside the epic: left out.
blk() { printf '{"number":%s,"state":"%s","repository":{"nameWithOwner":"%s"}}' "$@"; }
iss() { printf '{"number":%s,"title":"%s","state":"open","created_at":"%s","labels":%s,"status":%s}' "$@"; }
echo "[$(node 31 OPEN o/r 0 0),$(node 32 OPEN o/r 0 0),$(node 33 OPEN o/r 0 0),$(node 34 OPEN o/r 0 0)]" > "$STUB/o_r-30.json"
for n in 31 33; do echo "[$(blk 40 OPEN x/y)]" > "$STUB/b_o_r-$n.json"; done
echo "[$(blk 40 OPEN x/y),$(blk 31 OPEN o/r),$(blk 41 CLOSED x/y)]" > "$STUB/b_o_r-32.json"
echo "[$(blk 50 OPEN x/y)]" > "$STUB/b_o_r-34.json"
echo "[$(blk 51 OPEN x/y)]" > "$STUB/b_x_y-50.json"
iss 40 "Shared fix" 2026-03-01T00:00:00Z '[{"name":"P2"}]' '{"name":"Todo"}' > "$STUB/i_x_y-40.json"
iss 51 "Root cause" 2026-01-01T00:00:00Z '[{"name":"P0"}]' '{"name":"Backlog"}' > "$STUB/i_x_y-51.json"
rm -f "$STUB/calls"
out="$(run --roots o/r#30)"; rc=$?
eq "roots: exit 0" 0 "$rc"
eq "roots: ranked by freed sub-issues, the chain's end is the root, then the work list" \
  "$(printf 'root x/y#40 queue-wait frees=3 P2 2026-03-01 blocks=o/r#31,o/r#32,o/r#33 via=- Shared fix\nroot x/y#51 needs-refining frees=1 P0 2026-01-01 blocks=o/r#34 via=x/y#50 Root cause\no/r#31\no/r#32\no/r#33\no/r#34')" "$out"
eq "roots: only the roots are read over REST" 2 "$(grep -c '^rest ' "$STUB/calls")"
eq "roots: an intermediate blocker is not read" 0 "$(grep -c 'issues/50$' "$STUB/calls")"

# Ties: the same number freed, then priority, then oldest.
echo "[$(blk 60 OPEN x/y)]" > "$STUB/b_o_r-33.json"
iss 60 "Older P2" 2025-12-01T00:00:00Z '[]' '{"name":"In progress"}' > "$STUB/i_x_y-60.json"
out="$(run --roots o/r#30 | grep '^root' | cut -d' ' -f2-4)"
eq "roots: ties by priority, then oldest" "$(printf 'x/y#40 queue-wait frees=2\nx/y#51 needs-refining frees=1\nx/y#60 queue-wait frees=1')" "$out"

out="$(run --roots o/r#10)"
eq "roots: no blocker, the list alone" "o/r#10" "$out"

echo "expand-parent: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
