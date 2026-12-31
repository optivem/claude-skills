#!/usr/bin/env bash
# Tests for scripts/similar.sh (optivem/claude-skills#1087): grouping by parent, `Touches:` files and labels. No
# network and no gh. Run: bash scripts/tests/similar.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() {  # $1 description, $2 expected, $3 got
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3"; fi
}
run() { bash "$scripts/similar.sh" -R o/r "$@" 2>"$tmp/err"; }
t=$'\t'
url=https://api.github.com/repos/o/r/issues

# A shared parent, from open-list lines (number, parent_issue_url).
out="$(run <<EOF2
{"number":1,"labels":["P1"],"parent_issue_url":"$url/9"}
{"number":2,"labels":["P1"],"parent_issue_url":"$url/9"}
{"number":3,"labels":[],"parent_issue_url":null}
EOF2
)"; ok "a shared parent" "o/r#1 o/r#2${t}parent o/r#9" "$out"

# Shared files: from a body's Touches line, a touches field, a directory and a part.
out="$(run <<'EOF2'
{"number":1,"body":"## Why\nx\n\nTouches: scripts/a.sh::f (new), LAYOUT.md\n"}
{"ref":"o/r#2","touches":"scripts/a.sh, README.md"}
{"ref":"o/r#3","touches":"docs/, LAYOUT.md, README.md"}
{"ref":"o/r#4","touches":"docs/x.md"}
EOF2
)"; ok "shared files, index files not counted" "o/r#1 o/r#2${t}files scripts/a.sh
o/r#3 o/r#4${t}files docs, docs/x.md" "$out"

# A shared label; priority, kind and state labels and from-users say nothing.
out="$(run <<'EOF2'
{"number":1,"labels":["Export","P2","bug","decision","from-users"]}
{"number":2,"labels":[{"name":"export"},{"name":"P2"},{"name":"bug"},{"name":"decision"},{"name":"from-users"}]}
EOF2
)"; ok "a shared label" "o/r#1 o/r#2${t}labels export" "$out"

# Every label the plugin creates is left out.
names="$(sed -n '/^names() {/,/^}/s/.*printf .%s.n. //p' "$scripts/priority.sh" | tr '\n' ' ')"
labels="$(printf '%s\n' $names | jq -R . | jq -sc .)"
out="$(run <<EOF2
{"number":1,"labels":$labels}
{"number":2,"labels":$labels}
EOF2
)"; ok "the plugin's own labels ($names)" "" "$out"
ok "the plugin's labels were read" 0 "$(grep -q 'pending-verification' <<<"$names"; echo $?)"

# No similarity, and a ticket without a Touches line.
none='{"number":1,"labels":["a"],"touches":"scripts/a.sh","parent_issue_url":null}
{"number":2,"labels":["b"],"touches":"scripts/b.sh"}
{"number":3,"body":"no line here, only a mention of Touches"}
{"number":4,"touches":null,"body":"Touches: scripts/a.sh"}'
out="$(run <<<"$none")"; rc=$?
ok "no similarity, no Touches line: nothing, exit 0" "0:" "$rc:$out"

# --json, and several things shared by the same tickets are one group.
two="{\"number\":1,\"labels\":[\"x\"],\"touches\":\"a/b.sh\",\"parent_issue_url\":\"$url/9\"}
{\"number\":2,\"labels\":[\"x\"],\"touches\":\"a/*.sh\",\"parent_issue_url\":\"$url/9\"}"
out="$(run --json <<<"$two")"
ok "one group as JSON" '{"tickets":["o/r#1","o/r#2"],"parent":"o/r#9","files":["a/*.sh","a/b.sh"],"labels":["x"]}' \
  "$(jq -c '{tickets,parent,files,labels}' <<<"$out" | tr -d '\r')"

# --to: the tickets like the finished ones, the parent first, then files, then labels.
printf '%s\n' "{\"number\":1,\"labels\":[\"x\"],\"touches\":\"s/a.sh\",\"parent_issue_url\":\"$url/9\"}" \
  '{"number":2,"labels":["x"]}' '{"number":3,"touches":"s/a.sh"}' '{"number":4,"labels":["y"]}' \
  "{\"number\":5,\"parent_issue_url\":\"$url/9\"}" >"$tmp/list.jsonl"
ok "--to ranks by similarity" "o/r#5${t}parent o/r#9
o/r#3${t}files s/a.sh
o/r#2${t}labels x" "$(run --to '#1' "$tmp/list.jsonl")"
ok "--to --json" '{"ref":"o/r#1","parent":null,"files":["s/a.sh"],"labels":[]}' "$(run --json --to o/r#3 "$tmp/list.jsonl")"
run --to '#8' "$tmp/list.jsonl" >/dev/null; ok "--to a ticket not in the input: exit 1" 1 $?
ok "and says which" 0 "$(grep -q 'o/r#8' "$tmp/err"; echo $?)"

# Errors are loud.
out="$(run <<<'{"ref":"o/r#1","error":"could not read"}')"; rc=$?
ok "an unreadable ticket is named, not grouped" "0:0" "$rc:$(grep -q 'o/r#1' "$tmp/err"; echo $?)"
run <<<'not json' >/dev/null; ok "bad input: exit 1" 1 $?
run <<<'{"title":"x"}' >/dev/null; ok "a line without ref or number: exit 1" 1 $?
run --bogus </dev/null >/dev/null; ok "unknown option: exit 2" 2 $?

echo "similar.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
