# Shared set-up of the run-ticket-lock*.test.sh files of run-ticket.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME/.claude" "$tmp/bin"
export PATH="$tmp/bin:$PATH" OPTIVEM_GHO_SH="$tmp/gho.sh"
unset CLAUDE_SESSION_ID CLAUDE_CODE_SESSION_ID CLAUDE_PID
printf 'case "$*" in *" status "*) echo Backlog ;; esac\n' > "$tmp/gho.sh"
git init -q "$tmp/clone" && git -C "$tmp/clone" remote add origin https://github.com/o/r.git
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { out="$(bash "$scripts/run-ticket.sh" -C "$tmp/clone" "$@" 2>"$tmp/err")"; rc=$?; }

# The ticket locks of refine and triage runs (optivem/claude-skills#1032): the real ticket-lock.sh over a local bare
# repo (ticket-lock-stub.sh), and a gh stub with one JSON file per issue.
export I="$tmp/issues" LOCK_GIT="$tmp/locks.git" LOCK_STUB="$scripts/tests/ticket-lock-stub.sh" OPTIVEM_SEEN_DIR="$tmp/seen"
export OPTIVEM_ANSWERS_DIR="$tmp/answers"
unset OPTIVEM_SEEN_SCOPE
mkdir -p "$I"; printf '{"homeRepo":"o/hq"}' > "$HOME/.claude/optivem.json"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac
method=GET filter="" path="" body="" state=""
while [ $# -gt 0 ]; do
  case "$1" in
    -X) method="$2"; shift 2 ;; --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;;
    -f) case "$2" in body=*) body="${2#body=}"; [ "$method" != GET ] || method=POST ;; state=*) state="${2#state=}" ;; esac; shift 2 ;;
    *) path="$1"; shift ;;
  esac
done
out() { jq -r "$filter"; }
file() { local p="${path#repos/}"; p="${p%%/comments*}"; echo "$I/$(sed 's|/issues/|_|; s|/|_|' <<<"$p").json"; }
edit() { local f; f="$(file)"; jq "$@" "$f" > "$f.new" && mv "$f.new" "$f"; }
now="${STUB_NOW:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
case "$method $path" in
  "GET user") echo me ;;
  "GET repos/o/hq/issues?state=open"*)
    for f in "$I"/o_hq_*.json; do jq -c 'select(.state == "open")' "$f"; done | jq -s . | jq -c "$filter" ;;
  "GET repos/"*"/comments"*) jq '.comments' "$(file)" | out ;;
  "POST repos/"*"/comments") edit --arg b "$body" --arg t "$now" '.comments += [{body: $b, created_at: $t, updated_at: $t}]' ;;
  "PATCH repos/"*) [ -z "${STUB_PATCH_FAIL:-}" ] || { echo "gh: HTTP 500" >&2; exit 1; }
    [ -z "$body" ] || edit --arg b "$body" '.body = $b'; [ -z "$state" ] || edit --arg s "$state" '.state = $s' ;;
  "GET repos/"*/issues/*) [ -z "${STUB_NOTE_FAIL:-}" ] || [[ "$filter" != *state_reason* ]] || { echo "gh: HTTP 500" >&2; exit 1; }
    jq '.comments = (.comments | length)' "$(file)" | out ;;
  "GET repos/"*) echo private ;;
  *) echo "gh stub: unexpected $method $path" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
issue() { jq -n --arg b "${3:-}" --arg c "${4:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" --argjson n "$2" \
  '{number: $n, title: "T", state: "open", body: $b, comments: [], created_at: $c}' > "$I/${1/\//_}_$2.json"; }
runs() { rm -rf "$I" "$LOCK_GIT" "$OPTIVEM_SEEN_DIR"; mkdir -p "$I"; git init -q --bare "$LOCK_GIT"
  for n in 1 2 3; do issue o/r "$n"; done
  issue o/hq 100 $'Run kind: refine\nComputer: pc-a\nStarted: 2026-12-09T10:00:00Z\n\n## Tickets\n'
  issue o/hq 101 $'Run kind: triage\nComputer: pc-b\nStarted: 2026-12-09T11:00:00Z\nRepos: o/r\n\n## Tickets\n'; }
old=2020-01-01T00:00:00Z
# A lock of run $2 on o/r#$1, last renewed long ago.
plant() {
  local tree sha blob
  blob="$(printf optivem-lock | git --git-dir="$LOCK_GIT" hash-object -w --stdin)"
  tree="$(printf '100644 blob %s\tlock\n' "$blob" | git --git-dir="$LOCK_GIT" mktree)"
  sha="$(printf 'tree %s\nauthor t <t@t> 0 +0000\ncommitter t <t@t> 0 +0000\n\noptivem-lock\nrun: %s\ncomputer: pc-a\nlogin: me\ntaken: %s\nrenewed: %s\n' "$tree" "$2" "$old" "$old" \
    | git --git-dir="$LOCK_GIT" hash-object -t commit -w --stdin)"
  git --git-dir="$LOCK_GIT" update-ref "refs/optivem/locks/ticket-$1/1" "$sha"
}
holder() { bash "$scripts/ticket-lock.sh" read "o/r#$1" | awk '$1 == "held" { print $NF }'; }

