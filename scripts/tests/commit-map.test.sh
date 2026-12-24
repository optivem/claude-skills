#!/usr/bin/env bash
# Tests for scripts/commit-map.sh (optivem/claude-skills#809): the map of tickets to the commits naming them, built from
# origin's default branch once; another repo's ref left out; `behind` counted against the clone's HEAD. Throwaway repos,
# no network. Run: bash scripts/tests/commit-map.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$2" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
g() { git -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
git init -q --bare "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/work" 2>/dev/null
cd "$tmp/work" && git checkout -q -b main
g commit -q --allow-empty -m "first (o/r#1)"
g commit -q --allow-empty -m "second" -m "mentions #2 and other/repo#3"
g commit -q --allow-empty -m "third (o/r#1)"
git push -q origin main 2>/dev/null
git -C "$tmp/origin.git" symbolic-ref HEAD refs/heads/main
git clone -q "$tmp/origin.git" "$tmp/clone" 2>/dev/null
git -C "$tmp/clone" remote set-url origin https://github.com/o/r.git
git -C "$tmp/clone" fetch -q "$tmp/origin.git" "+refs/heads/main:refs/remotes/origin/main"
git -C "$tmp/clone" remote set-head origin main 2>/dev/null || git -C "$tmp/clone" --repo o/r symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
# the fetch in the script would hit github: point origin at the local bare repo for the run through a pushurl-free alias
git -C "$tmp/clone" config url."$tmp/origin.git".insteadOf https://github.com/o/r.git
out="$(bash "$scripts/commit-map.sh" -C "$tmp/clone" --repo o/r 2>&1)"
ok "first line names the ref and behind=0 (got: $(head -1 <<<"$out"))" "$([ "$(head -1 <<<"$out")" = "ref=origin/main behind=0" ]; echo $?)"
ok "#1 lists both commits naming o/r#1" "$(grep -P '^#1\t' <<<"$out" | grep -q 'third.*; .*first'; echo $?)"
ok "#2 is found in the body" "$(grep -qP '^#2\t.* second' <<<"$out"; echo $?)"
ok "another repo's #3 is left out" "$(! grep -q '^#3' <<<"$out"; echo $?)"
# a new commit on origin: the clone is behind by 1 after the script's fetch
cd "$tmp/work" && g commit -q --allow-empty -m "fourth (o/r#4)" && git push -q origin main 2>/dev/null
out="$(bash "$scripts/commit-map.sh" -C "$tmp/clone" --repo o/r 2>&1)"
ok "behind=1 after a new commit on origin (got: $(head -1 <<<"$out"))" "$([ "$(head -1 <<<"$out")" = "ref=origin/main behind=1" ]; echo $?)"
ok "the new commit is in the map" "$(grep -qP '^#4\t.* fourth' <<<"$out"; echo $?)"
# A failed fetch (optivem/claude-skills#946): never read as current. The commits known so far are still printed.
git -C "$tmp/clone" config --unset-all url."$tmp/origin.git".insteadOf
out="$(GIT_ALLOW_PROTOCOL=file bash "$scripts/commit-map.sh" -C "$tmp/clone" --repo o/r 2>"$tmp/err")"; rc=$?
ok "a failed fetch: behind=unknown, exit 0, said on stderr (got: $(head -1 <<<"$out"))" "$([ "$rc" -eq 0 ] && [ "$(head -1 <<<"$out")" = "ref=origin/main behind=unknown" ] && grep -q 'fetch' "$tmp/err"; echo $?)"
ok "a failed fetch: the map of the last fetched commits" "$(grep -q '^#1' <<<"$out"; echo $?)"
# Plan-local numbers (optivem/claude-skills#958): a bare #N in a commit older than issue #N, or a commit only under plans/.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
[ ! -f "${BASH_SOURCE[0]%/*}/down" ] || { echo "HTTP 500" >&2; exit 1; }
printf '70\t2026-06-01T00:00:00Z\n71\t2026-06-01T00:00:00Z\n72\t2026-06-01T00:00:00Z\n'
SH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
cd "$tmp/work" && GIT_COMMITTER_DATE=2026-01-01T00:00:00Z g commit -q --allow-empty -m "old plan item #70 done" -m "also o/r#72"
mkdir -p docs/plans && echo x > docs/plans/p.md && git add -A && GIT_COMMITTER_DATE=2026-07-01T00:00:00Z g commit -q -m "plans(x): #71 done (o/r#72)"
echo y > code.txt && echo y >> docs/plans/p.md && git add -A && GIT_COMMITTER_DATE=2026-07-02T00:00:00Z g commit -q -m "real work #70"
git push -q origin main 2>/dev/null
git -C "$tmp/clone" config url."$tmp/origin.git".insteadOf https://github.com/o/r.git
out="$(bash "$scripts/commit-map.sh" -C "$tmp/clone" --repo o/r 2>&1)"
ok "a commit older than the issue does not name it by a bare number (got: $(grep -P '^#70\t' <<<"$out"))" "$(grep -P '^#70\t' <<<"$out" | grep -q 'real work' && ! grep -P '^#70\t' <<<"$out" | grep -q 'old plan item'; echo $?)"
ok "a commit only under plans/ names no ticket" "$(! grep -q '^#71' <<<"$out" && ! grep -q 'plans(x)' <<<"$out"; echo $?)"
ok "the repo's full ref is counted whatever the date" "$(grep -qP '^#72\t.* old plan item' <<<"$out"; echo $?)"
touch "$tmp/bin/down"
out="$(bash "$scripts/commit-map.sh" -C "$tmp/clone" --repo o/r 2>"$tmp/err")"; rc=$?
ok "creation dates unreadable: said on stderr, the bare ref is kept" "$([ "$rc" -eq 0 ] && grep -q 'creation' "$tmp/err" && grep -qP '^#70\t.*old plan item' <<<"$out"; echo $?)"
echo "commit-map: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
