#!/usr/bin/env bash
# Tests for scripts/preflight.sh: unpushed commits (optivem/claude-skills#351), the push hold (#606), jq 1.7+ (#612),
# the branch ruleset (#357), commitCommand (#573) and gh-optivem (#896), on the shared harness (preflight-harness.sh;
# `gh`, `claude` and `curl` stubbed, no network). Run: bash scripts/tests/preflight-repo.test.sh
# More cases: preflight-repo-ruleset.test.sh; the shared set-up: preflight-repo-lib.sh.
# Also named, so that run.sh selects this part for them: ruleset.sh.
set -uo pipefail
. "$(dirname "$0")/preflight-repo-lib.sh"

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

# A ticket waiting for its reporter past verificationWaitDays is named (optivem/claude-skills#960); none: no line.
check "no pending-verification ticket: no line" '! grep -q "pending-verification" <<<"$out"'
out="$(STUB_USER=1 STUB_PENDING=1 bash "$plugin/scripts/preflight.sh" "$up" 2>&1)"
check "no answer for over 7 days: one warn line naming the ticket and the reporter" '[ "$(grep -c "^warn pending-verification " <<<"$out")" -eq 1 ] && grep -q "^warn pending-verification a/b: a/b#4 - fixed - no answer from @rep for [0-9]* days - name it to the user; never close it yourself" <<<"$out"'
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

finish preflight-repo
