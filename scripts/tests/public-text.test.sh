#!/usr/bin/env bash
# Tests for scripts/public-text.sh (optivem/claude-skills#973) through the scripts that write issue text, `gh` stubbed:
# text for a public repo that names a private repo is refused. No network. Run: bash scripts/tests/public-text.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$(cd "$(dirname "$0")" && pwd)/ticket-lock-stub.sh"
pass=0; fail=0
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH" HOME="$tmp/home" OPTIVEM_BODY_SETTLE=0; mkdir -p "$HOME/.claude"
cd "$tmp"   # no repo settings but the ones below
printf '%s\n' '{"homeRepo":"acme/records","namedPrivateRepos":["Acme/Shown"]}' > "$HOME/.claude/optivem.json"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
printf '%s\n' "$*" >> "$STUB_DIR/calls"
case "$*" in
  "api repos/pub/app --jq .visibility"|"api repos/optivem/claude-skills --jq .visibility") [ -z "${STUB_VIS_FAIL:-}" ] || { echo "gh: HTTP 502" >&2; exit 1; }; echo public ;;
  "api repos/acme/records --jq .visibility"|"api repos/acme/secret-shop --jq .visibility") echo private ;;
  "api user --jq .login") echo me ;;
  *"X-GitHub-Api-Version"*"repos/pub/app/issues/1 "*) echo '{"assignees":[],"status":"","author":"x","pbug":false}' ;;
  "api --paginate user/repos?visibility=private"*) [ -z "${STUB_LIST_FAIL:-}" ] || { echo "gh: HTTP 401" >&2; exit 1; }
    [ -z "${STUB_LIST_BLOCKED:-}" ] || { echo "gh: sessions are bound to their configured repositories (HTTP 403)" >&2; exit 1; }
    printf 'acme/Secret-Shop\nacme/records\nacme/shown\nacme/app\nacme/other-hidden\n' ;;
  *"--jq .body // "*) printf '## Tickets\n' ;;
  "api repos/pub/app/issues/1") echo '{"state":"open","labels":[]}' ;;
  *) echo "ok" ;;
esac
SH
chmod +x "$tmp/bin/gh"
case=""
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { local s="$1"; shift; rm -f "$STUB_DIR/calls"; : > "$STUB_DIR/calls"; out="$(bash "$scripts/$s" "$@" 2>"$tmp/err")"; rc=$?; }
wrote() { grep -qE -- '-X (POST|PATCH)| -F body=| -f (body|title)=' "$STUB_DIR/calls"; }
refused() { ok "exit 1 (got $rc: $(cat "$tmp/err"))" "$([ "$rc" -eq 1 ]; echo $?)"; ok "nothing written" "$(! wrote; echo $?)"; }
written() { ok "rc0 (got $rc: $(cat "$tmp/err"))" "$rc"; ok "written" "$(wrote; echo $?)"; }
err() { grep -qF -- "$1" "$tmp/err"; echo $?; }
body() { printf '%b' "$1" > "$tmp/f.md"; }

body 'Why\nSource: acme/secret-shop#4 run\n'
case="create"; run issue.sh create pub/app "T" "$tmp/f.md"; refused
ok "names the line" "$(err 'body line 2 names the private repo acme/secret-shop: Source: acme/secret-shop#4 run')"
ok "suggests the wording" "$(err 'a run in a private repo')"; ok "suggests the setting" "$(err namedPrivateRepos)"
ok "names no other private repo" "$(! grep -qi 'other-hidden' "$tmp/err"; echo $?)"
case="comment"; run issue.sh comment pub/app#1 "$tmp/f.md"; refused
case="set-body"; run issue.sh set-body pub/app#1 "$tmp/f.md"; refused
body 'text\n'
case="create title"; run issue.sh create pub/app "Fix for secret-shop#4" "$tmp/f.md"; refused; ok "title" "$(err 'title line 1 names the private repo secret-shop:')"
case="title"; run issue.sh title pub/app#1 "as in acme/secret-shop."; refused
for t in 'see https://github.com/acme/secret-shop/issues/4' 'clone https://github.com/acme/secret-shop.git' '(secret-shop#12)'; do
  body "$t\r\n"; case="form: $t"; run issue.sh comment pub/app#1 "$tmp/f.md"; refused
done
case="decision line"; run issue-body.sh pub/app#1 --decision "- as acme/secret-shop does"; refused
printf '## Diagnosis\nseen in acme/secret-shop\n' > "$tmp/sec.md"
case="append section"; run issue-body.sh pub/app#1 --append-section "$tmp/sec.md"; refused
body 'seen in acme/secret-shop\n'
case="close"; run close.sh pub/app#1 "$tmp/f.md"; refused
case="improve file"; run improve.sh file "t" "$tmp/f.md"; refused
case="improve plus-one"; run improve.sh plus-one 3 "$tmp/f.md"; refused
case="run-ticket open"; run run-ticket.sh open implement --repo pub/app --item "acme/secret-shop#4 a title"; ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"; ok "no issue" "$(! grep -q 'title=' "$STUB_DIR/calls"; echo $?)"
case="run-ticket comment"; run run-ticket.sh comment acme/secret-shop#2 pub/app#1
ok "exit 1 (got $rc: $(cat "$tmp/err"))" "$([ "$rc" -eq 1 ]; echo $?)"; ok "says why" "$(err 'names the private repo acme/secret-shop')"
ok "no comment on the public ticket" "$(! grep -q 'repos/pub/app/issues/1/comments' "$STUB_DIR/calls"; echo $?)"
ok "heartbeat on the run ticket" "$(grep -qF 'repos/acme/secret-shop/issues/2/comments -f body=Started pub/app#1' "$STUB_DIR/calls"; echo $?)"
case="claim"; run issue.sh claim pub/app#1 --run acme/secret-shop#2; refused
ok "names the settings" "$(err 'set homeRepo or namedPrivateRepos to the run-record repo')"
case="run-ticket close"; run run-ticket.sh close pub/app#2 --summary "shipped acme/secret-shop#4"; refused

body 'acme/records#3, acme/shown#4, shown#4, records#1; the secret-shop word, scripts/lib.sh, acme/secret-shop-docs, x/secret-shop#1, app#7\n'
case="allowed and look-alikes"; run issue.sh comment pub/app#1 "$tmp/f.md"; written
body '_acme/secret-shop_\n'
case="underscore italics"; run issue.sh comment pub/app#1 "$tmp/f.md"; refused
body 'as _secret-shop#4_.\n'
case="underscore italics, short"; run issue.sh comment pub/app#1 "$tmp/f.md"; refused
body 'my_acme/secret-shop, acme/secret-shop_x, my_secret-shop#1, _x_acme/secret-shop\n'
case="underscore inside a name"; run issue.sh comment pub/app#1 "$tmp/f.md"; written
body 'see acme/secret-shop#4\n'
case="private target"; run issue.sh comment acme/records#1 "$tmp/f.md"; written; ok "no repo list" "$(! grep -q user/repos "$STUB_DIR/calls"; echo $?)"
body 'plain words, no reference\n'
case="no reference"; run issue.sh comment pub/app#1 "$tmp/f.md"; written; ok "no visibility call" "$(! grep -q visibility "$STUB_DIR/calls"; echo $?)"
body 'see o/r#4\n'
case="visibility unread"; STUB_VIS_FAIL=1 run issue.sh comment pub/app#1 "$tmp/f.md"; refused; ok "says what failed" "$(err 'could not read whether it is public')"
case="list unread"; STUB_LIST_FAIL=1 run issue.sh comment pub/app#1 "$tmp/f.md"; refused; ok "says what failed" "$(err 'could not list the account')"
case="list blocked"; STUB_LIST_BLOCKED=1 run issue.sh comment pub/app#1 "$tmp/f.md"
ok "exit 5 (got $rc)" "$([ "$rc" -eq 5 ]; echo $?)"; ok "nothing written" "$(! wrote; echo $?)"; ok "cloud message" "$(err "can't run from this session")"
printf '%s\n' '{"namedPrivateRepos":"acme/shown"}' > "$HOME/.claude/optivem.json"
case="setting unread"; run issue.sh comment pub/app#1 "$tmp/f.md"; refused; ok "names the setting" "$(err 'namedPrivateRepos setting')"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
