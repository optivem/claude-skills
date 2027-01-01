#!/usr/bin/env bash
# Tests for scripts/repo.sh with `gh` stubbed: every subcommand issues the call the skills used to spell out.
# No network. Run: bash scripts/tests/repo.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH" HOME="$tmp/home"; mkdir -p "$HOME"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_DIR/calls"
# o/l: the protection read is refused by the hourly limit once; the reset is at 1600.
case "$*" in
  "api rate_limit"*) echo 1600; exit 0 ;;
  "api repos/o/l/branches/main/protection "*) [ -f "$STUB_DIR/limited" ] || { : >"$STUB_DIR/limited"; echo "gh: API rate limit exceeded (HTTP 403)" >&2; exit 1; }; echo true; exit 0 ;;
esac
case "$*" in
  "api repos/o/r/branches/main/protection "*) echo true ;;
  "api repos/o/n/branches/main/protection "*) echo "gh: Branch not protected (HTTP 404)" >&2; exit 1 ;;
  "api repos/o/f/branches/main/protection "*) echo "gh: Forbidden (HTTP 403)" >&2; exit 1 ;;
  "api repos/o/p/"*) echo "gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)" >&2; exit 1 ;;
  "api repos/o/x/rules/branches/main "*) echo "gh: Resource not accessible by personal access token (HTTP 403)" >&2; exit 1 ;;
  "api repos/o/a/rules/branches/main "*) echo "gh: Bad credentials (HTTP 401)" >&2; exit 1 ;;
  "api repos/o/s/rules/branches/main "*) echo "gh: Server Error (HTTP 502)" >&2; exit 1 ;;
  "api repos/o/w/rules/branches/main "*) echo "error connecting to api.github.com" >&2; exit 1 ;;
  "api repos/o/"*"/rules/branches/main "*) echo false ;;
  "api -X PUT repos/o/r/pulls/8/merge "*) echo "gh: Pull Request is not mergeable (HTTP 405)" >&2; exit 1 ;;
  "run view 5 -R o/r --log-failed") printf 'build\tstep\tok line\nbuild\tstep\tError: boom\n' ;;
  *) echo "ok" ;;
esac
SH
chmod +x "$tmp/bin/gh"
printf 'text\n' > "$tmp/f.md"
case=""
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { rm -f "$STUB_DIR/calls"; out="$(bash "$scripts/repo.sh" "$@" 2>"$tmp/err")"; rc=$?; }
called() { grep -qF -- "$1" "$STUB_DIR/calls"; echo $?; }
is() { [ "$1" = "$2" ]; echo $?; }

case="pr-create"; run pr-create o/r issue-1-x main "T (o/r#1)" "$tmp/f.md"
ok "rc0" "$rc"; ok "call" "$(called 'api repos/o/r/pulls -f title=T (o/r#1) -f head=issue-1-x -f base=main -F body=@')"
case="pr-create no body"; run pr-create o/r h main T "$tmp/none.md"; ok "exit 2 (got $rc)" "$(is "$rc" 2)"
case="pr-merge";  run pr-merge o/r 7 squash; ok "rc0" "$rc"; ok "PUT" "$(called 'api -X PUT repos/o/r/pulls/7/merge -f merge_method=squash')"
case="pr-merge refused"; run pr-merge o/r 8 merge; ok "exit 1 (got $rc)" "$(is "$rc" 1)"; ok "message passed on" "$(grep -q 'not mergeable' "$tmp/err"; echo $?)"
case="pr-merge bad method"; run pr-merge o/r 7 fast; ok "exit 2 (got $rc)" "$(is "$rc" 2)"
case="run-log";   run run-log o/r 5; ok "rc0" "$rc"; ok "summary" "$(called 'run view 5 -R o/r')"; ok "full log" "$(grep -q 'ok line' <<<"$out"; echo $?)"
case="run-log errors"; run run-log o/r 5 --errors; ok "error line" "$(grep -q 'Error: boom' <<<"$out"; echo $?)"; ok "noise dropped" "$(! grep -q 'ok line' <<<"$out"; echo $?)"
case="run-log bad id"; run run-log o/r abc; ok "exit 2 (got $rc)" "$(is "$rc" 2)"
case="requires-pr protected"; run requires-pr o/r main; ok "yes (got $out)" "$(is "$out" yes)"
case="requires-pr unprotected"; run requires-pr o/n main; ok "no (got $out)" "$(is "$out" no)"
export OPTIVEM_GH_SLEEP=true OPTIVEM_GH_NOW=1000 OPTIVEM_GH_WAIT_LOG="$tmp/waits.log"
case="requires-pr at the rate limit"; run requires-pr o/l main; ok "waits, then yes (got $out)" "$(is "$out" yes)"
case="requires-pr forbidden"; run requires-pr o/f main; ok "unknown (got $out)" "$(is "$out" unknown)"
case="requires-pr plan limit"; run requires-pr o/p main; ok "rc0 (got $rc)" "$rc"; ok "unknown (got $out)" "$(is "$out" unknown)"
ok "reason on stderr" "$(grep -q 'optivem: .*plan.*unknown' "$tmp/err"; echo $?)"
for r in x:403 a:auth s:502 w:network; do
  case="requires-pr rules ${r#*:}"; run requires-pr "o/${r%:*}" main; ok "exit 1 (got $rc)" "$(is "$rc" 1)"; ok "no answer (got $out)" "$(is "$out" '')"
  ok "message" "$(grep -q 'could not read the rules' "$tmp/err"; echo $?)"
done
case="branches";  run branches o/r; ok "call" "$(called 'api --paginate repos/o/r/branches?per_page=100 --jq .[].name')"
case="secrets";   run secrets o/r; ok "call" "$(called 'repos/o/r/actions/secrets?per_page=100 --jq .secrets[].name')"
case="bad repo";  run branches nope; ok "exit 2 (got $rc)" "$(is "$rc" 2)"
case="unknown";   run frob o/r; ok "exit 2 (got $rc)" "$(is "$rc" 2)"
printf '%d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
