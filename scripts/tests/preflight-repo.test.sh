#!/usr/bin/env bash
# Tests for scripts/preflight.sh: unpushed commits (optivem/claude-skills#351), the push hold (#606), jq 1.7+ (#612),
# the branch ruleset (#357), actionsStatusCommand (#378), commitCommand (#573) and gh-optivem (#458), on the shared harness (preflight-harness.sh;
# `gh`, `claude` and `curl` stubbed, no network). Run: bash scripts/tests/preflight-repo.test.sh
. "$(dirname "$0")/preflight-harness.sh"

gh_repo_stub

fast $stand_ins
# Unpushed commits (optivem/claude-skills#351): a clone ahead of its upstream gets one warn line, the oldest commit named.
up="$tmp/up"; git init -q -b main "$up"; git -C "$up" remote add origin https://github.com/a/b.git
git -C "$up" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "base"
git -C "$up" update-ref refs/remotes/origin/main HEAD; git -C "$up" config branch.main.remote origin; git -C "$up" config branch.main.merge refs/heads/main
out="$(bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "in sync with the upstream: no unpushed line" '! grep -q "^warn unpushed" <<<"$out"'
git -C "$up" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "first held back"
git -C "$up" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "second held back"
out="$(bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "ahead of the upstream: one warn line with the count and the oldest commit" '[ "$(grep -c "^warn unpushed " <<<"$out")" -eq 1 ] && grep -q "^warn unpushed a/b: 2 commit(s) ahead of origin/main, oldest: [0-9a-f]* first held back;" <<<"$out"'

# Push hold (optivem/claude-skills#606): a hold no live run owns is a warn line with the sync.sh --release fix; a hold
# whose run still owns the clone (claimed.sh --own) is an info line; no hold: no line.
check "no push hold: no push-hold line" '! grep -q "push-hold" <<<"$out"'
printf 'implement run o/hq#1\n' > "$up/.git/optivem-push-hold"
out="$(bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "leftover push hold: a warn line with the sync.sh --release fix" 'grep -q "^warn push-hold a/b: pushes held by implement run o/hq#1, which no live run owns (free);.*fix: bash .*sync.sh --release " <<<"$out"'
bash "$plugin/scripts/claimed.sh" --own "implement run o/hq#1" -C "$up" >/dev/null
out="$(bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "a live run's push hold: an info line, no warn" 'grep -q "^info push-hold a/b: pushes held by implement run o/hq#1 (a live run" <<<"$out" && ! grep -q "^warn push-hold" <<<"$out"'
rm -f "$up/.git/optivem-owner"
# A linked worktree of a held clone (optivem/claude-skills#823): the hold is read from the common git dir.
git -C "$up" worktree add -q "$tmp/upwt" -b wt-823 2>/dev/null
out="$(bash "$plugin/scripts/preflight.sh" "$tmp/upwt" 2>&1)"
check "linked worktree of a held clone: the leftover push hold is a warn line" 'grep -q "^warn push-hold .*pushes held by implement run o/hq#1, which no live run owns" <<<"$out"'
git -C "$up" worktree remove --force "$tmp/upwt" 2>/dev/null
rm -f "$up/.git/optivem-push-hold"

# jq 1.7+ (optivem/claude-skills#612): a jq 1.6 that can't parse a date (as on Windows) is a warn line with the upgrade
# command; the jq running the tests (1.7+) gives no jq line.
check "jq 1.7+: no jq line" '! grep -q "^warn jq:" <<<"$out"'
realjq="$(command -v jq)"; mkdir -p "$tmp/oldjq"
cat > "$tmp/oldjq/jq" <<SH
#!/usr/bin/env bash
[ "\$1" = --version ] && { echo jq-1.6; exit 0; }
case "\$*" in *fromdateiso8601*) echo "jq: error: fromdateiso8601/0 is not implemented on this platform" >&2; exit 5 ;; esac
exec "$realjq" "\$@"
SH
chmod +x "$tmp/oldjq/jq"
out="$(PATH="$tmp/oldjq:$PATH" bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "jq 1.6: one warn jq line with the version, the date failure and the upgrade command" '[ "$(grep -c "^warn jq:" <<<"$out")" -eq 1 ] && grep -q "^warn jq: jq-1.6 is installed and can.t parse a date (needs jq 1.7 or later); fix: .*choco upgrade jq -y.*winget install jqlang.jq" <<<"$out"'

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

# actionsStatusCommand must take --repo (optivem/claude-skills#378): a --help probe; a command that does not list it: one warn.
mkdir -p "$repo/.claude"
printf '#!/usr/bin/env bash
echo "Flags: --repo string"
' > "$tmp/bin/asc-ok"; printf '#!/usr/bin/env bash
echo "Error: no such flag" >&2; exit 1
' > "$tmp/bin/asc-bad"; chmod +x "$tmp/bin/asc-"*
printf '{"actionsStatusCommand":"asc-ok"}
' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "actionsStatusCommand lists --repo: ok line, no warn" 'grep -qx "ok actionsStatusCommand: accepts --repo" <<<"$out" && ! grep -q "^warn actionsStatusCommand" <<<"$out"'
printf '{"actionsStatusCommand":"asc-bad"}
' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "actionsStatusCommand without --repo: one warn with the fix" '[ "$(grep -c "^warn actionsStatusCommand: .asc-bad --help. does not list --repo" <<<"$out")" -eq 1 ] && grep -q "fix: add --repo" <<<"$out"'
rm -f "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "no actionsStatusCommand: no line" '! grep -q "actionsStatusCommand" <<<"$out"'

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

# gh-optivem older than its latest release (optivem/claude-skills#458): the upgrade is named first; current: today's two fixes.
mv "$tmp/bin/gh" "$tmp/bin/gh.orig"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  "extension list") printf 'gh optivem	optivem/gh-optivem	%s
' "${STUB_GHO_INST:-v0.1.0}" ;;
  "api repos/optivem/gh-optivem/releases/latest --jq .tag_name") echo "v0.2.0" ;;
  *) exec "$(dirname "$0")/gh.orig" "$@" ;;
esac
SH
chmod +x "$tmp/bin/gh"
printf '{"actionsStatusCommand":"gh optivem actions status"}
' > "$repo/.claude/optivem.json"
STUB_LATEST=2.1.0 run
check "gh-optivem older than the release: upgrade named first" 'grep -q "^warn actionsStatusCommand: .*fix: run .gh extension upgrade optivem.*otherwise add --repo" <<<"$out"'
STUB_GHO_INST=v0.2.0 STUB_LATEST=2.1.0 run
check "gh-optivem current: today's two fixes only" 'grep -q "fix: add --repo to that command" <<<"$out" && ! grep -q "extension upgrade" <<<"$out"'
mv "$tmp/bin/gh.orig" "$tmp/bin/gh"
rm -f "$repo/.claude/optivem.json"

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
for v in none v1.15.1; do
  STUB_GHO=$v STUB_LATEST=2.1.0 run
  check "gh-optivem $v: one fail line naming the upgrade command" '[ "$(grep -c "^fail gh-optivem: .*gh extension upgrade optivem" <<<"$out")" -eq 1 ]'
done
STUB_GHO=v1.15.2 STUB_LATEST=2.1.0 run
check "gh-optivem new enough: an ok line" 'grep -q "^ok gh-optivem: 1.15.2 " <<<"$out" && ! grep -q "^fail gh-optivem" <<<"$out"'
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
check "timeout: the other repo is still checked" 'grep -q "^ok repo a/c: push access" <<<"$out"'
sleep 1
check "timeout: the stalled gh call is stopped" '[ -s "$tmp/stall.pid" ] && ! kill -0 "$(cat "$tmp/stall.pid")" 2>/dev/null'
out="$(OPTIVEM_PREFLIGHT_TIMEOUT=soon bash "$plugin/scripts/preflight.sh" "$repo" 2>&1)"; rc=$?
check "a timeout that is not a number: exit 2 with why" '[ "$rc" = 2 ] && grep -q "OPTIVEM_PREFLIGHT_TIMEOUT .soon." <<<"$out"'
mv "$tmp/bin/gh.orig" "$tmp/bin/gh"

finish preflight-repo
