#!/usr/bin/env bash
# Tests for the migrations under scripts/migrations/ with `gh` stubbed (optivem/claude-skills#258):
# 001-status-labels.sh: pending while `status: *` labels exist; show names the issues; apply sets each open issue's
# native status and deletes the labels; an unknown status label stops it. 002-removed-settings.sh drops the removed
# settings keys from both settings files. 003-deferred-to-stuck.sh relabels the tickets a plugin run deferred (label
# event plus its Not refined/Deferred comment) and leaves the user's. No network.
# Covers: scripts/migrations/
# Run: bash scripts/tests/migrations.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home" STUB_DIR="$tmp/stub" PATH="$tmp/bin:$PATH"
mkdir -p "$HOME" "$STUB_DIR" "$tmp/bin"

# gh stub: labels from $STUB_DIR/labels (deleted ones removed), issues per label; every call logged.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
all="$*"
case "$*" in
  "api --paginate repos/o/r/labels?per_page=100 --jq "*) f="${all##*--jq }"
    jq -R -s 'split("\n") | map(select(length > 0) | {name: .})' "$STUB_DIR/labels" | jq -r "$f" ;;
  *"labels=status: ready"*) printf '1\n2\n' ;;
  *"labels=status: in-progress"*) printf '3\n' ;;
  *"labels=status: "*|*"labels=Status: "*) ;;
  *"-X PATCH repos/o/r/issues/"*) echo '{}' ;;
  "api -X DELETE repos/o/r/labels/"*) l="${all##*/labels/}"; l="$(printf '%b' "${l//%/\\x}")"
    grep -vxF "$l" "$STUB_DIR/labels" > "$STUB_DIR/l2"; mv "$STUB_DIR/l2" "$STUB_DIR/labels" ;;
  *) echo "gh stub: unexpected: $*" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
m="$scripts/migrations/001-status-labels.sh"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n%s\n' "$case" "$1" "$out"; fi; }
run() { rm -f "$STUB_DIR/calls"; out="$(bash "$m" "$1" o/r "$tmp" 2>&1)"; rc=$?; }

printf '%s\n' P1 "status: ready" "status: in-progress" "Status: done" > "$STUB_DIR/labels"
case="check, pending"
run check
ok "exit 0 (got $rc)" "$rc"
ok "names the labels" "$([ "$out" = '3 status label(s) left: status: ready, status: in-progress, Status: done' ]; echo $?)"

case="show"
run show
ok "exit 0 (got $rc)" "$rc"
ok "ready -> Todo with its issues" "$(grep -qF "label 'status: ready' -> status Todo on 2 open issue(s): #1, #2" <<<"$out"; echo $?)"
ok "writes nothing" "$(! grep -qE 'PATCH|DELETE' "$STUB_DIR/calls"; echo $?)"

case="apply"
run apply
ok "exit 0 (got $rc)" "$rc"
ok "statuses set" "$(grep -qF 'PATCH repos/o/r/issues/1 -f status=Todo' "$STUB_DIR/calls" && grep -qF 'PATCH repos/o/r/issues/3 -f status=In progress' "$STUB_DIR/calls"; echo $?)"
ok "with the API version header" "$(grep -F 'PATCH' "$STUB_DIR/calls" | grep -qF 'X-GitHub-Api-Version: 2026-03-10'; echo $?)"
ok "labels deleted" "$(grep -qF 'DELETE repos/o/r/labels/status%3A%20ready' "$STUB_DIR/calls" && grep -qF 'DELETE repos/o/r/labels/Status%3A%20done' "$STUB_DIR/calls"; echo $?)"

case="check after apply"
run check
ok "nothing left: exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"

case="an unknown status label"
printf '%s\n' "status: blocked" > "$STUB_DIR/labels"
run apply
ok "exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"
ok "names it" "$(grep -q "label 'status: blocked' of o/r has no native status" <<<"$out"; echo $?)"
ok "deletes nothing" "$(! grep -q DELETE "$STUB_DIR/calls"; echo $?)"

case="through migrate.sh"
printf '%s\n' "status: ready" > "$STUB_DIR/labels"
git init -q "$tmp/repo"; git -C "$tmp/repo" remote add origin https://github.com/o/r.git
out="$(bash "$scripts/migrate.sh" list -C "$tmp/repo" 2>&1)"; rc=$?
ok "listed as pending" "$(grep -qx 'pending o/r 001-status-labels: 1 status label(s) left: status: ready' <<<"$out"; echo $?)"

# 002-removed-settings.sh (optivem/claude-skills#281): drops repoBoard, dependencyBoard, statusSource and statuses.
m="$scripts/migrations/002-removed-settings.sh"
mkdir -p "$tmp/repo/.claude" "$HOME/.claude"
printf '{"$schema": "x", "repoBoard": "none", "readyTarget": 3}\n' > "$tmp/repo/.claude/optivem.json"
printf '{"dependencyBoard": 29, "statuses": {"ready": "Todo"}, "homeRepo": "o/home"}\n' > "$HOME/.claude/optivem.json"
run2() { out="$(bash "$m" "$1" o/r "$tmp/repo" 2>&1)"; rc=$?; }
case="002 check"; run2 check
ok "pending (got $rc)" "$rc"
ok "names both files" "$(grep -q 'removed keys left in 2 file(s)' <<<"$out"; echo $?)"
case="002 show"; run2 show
ok "lists the keys" "$(grep -q 'drop from .*optivem.json: dependencyBoard, statuses' <<<"$out" && grep -q ': repoBoard$' <<<"$out"; echo $?)"
case="002 apply"; run2 apply
ok "exit 0 (got $rc)" "$rc"
ok "repo file keeps the rest" "$(jq -e '. == {"$schema": "x", "readyTarget": 3}' "$tmp/repo/.claude/optivem.json" >/dev/null; echo $?)"
ok "user file keeps the rest" "$(jq -e '. == {"homeRepo": "o/home"}' "$HOME/.claude/optivem.json" >/dev/null; echo $?)"
case="002 check after apply"; run2 check
ok "nothing left (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
case="002 invalid JSON"; printf '{' > "$tmp/repo/.claude/optivem.json"; run2 check
ok "exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"

# 003-deferred-to-stuck.sh (optivem/claude-skills#655): plugin-deferred tickets become stuck, the user's own keep deferred.
# #5: label by me + a "Not refined" comment by me 30 s later (the plugin's); #6: label only (the user's); #7: the comment
# is by someone else; #8: the comment is a day later.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
all="$*"; f="${all##*--jq }"
ev() { jq -nc --arg t "$1" --arg a "$2" '[{event:"labeled",label:{name:"deferred"},created_at:$t,actor:{login:$a}},{event:"assigned",created_at:$t}]'; }
cm() { jq -nc --arg t "$1" --arg u "$2" --arg b "$3" '[{created_at:$t,user:{login:$u},body:$b}]'; }
case "$*" in
  *"-X POST repos/o/r/issues/"*|*"-X DELETE repos/o/r/issues/"*) echo '{}' ;;
  *"repos/o/r/issues -f state=open -f labels=deferred"*) echo '[{"number":5,"title":"five"},{"number":6,"title":"six"},{"number":7,"title":"seven"},{"number":8,"title":"eight"},{"number":9,"title":"a pr","pull_request":{}}]' | jq -r "$f" ;;
  *"issues/5/events"*) ev 2026-01-01T10:00:00Z me | jq -r "$f" ;;
  *"issues/5/comments"*) cm 2026-01-01T10:00:30Z me "Not refined: big, not split." | jq -r "$f" ;;
  *"issues/6/events"*) ev 2026-01-01T10:00:00Z me | jq -r "$f" ;;
  *"issues/6/comments"*) echo '[]' | jq -r "$f" ;;
  *"issues/7/events"*) ev 2026-01-01T10:00:00Z me | jq -r "$f" ;;
  *"issues/7/comments"*) cm 2026-01-01T10:00:30Z other "Not refined: x" | jq -r "$f" ;;
  *"issues/8/events"*) ev 2026-01-01T10:00:00Z me | jq -r "$f" ;;
  *"issues/8/comments"*) cm 2026-01-02T10:00:00Z me "Deferred: x" | jq -r "$f" ;;
  *) echo "gh stub: unexpected: $*" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
m="$scripts/migrations/003-deferred-to-stuck.sh"
run3() { rm -f "$STUB_DIR/calls"; out="$(bash "$m" "$1" o/r "$tmp" 2>&1)"; rc=$?; }
case="003 check"; run3 check
ok "pending (got $rc)" "$rc"
ok "names only #5" "$([ "$out" = '1 ticket(s) the plugin deferred: #5' ]; echo $?)"
case="003 show"; run3 show
ok "lists #5, writes nothing" "$([ "$out" = 'relabel #5 deferred -> stuck: five' ] && ! grep -qE 'POST|DELETE' "$STUB_DIR/calls"; echo $?)"
case="003 apply"; run3 apply
ok "exit 0 (got $rc)" "$rc"
ok "lists it for the user" "$(grep -qx 'relabelled o/r#5 deferred -> stuck: five' <<<"$out"; echo $?)"
ok "stuck added, deferred removed, comment posted on #5 only" "$(grep -qF 'POST repos/o/r/issues/5/labels -f labels[]=stuck' "$STUB_DIR/calls" && grep -qF 'DELETE repos/o/r/issues/5/labels/deferred' "$STUB_DIR/calls" && grep -qF 'POST repos/o/r/issues/5/comments' "$STUB_DIR/calls" && ! grep -E 'POST|DELETE' "$STUB_DIR/calls" | grep -qE 'issues/(6|7|8)/'; echo $?)"

echo "migrations: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
