#!/usr/bin/env bash
# Tests for scripts/migrate.sh with fixture migrations (OPTIVEM_MIGRATIONS_DIR) on a throwaway git repo: list finds the
# pending ones from the live state, show prints the change, apply applies and re-checks, a second apply is a no-op, a
# name picks one migration, an error check exits 3, --hook prints one FYI line only when something is pending.
# No network. Run: bash scripts/tests/migrate.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
export OPTIVEM_MIGRATIONS_DIR="$tmp/migrations"; mkdir -p "$OPTIVEM_MIGRATIONS_DIR"
repo="$tmp/repo"; git init -q "$repo"; git -C "$repo" remote add origin https://github.com/o/r.git

# Fixture: 001-flag is pending while <clone>/flag exists; apply removes it. 002-never is never pending.
cat > "$OPTIVEM_MIGRATIONS_DIR/001-flag.sh" <<'SH'
# Migration: remove the flag file
case "$1" in
  check) [ -f "$3/flag" ] && { echo "the flag file is still there"; exit 0; }; exit 1 ;;
  show) echo "would remove $3/flag" ;;
  apply) rm -f "$3/flag"; echo "removed the flag" ;;
esac
SH
printf 'case "$1" in check) exit 1 ;; esac\n' > "$OPTIVEM_MIGRATIONS_DIR/002-never.sh"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n%s\n' "$case" "$1" "$out"; fi; }
run() { out="$(bash "$scripts/migrate.sh" "$@" -C "$repo" 2>&1)"; rc=$?; }

touch "$repo/flag"
case="list, one pending"
run list
ok "exit 0 (got $rc)" "$rc"
ok "names the pending one" "$(grep -qx 'pending o/r 001-flag: the flag file is still there' <<<"$out"; echo $?)"
ok "the other is done" "$(grep -qx 'done o/r 002-never' <<<"$out"; echo $?)"
ok "counts" "$(tail -n 1 <<<"$out" | grep -qx 'pending=1'; echo $?)"
ok "changes nothing" "$([ -f "$repo/flag" ]; echo $?)"

case="show"
run show
ok "exit 0 (got $rc)" "$rc"
ok "header and change" "$(grep -qx '== o/r 001-flag' <<<"$out" && grep -q 'would remove' <<<"$out"; echo $?)"
ok "only pending ones" "$(! grep -q 002-never <<<"$out"; echo $?)"
ok "changes nothing" "$([ -f "$repo/flag" ]; echo $?)"

case="--hook, pending"
out="$(cd "$repo" && bash "$scripts/migrate.sh" --hook)"; rc=$?
ok "exit 0" "$rc"
ok "one FYI line naming it" "$(jq -e '.systemMessage | test("1 migration\\(s\\) pending for o/r \\(001-flag\\).*/optivem:setup")' <<<"$out" >/dev/null; echo $?)"
ok "no stamp while pending" "$([ ! -f "$repo/.git/optivem-migrate.stamp" ]; echo $?)"

case="apply by bare name"
run apply flag
ok "exit 0 (got $rc)" "$rc"
ok "applied" "$(grep -qx 'applied o/r 001-flag' <<<"$out"; echo $?)"
ok "live state changed" "$([ ! -f "$repo/flag" ]; echo $?)"

case="apply again is a no-op"
run apply
ok "exit 0 (got $rc)" "$rc"
ok "nothing to migrate" "$([ "$out" = 'nothing to migrate' ]; echo $?)"

case="--hook, nothing pending"
out="$(cd "$repo" && bash "$scripts/migrate.sh" --hook)"; rc=$?
ok "exit 0, silent" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"
ok "stamped" "$([ -f "$repo/.git/optivem-migrate.stamp" ]; echo $?)"

case="--hook outside a repo"
out="$(cd "$tmp" && bash "$scripts/migrate.sh" --hook -C "$tmp")"; rc=$?
ok "exit 0, silent" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"

case="unknown name"
run apply nope
ok "exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

case="a failing check"
printf 'echo "gh: HTTP 401" >&2; exit 3\n' > "$OPTIVEM_MIGRATIONS_DIR/003-broken.sh"
run list
ok "exit 3 (got $rc)" "$([ "$rc" -eq 3 ]; echo $?)"
ok "error line" "$(grep -qx 'error o/r 003-broken: gh: HTTP 401' <<<"$out"; echo $?)"

case="an apply that leaves it pending"
rm -f "$OPTIVEM_MIGRATIONS_DIR/003-broken.sh"
printf 'case "$1" in check) echo stuck; exit 0 ;; esac\n' > "$OPTIVEM_MIGRATIONS_DIR/004-stuck.sh"
run apply stuck
ok "exit 1 (got $rc)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "failed line" "$(grep -qx 'failed o/r 004-stuck: stuck' <<<"$out"; echo $?)"

case="list skips the check of a migration it already found done (optivem/claude-skills#734)"
rm -f "$OPTIVEM_MIGRATIONS_DIR"/*.sh "$repo/.git/optivem-migrate-done"
printf 'echo x >> "%s/calls"; exit 1\n' "$tmp" > "$OPTIVEM_MIGRATIONS_DIR/005-counted.sh"
run list
ok "first list checks it once" "$([ "$(wc -l < "$tmp/calls")" -eq 1 ] && grep -qx 'done o/r 005-counted' <<<"$out"; echo $?)"
ok "stamped" "$(grep -qx 005-counted "$repo/.git/optivem-migrate-done"; echo $?)"
run list
ok "second list still says done, no second check" "$([ "$(wc -l < "$tmp/calls")" -eq 1 ] && grep -qx 'done o/r 005-counted' <<<"$out"; echo $?)"
printf 'echo x >> "%s/calls"; echo left; exit 0\n' "$tmp" > "$OPTIVEM_MIGRATIONS_DIR/006-pending.sh"
run list
ok "a pending one is checked every time and never stamped" "$(grep -qx 'pending o/r 006-pending: left' <<<"$out" && ! grep -q 006 "$repo/.git/optivem-migrate-done"; echo $?)"
run apply counted
ok "apply checks the live state" "$([ "$(wc -l < "$tmp/calls")" -eq 3 ]; echo $?)"
rm -f "$OPTIVEM_MIGRATIONS_DIR"/*.sh

case="no migrations folder"
OPTIVEM_MIGRATIONS_DIR="$tmp/none" run list
ok "exit 0, none pending" "$([ "$rc" -eq 0 ] && [ "$out" = 'pending=0' ]; echo $?)"

case="--hook, rate limit (optivem/claude-skills#1106)"
mkdir -p "$tmp/lim"; rm -f "$repo/.git/optivem-migrate.stamp"
cat > "$tmp/lim/001-lim.sh" <<'SH'
# Migration: reads GitHub
case "$1" in check) [ "${OPTIVEM_GH_WAIT:-1}" = 0 ] || { echo "would wait"; exit 2; }; echo "gh: API rate limit exceeded (HTTP 403)"; exit 2 ;; esac
SH
out="$(cd "$repo" && OPTIVEM_MIGRATIONS_DIR="$tmp/lim" bash "$scripts/migrate.sh" --hook)"; rc=$?
ok "said, without waiting, exit 0" "$([ "$rc" -eq 0 ] && jq -e '.systemMessage | test("could not check for pending migrations of o/r: .*rate limit")' <<<"$out" >/dev/null; echo $?)"

case="--hook, the repo itself is asked from GitHub (an SSH host alias): that call never waits either"
rm -f "$repo/.git/optivem-migrate.stamp"; url="$(git -C "$repo" remote get-url origin)"; git -C "$repo" remote set-url origin git@work-alias:o/r.git
mkdir -p "$tmp/alias"; printf '#!/usr/bin/env bash\necho "wait=${OPTIVEM_GH_WAIT:-1} $*" >> "%s/alias/calls"\necho o/r\n' "$tmp" > "$tmp/alias/gh"; chmod +x "$tmp/alias/gh"
out="$(cd "$repo" && PATH="$tmp/alias:$PATH" OPTIVEM_MIGRATIONS_DIR="$tmp/lim" bash "$scripts/migrate.sh" --hook)"; rc=$?
ok "asked with no waiting (got: $(cat "$tmp/alias/calls" 2>/dev/null))" "$([ "$rc" -eq 0 ] && grep -q '^wait=0 repo view' "$tmp/alias/calls" && ! grep -q '^wait=1' "$tmp/alias/calls"; echo $?)"
git -C "$repo" remote set-url origin "$url"

echo "migrate.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
