#!/usr/bin/env bash
# Tests for scripts/preflight.sh: the branch ruleset, commitCommand, gh-optivem and the side-by-side checks
# (the other cases: preflight-repo.test.sh). Run: bash scripts/tests/preflight-repo-ruleset.test.sh
# Also named, so that run.sh selects this part for them: claimed.sh, preflight-harness.sh, sync.sh.
set -uo pipefail
. "$(dirname "$0")/preflight-repo-lib.sh"

real ruleset
# Branch ruleset (optivem/claude-skills#357): a public trunk-based repo without the ruleset gets a warn line with the fix;
# present: ok; private: an info line (ruleset.sh's own, no warn); a failed check: an info line naming it, never silent.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  "api user"*|"api -i user"*) echo '{"login":"t"}' ;;
  "api repos/a/b --jq .private") [ -z "${STUB_RS_FAIL:-}" ] || exit 1; echo "${STUB_PRIVATE:-false}" ;;
  "api repos/a/b/rulesets --jq"*) [ -z "${STUB_RULESET_ID:-}" ] || echo "$STUB_RULESET_ID" ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
STUB_LATEST=2.1.0 run
check "ruleset missing, public: one warn line with the fix" '[ "$(grep -c "^warn ruleset a/b: no branch ruleset" <<<"$out")" -eq 1 ] && grep -q "^warn ruleset a/b: .*/optivem:setup" <<<"$out"'
STUB_RULESET_ID=42 STUB_LATEST=2.1.0 run
check "ruleset present: ok line, no warn" 'grep -qx "ok ruleset a/b: present (id 42)" <<<"$out" && ! grep -q "^warn ruleset" <<<"$out"'
STUB_PRIVATE=true STUB_LATEST=2.1.0 run
check "private repo: an info line, no warn" 'grep -q "^info ruleset a/b: private repo, skipped" <<<"$out" && ! grep -q "^warn ruleset" <<<"$out"'
STUB_RS_FAIL=1 STUB_LATEST=2.1.0 run
check "ruleset check fails: an info line naming it, no warn" 'grep -q "^info ruleset a/b: could not check the branch ruleset" <<<"$out" && ! grep -q "^warn ruleset" <<<"$out"'
mkdir -p "$repo/.claude"; printf '{"branchingStrategy":"scaled-trunk-based"}\n' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "PR strategy: no warn ruleset" '! grep -q "^warn ruleset" <<<"$out"'
rm -f "$repo/.claude/optivem.json"

# commitCommand should list --no-push and --files-only (optivem/claude-skills#573): a --help probe; a command lacking one: one warn.
printf '#!/usr/bin/env bash\necho "usage: cc [--no-push] [--files-only]"\n' > "$tmp/bin/cc-ok"
printf '#!/usr/bin/env bash\necho "usage: cc [--repo r] [--yes]"\n' > "$tmp/bin/cc-bad"; chmod +x "$tmp/bin/cc-"*
printf '{"commitCommand":"cc-ok"}\n' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "commitCommand lists both flags: ok line, no warn" 'grep -qx "ok commitCommand: accepts --no-push and --files-only" <<<"$out" && ! grep -q "^warn commitCommand" <<<"$out"'
printf '{"commitCommand":"cc-bad"}\n' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "commitCommand without the flags: one warn naming them" '[ "$(grep -c "^warn commitCommand: .cc-bad --help. does not list --no-push --files-only" <<<"$out")" -eq 1 ]'
rm -f "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "no commitCommand: no line" '! grep -q "commitCommand:" <<<"$out"'

# gh-optivem missing or older than the plugin needs (optivem/claude-skills#896): a fail line with the upgrade command.
real gh-optivem; mv "$tmp/bin/gh" "$tmp/bin/gh.orig"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  "optivem --version") [ "$STUB_GHO" != none ] || { echo 'unknown command "optivem" for "gh"' >&2; exit 1; }; echo "gh-optivem $STUB_GHO" ;;
  *) exec "$(dirname "$0")/gh.orig" "$@" ;;
esac
SH
chmod +x "$tmp/bin/gh"
for v in none v1.18.1; do
  STUB_GHO=$v STUB_LATEST=2.1.0 run
  check "gh-optivem $v: one fail line naming the upgrade command" '[ "$(grep -c "^fail gh-optivem: .*gh extension upgrade optivem" <<<"$out")" -eq 1 ]'
done
STUB_GHO=v1.19.0 STUB_LATEST=2.1.0 run
check "gh-optivem new enough: an ok line" 'grep -q "^ok gh-optivem: 1.19.0 " <<<"$out" && ! grep -q "^fail gh-optivem" <<<"$out"'
mv "$tmp/bin/gh.orig" "$tmp/bin/gh"; fast gh-optivem

# The repos are checked side by side (optivem/claude-skills#883): a/b's first call waits for a/c's, which a one-by-one loop
# would never make; the lines keep the order of the arguments; a repo over the time limit is a named fail, its gh stopped.
other="$tmp/other"; git init -q -b main "$other"; git -C "$other" remote add origin https://github.com/a/c.git
mv "$tmp/bin/gh" "$tmp/bin/gh.orig"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  "api repos/a/c --jq"*) touch "$STUB_DIR/c.met"; echo true ;;
  "api repos/a/b --jq"*.permissions*)
    if [ -n "${STUB_LIMITED:-}" ] && [ ! -e "$STUB_DIR/limited" ]; then : >"$STUB_DIR/limited"; echo "You have exceeded a secondary rate limit" >&2; exit 1; fi
    if [ -n "${STUB_STALL:-}" ]; then echo $$ > "$STUB_DIR/stall.pid"; exec sleep 300; fi
    for _ in $(seq 300); do [ -f "$STUB_DIR/c.met" ] && { echo true; exit 0; }; sleep 0.1; done; echo false ;;
  *) exec "$(dirname "$0")/gh.orig" "$@" ;;
esac
SH
chmod +x "$tmp/bin/gh"
rm -f "$tmp/c.met"
out="$(bash "$plugin/scripts/preflight.sh" "$repo" "$other" 2>&1)"
check "parallel: a/b saw a/c's call while its own was open" 'grep -q "^ok repo a/b: push access" <<<"$out"'
check "parallel: lines in the order of the repos" '[ "$(grep -oE "^ok repo a/[bc]" <<<"$out" | paste -sd, -)" = "ok repo a/b,ok repo a/c" ]'
out="$(STUB_STALL=1 OPTIVEM_PREFLIGHT_TIMEOUT=40 bash "$plugin/scripts/preflight.sh" "$repo" "$other" 2>&1)"; rc=$?
check "timeout: a named fail for the stalled repo, exit 1" '[ "$rc" = 1 ] && grep -q "^fail repo a/b: its checks timed out after 40 s" <<<"$out"'
check "timeout: the lines of its finished checks are still printed" 'grep -qE "^(ok|warn|info) .*a/b" <<<"$out"'
check "timeout: the checks that did not finish are named" 'grep -qE "^fail repo a/b: .*\\(not finished: [a-z, ]+\\)" <<<"$out"'
check "timeout: the other repo is still checked" 'grep -q "^ok repo a/c: push access" <<<"$out"'
sleep 1
check "timeout: the stalled gh call is stopped" '[ -s "$tmp/stall.pid" ] && ! kill -0 "$(cat "$tmp/stall.pid")" 2>/dev/null'
# The time spent waiting for GitHub does not count against the limit (optivem/claude-skills#1106): a 45 s wait, limit 40.
cat > "$tmp/nap" <<'SH'
#!/usr/bin/env bash
sleep 45
SH
chmod +x "$tmp/nap"; rm -f "$tmp/limited"; touch "$tmp/c.met"
out="$(STUB_LIMITED=1 OPTIVEM_GH_SLEEP="$tmp/nap" OPTIVEM_GH_WAIT_LOG="$tmp/waits.log" OPTIVEM_PREFLIGHT_TIMEOUT=40 bash "$plugin/scripts/preflight.sh" "$repo" "$other" 2>&1)"; rc=$?
check "timeout: a wait for GitHub is not counted" 'grep -q "^ok repo a/b: push access" <<<"$out" && ! grep -q "timed out" <<<"$out"'
out="$(OPTIVEM_PREFLIGHT_TIMEOUT=soon bash "$plugin/scripts/preflight.sh" "$repo" 2>&1)"; rc=$?
check "a timeout that is not a number: exit 2 with why" '[ "$rc" = 2 ] && grep -q "OPTIVEM_PREFLIGHT_TIMEOUT .soon." <<<"$out"'
mv "$tmp/bin/gh.orig" "$tmp/bin/gh"

finish preflight-repo-ruleset
