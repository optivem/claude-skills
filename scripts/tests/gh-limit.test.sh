#!/usr/bin/env bash
# Tests for the gh wrapper of scripts/lib.sh at GitHub's rate limits (optivem/claude-skills#1106): the hourly limit
# waits until the reset, the short-term one as long as Retry-After says (else a minute) and gives up after a few tries,
# another failure is not retried, and a low allowance slows a batch down. A stub gh, no network, no real waiting.
# Run: bash scripts/tests/gh-limit.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
eq() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '  want: %s\n  got:  %s\n' "$2" "$3"; fi; }
ok() { if [ "$2" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
mkdir -p "$tmp/bin"
# gh: `api rate_limit` and `api -i user` answer from $RESET/$LEFT and $RETRY; any other call fails with $MSG for its
# first $FAILS tries, printing half a page, then succeeds. Each call is logged.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$T/calls"
case "$*" in
  "api rate_limit"*min_by*) echo "${LEFT:-5000} ${RESET:-0}"; exit 0 ;;
  "api rate_limit"*) [ -z "${RATE_FAIL:-}" ] || { echo "HTTP 502: Bad Gateway" >&2; exit 1; }; [ -z "${RESET:-}" ] || echo "$RESET"; exit 0 ;;
  "api -i user") printf 'HTTP/2.0 403 Forbidden\r\n'; [ -z "${RETRY:-}" ] || printf 'Retry-After: %s\r\n' "$RETRY"; exit 1 ;;
esac
case "$*" in *"--input -"*) cat >>"$T/stdin" ;; esac
n=$(($(cat "$T/n" 2>/dev/null || echo 0) + 1)); echo "$n" >"$T/n"
if [ "$n" -le "${FAILS:-0}" ]; then echo "half"; echo "$MSG" >&2; exit 1; fi
echo "done"
SH
cat > "$tmp/bin/nap" <<'SH'
#!/usr/bin/env bash
echo "$1" >>"$T/naps"
SH
chmod +x "$tmp/bin/gh" "$tmp/bin/nap"
export T="$tmp" PATH="$tmp/bin:$PATH" OPTIVEM_GH_SLEEP=nap OPTIVEM_GH_NOW=1000 OPTIVEM_GH_WAIT_LOG="$tmp/waits.log"
unset OPTIVEM_GH_TIMEOUT OPTIVEM_GH_PACE OPTIVEM_GH_TRIES OPTIVEM_GH_WAIT OPTIVEM_GH_LOW
reset() { rm -f "$tmp"/calls "$tmp"/n "$tmp"/naps "$tmp"/waits.log "$tmp"/stdin; }
# run <function> <args...> in a fresh shell with only the wrapper; sets out, err, rc.
run() { out="$(bash -c 'OPTIVEM_GH_LIB_ONLY=1 . "$0"; "$@"' "$scripts/lib.sh" "$@" 2>"$tmp/err" </dev/null)"; rc=$?; err="$(cat "$tmp/err")"; }
naps() { paste -sd ' ' "$tmp/naps" 2>/dev/null; }
tries() { cat "$tmp/n"; }
hourly='gh: API rate limit exceeded for user ID 1. (HTTP 403)'
short='gh: You have exceeded a secondary rate limit. Please wait a few minutes (HTTP 403)'

reset; FAILS=1 MSG="$hourly" RESET=1600 run gh_t api repos/o/r
eq "hourly: succeeds after the wait" "0 done" "$rc $out"
eq "hourly: waits until the reset" "601" "$(naps)"
eq "hourly: the same step once more" "2" "$(tries)"
ok "hourly: said and recorded, with how long" "$(grep -q 'rate limit (hourly): waiting 601 s' "$tmp/waits.log" && grep -q 'waiting 601 s' "$tmp/err"; echo $?)"

reset; FAILS=1 MSG="$hourly" RESET=99999 run gh_t api repos/o/r
eq "hourly: at most an hour" "3600" "$(naps)"

reset; FAILS=1 MSG="$short" RETRY=90 run gh_t api repos/o/r
eq "short: as long as Retry-After says" "90" "$(naps)"
reset; FAILS=2 MSG="$short" run gh_t api repos/o/r
eq "short: a minute without Retry-After" "60 60" "$(naps)"
eq "short: succeeds, with the last try's output only" "0 done" "$rc $out"
reset; FAILS=99 MSG="$short" run gh_t api repos/o/r
eq "short: a few tries, then the step fails" "1 4 60 60 60" "$rc $(tries) $(naps)"
ok "short: told apart in the message" "$(grep -q 'rate limit (short): giving up after 3 waits' "$tmp/err"; echo $?)"

reset; FAILS=99 MSG='gh: Resource not accessible by integration (HTTP 403)' run gh_t api repos/o/r
eq "another failure: not retried, no wait" "1 1 " "$rc $(tries) $(naps)"
ok "another failure: its own message only" "$([ "$err" = 'gh: Resource not accessible by integration (HTTP 403)' ]; echo $?)"

reset; FAILS=99 MSG="$hourly" OPTIVEM_GH_WAIT=0 run gh_t api repos/o/r
eq "OPTIVEM_GH_WAIT=0: fails at once" "1 1 " "$rc $(tries) $(naps)"

reset; printf body | FAILS=1 MSG="$short" RETRY=5 bash -c 'OPTIVEM_GH_LIB_ONLY=1 . "$0"; gh_t api -X PUT x --input -' "$scripts/lib.sh" >/dev/null 2>&1
eq "a body from stdin is sent again" "bodybody" "$(cat "$tmp/stdin")"

reset; FAILS=1 MSG="$hourly" RATE_FAIL=1 run gh_t api repos/o/r
eq "hourly, reset unreadable: a long wait, so three cover the hour" "1200" "$(naps)"
ok "hourly, reset unreadable: said and recorded, with the cause" "$(grep -q 'waiting 1200 s (the reset time could not be read from gh api rate_limit: HTTP 502' "$tmp/waits.log"; echo $?)"

# A refusal with allowance left (rate_limit lists no used-up resource, optivem/claude-skills#1141): asked again after a
# minute and longer, never sooner, then given up; each one logged with its time, script and kind.
reset; FAILS=1 MSG="$hourly" run gh_t api repos/o/r
eq "unlisted: a minute, not 20" "0 done 60" "$rc $out $(naps)"
ok "unlisted: the kind, the script and GitHub's headers are logged" "$(grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[^ ]+ GitHub rate limit \(unlisted\): waiting 60 s .*HTTP/2.0 403 Forbidden.*repeating: gh api repos/o/r \[[^]]+\]$' "$tmp/waits.log"; echo $?)"
reset; FAILS=1 MSG="$hourly" RETRY=200 run gh_t api repos/o/r
eq "unlisted: Retry-After is honoured" "200" "$(naps)"
reset; FAILS=99 MSG="$hourly" run gh_t api repos/o/r
eq "unlisted: longer each time, five times the tries" "1 60 120 240 300 300 300 300 300 300 300 300 300 300 300 300" "$rc $(naps)"
ok "unlisted: gives up with a clear message, also in the log" "$(grep -q 'rate limit (unlisted): giving up after 15 waits: gh api repos/o/r' "$tmp/err" && grep -q 'giving up after 15 waits' "$tmp/waits.log"; echo $?)"
eq "unlisted: the headers are asked for once" "1" "$(grep -c '^api -i user' "$tmp/calls")"
reset; FAILS=99 MSG="$hourly" OPTIVEM_GH_WAIT=0 run gh_t api repos/o/r
ok "a refusal that is never waited for is logged too" "$(grep -q 'rate limit (hourly): giving up after 0 waits: gh api repos/o/r \[' "$tmp/waits.log"; echo $?)"

# Every GitHub call of the scripts goes through gh_t or ghs: a command in `if`, `$( )`, `&&`, `||`, a group or a
# subshell, behind `VAR=x`, `timeout`, `limited`, `env` or `xargs`, and a `gh optivem` subcommand that calls GitHub.
# (`(gh` in the middle of a message is prose, so `(` and `{` count with a space after them or right after a command start.)
start='(^|\$\(|&&|\|\||[;|]|[({][[:space:]]|\b(if|elif|while|until|then|else|do)[[:space:]])[[:space:]]*(![[:space:]]*)?(\([[:space:]]*)?'
assign='([A-Za-z_][A-Za-z0-9_]*=("[^"]*"|[^[:space:]]*)[[:space:]]+)*'
wrapper='((limited|timeout|env|xargs|command|exec|nohup|nice|time)[[:space:]]+(("[^"]*"|[^[:space:];&|"]+)[[:space:]]+)*)?'
calls='gh[[:space:]]+((api|issue|pr|run|repo|label|search|variable|secret|workflow|release)[[:space:]]|optivem[[:space:]]+[a-z]|extension[[:space:]]+(install|upgrade|remove))'
re="$start$assign$wrapper$calls"
for line in 'gh api x' 'x="$(gh api x)"' 'rc=0; A="$w" limited "$((t * 5))" gh optivem actions status' 'timeout -k 5 20 gh issue view 1' \
  'xargs gh api x' 'if (gh api x); then' '{ gh pr list; }' '( gh run list )' 'GH_TOKEN=x gh api x' 'if ! gh optivem tickets list; then' 'a || gh extension upgrade optivem'; do
  ok "the direct-call pattern catches: $line" "$(grep -qE "$re" <<<"$line"; echo $?)"
done
for line in 'gh_t api x' 'command -v gh >/dev/null' 'gh extension list' 'gh optivem --version' 'OPTIVEM_GH_TIMEOUT=0 gh_t optivem sync'; do
  ok "the direct-call pattern leaves: $line" "$(! grep -qE "$re" <<<"$line"; echo $?)"
done
# A comment, a printed fix hint and an allow rule (`Bash(...)`) are no call.
direct="$(grep -rnE "$re" "$scripts" --include='*.sh' --exclude-dir=tests | grep -vE "^[^:]+:[0-9]+:[[:space:]]*#|fix: |to switch: |Bash\(")"
eq "no direct gh call is left in the scripts" "" "$direct"

# A time limit does not count the waits (each-repo.sh, preflight.sh read them from $OPTIVEM_GH_WAITS).
reset; rm -f "$tmp/w"; FAILS=1 MSG="$short" RETRY=90 OPTIVEM_GH_WAITS="$tmp/w" run gh_t api repos/o/r
eq "the wait is recorded for a time limit" "90" "$(cat "$tmp/w" 2>/dev/null)"

# `gh optivem actions status --json` puts a limited read in its JSON on stdout.
cat > "$tmp/bin/gh.actions" <<'SH'
#!/usr/bin/env bash
case "$*" in "api -i user") exit 1 ;; esac
n=$(($(cat "$T/n" 2>/dev/null || echo 0) + 1)); echo "$n" >"$T/n"
[ "$n" -gt 1 ] || { echo '{"repos":[{"errors":["could not list the workflows: You have exceeded a secondary rate limit"]}]}'; exit 1; }
echo '{"repos":[{"errors":[]}]}'
SH
mkdir -p "$tmp/actions"; mv "$tmp/bin/gh.actions" "$tmp/actions/gh"; chmod +x "$tmp/actions/gh"
reset; PATH="$tmp/actions:$PATH" run gh_t optivem actions status --json
eq "actions status: a limit named in the JSON is waited out" "0 2 60" "$rc $(tries) $(naps)"

# ghs: a GraphQL limit is not taken for a blocked session.
reset; FAILS=99 MSG='gh: API rate limit exceeded (HTTP 403)' OPTIVEM_GH_TRIES=1 RESET=1001 \
  bash -c '. "$0"; ghs api graphql' "$scripts/lib.sh" >/dev/null 2>"$tmp/err"; rc=$?
eq "ghs: a limited call is an ordinary failure, not exit 5" "1" "$rc"

reset; LEFT=100 RESET=1500 run eval 'gh_pace; gh_t api x'
eq "low allowance: slows down before each call" "5" "$(naps)"
reset; LEFT=4000 run eval 'gh_pace; gh_t api x'
eq "enough allowance: no slowing" "" "$(naps)"

reset; LEFT=100 RESET=1500 OPTIVEM_GH_WAIT=0 run eval 'gh_pace; gh_t api x'
eq "a hook is never slowed down" "" "$(naps)"
# A per-ticket batch checks the allowance first: par_read, and each script that loops over tickets.
reset; LEFT=100 RESET=1500 bash -c '. "$0"; f() { :; }; par_read "$1" f a b' "$scripts/lib.sh" "$tmp" >/dev/null 2>&1
ok "par_read of two items reads the allowance" "$(grep -q '^api rate_limit' "$tmp/calls"; echo $?)"
for f in prework ticket-progress close run-ticket topics epic-next in-progress lane-cleanup pick morning next-refine review-record issue; do
  ok "$f.sh checks the allowance before its batch" "$(grep -qE '(\|\| |then )gh_pace' "$scripts/$f.sh"; echo $?)"
done

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
