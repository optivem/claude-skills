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

# Every GitHub call of the scripts goes through gh_t or ghs: a command in `if`, `$( )`, `&&` or `||` position too.
direct="$(grep -rnE '(^|\$\(|&&|\|\||[;|]|\b(if|elif|while|until|then|else|do))[[:space:]]*(![[:space:]]*)?gh (api|issue|pr|run|repo|label|search|variable|secret|workflow|release) ' \
  "$scripts" --include='*.sh' --exclude-dir=tests | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#|fix: ')"   # a fix hint printed for a person is no call
eq "no direct gh call is left in the scripts" "" "$direct"

# ghs: a GraphQL limit is not taken for a blocked session.
reset; FAILS=99 MSG='gh: API rate limit exceeded (HTTP 403)' OPTIVEM_GH_TRIES=1 RESET=1001 \
  bash -c '. "$0"; ghs api graphql' "$scripts/lib.sh" >/dev/null 2>"$tmp/err"; rc=$?
eq "ghs: a limited call is an ordinary failure, not exit 5" "1" "$rc"

reset; LEFT=100 RESET=1500 run eval 'gh_pace; gh_t api x'
eq "low allowance: slows down before each call" "5" "$(naps)"
reset; LEFT=4000 run eval 'gh_pace; gh_t api x'
eq "enough allowance: no slowing" "" "$(naps)"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
