# Shared set-up of the ticket-lock*.test.sh files of ticket-lock.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export PATH="$tmp/bin:$PATH" HOME="$tmp/home" LOCK_GIT="$tmp/locks.git" LOCK_STUB="$scripts/tests/ticket-lock-stub.sh"
export OPTIVEM_RUN_TICKET_SH="$tmp/run-ticket.sh" COMPUTERNAME=pc1
mkdir -p "$tmp/bin" "$HOME"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }

cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *"/git/"*) exec bash "$LOCK_STUB" "$@" ;;
  "api user --jq .login") echo "${STUB_LOGIN:-me}" ;;
  "api repos/o/r --jq .visibility") echo private ;;
  *) echo "gh stub: unexpected $*" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
cat > "$tmp/run-ticket.sh" <<'SH'
case "${!#}" in o/home#1) echo "live o/home#1 x" ;; o/home#2) echo "closed o/home#2" ;; o/home#3) echo "dead o/home#3 x" ;; o/home#5) echo "paused o/home#5 x" ;; *) exit 1 ;; esac
SH

lock() { out="$(bash "$scripts/ticket-lock.sh" "$@" 2>"$tmp/err")"; rc=$?; err="$(cat "$tmp/err")"; }
# The kept lock texts go too: two locks of one run in the same second are the same commit, so one would not be read.
reset() { rm -rf "$LOCK_GIT" "$HOME/.claude/optivem-lock-cache"; git init -q --bare "$LOCK_GIT"; }
lrefs() { git --git-dir="$LOCK_GIT" for-each-ref --format='%(refname)'; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
# A lock written by hand: <name> <generation> <run> <renewed> [<text>]
plant() {
  local tree sha blob text="${5:-$(printf 'optivem-lock\nrun: %s\ncomputer: pc9\nlogin: me\ntaken: %s\nrenewed: %s\n' "$3" "$4" "$4")}"
  blob="$(printf optivem-lock | git --git-dir="$LOCK_GIT" hash-object -w --stdin)"
  tree="$(printf '100644 blob %s\tlock\n' "$blob" | git --git-dir="$LOCK_GIT" mktree)"
  sha="$(printf 'tree %s\nauthor t <t@t> 0 +0000\ncommitter t <t@t> 0 +0000\n\n%s' "$tree" "$text" | git --git-dir="$LOCK_GIT" hash-object -t commit -w --stdin)"
  git --git-dir="$LOCK_GIT" update-ref "refs/optivem/locks/$1/$2" "$sha"
}
old=2020-01-01T00:00:00Z

