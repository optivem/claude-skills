#!/usr/bin/env bash
# The plugin's `gh optivem tickets` calls work where GraphQL is blocked, as in a cloud session (optivem/claude-skills#898, #899):
# `gh repo view` and `gh api graphql` fail in the gh stub, and `optivem tickets` refuses a call that leaves it to find the
# repo itself, so the repo always comes from the clone's origin remote or from a full owner/repo#N. No network.
# Run: bash scripts/tests/tickets-rest-only.test.sh
# Covers: scripts/lib.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" LOG="$tmp/log" PATH="$tmp/bin:$PATH"; mkdir -p "$HOME" "$tmp/bin"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$LOG"
case "$*" in
  "optivem --version") echo "gh-optivem v1.15.2"; exit 0 ;;
  "optivem tickets "*) ;;
  "api repos/o/r/issues/1 "*) echo "0 0"; exit 0 ;;   # REST: open sub-issues and blockers of #1
  "api -H X-GitHub-Api-Version: "*" repos/o/r/issues?"*) exit 0 ;;
  *) echo "GraphQL is not available in this session (HTTP 403)" >&2; exit 1 ;;
esac
shift 2; verb="$1"; shift; named=false; bare=false; refs=0
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ "$2" = o/r ] && named=true; shift ;;
    o/r#[0-9]*|o/r) refs=$((refs + 1)) ;;
    \#[0-9]*|[0-9]*) bare=true ;;
  esac
  shift
done
if ! $named && { $bare || [ "$refs" -eq 0 ]; }; then echo "tickets $verb: no repo given" >&2; exit 1; fi
[ "$verb" != list ] || echo '{"number":1,"title":"t","priority":"P2","labels":[],"created_at":"2026-01-01T00:00:00Z","ref":"o/r#1","status":"Todo","workable":true,"epic":null}'
SH
chmod +x "$tmp/bin/gh"
pass=0; fail=0
works() { # <name> <command>...
  local n="$1" out rc=0; shift; : > "$LOG"
  out="$("$@" 2>&1)" || rc=$?
  if [ "$rc" -eq 0 ] && grep -q '^optivem tickets ' "$LOG" && ! grep -qE '^(repo view|api graphql)' "$LOG"; then pass=$((pass + 1))
  else fail=$((fail + 1)); echo "FAIL: $n (exit $rc): $out"; sed 's/^/  | /' "$LOG"; fi
}
g="$scripts/gh-optivem.sh"; c="$tmp/c"; git init -q "$c"; git -C "$c" remote add origin x
for url in https://github.com/o/r.git https://github.com/o/r https://x-access-token@github.com/o/r.git git@github.com:o/r.git ssh://git@github.com/o/r.git; do
  git -C "$c" remote set-url origin "$url"; works "list, origin $url" bash "$g" tickets -C "$c" list ready
done
for a in 'list intake --json' 'epics --json' 'epics o/r' 'status 7' 'status o/r#7' 'move #7 inProgress' 'move o/r#7 done' 'link 7 --blocked-by o/r#8' 'link o/r#7 --parent o/r#8' 'unlink 7 --blocked-by 8' 'links 7 --json' 'links o/r#7 o/r#8'; do
  # shellcheck disable=SC2086 # one word per argument
  works "$a" bash "$g" tickets -C "$c" $a
done
works "status by full ref, no clone" bash "$g" tickets -R o/r status o/r#7
works "implement's gate" bash "$scripts/gate.sh" implement -C "$c"
works "refine's candidates" bash "$scripts/next-refine.sh" -C "$c"
works "the started work" bash "$scripts/started.sh" -C "$c"

echo "tickets-rest-only: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
