# Shared set-up of the run-clash*.test.sh files of run-clash.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0; out="" held="" rc=0
export HOME="$tmp/home"; mkdir -p "$HOME" "$tmp/bin" "$tmp/stub"
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$scripts/tests/ticket-lock-stub.sh"
export STUB="$tmp/stub" OPTIVEM_GHO_SH="$tmp/bin/gho.sh" PATH="$tmp/bin:$PATH"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# The clone $tmp/r has a local origin, so `gh repo view` names its repo, o/r.
git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/other" 2>/dev/null
push() { # <message> <file>...: a commit of another computer, pushed
  local m="$1" f; shift
  for f in "$@"; do mkdir -p "$tmp/other/$(dirname "$f")"; echo "$m" >> "$tmp/other/$f"; git -C "$tmp/other" add "$f"; done
  git -C "$tmp/other" commit -q -m "$m" && git -C "$tmp/other" push -q origin HEAD:main 2>/dev/null
}
push "init" seed
git clone -q "$tmp/origin.git" "$tmp/r" 2>/dev/null

# $STUB/inProgress and $STUB/inReview: the lists; $STUB/down: the listing fails.
cat > "$tmp/bin/gho.sh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$STUB/gho.calls"
[ ! -f "$STUB/down" ] || { echo "HTTP 502" >&2; exit 1; }
cat "$STUB/$5" 2>/dev/null || true
SH
# run-ticket.sh alive: $STUB/state-<run number> (default live); $STUB/nostate: the read fails.
export OPTIVEM_RUN_TICKET_SH="$tmp/bin/run-ticket.sh"
cat > "$OPTIVEM_RUN_TICKET_SH" <<'SH'
#!/usr/bin/env bash
echo "$4" >> "$STUB/alive.calls"
[ ! -f "$STUB/nostate" ] || { echo "HTTP 502" >&2; exit 1; }
s=live; [ ! -f "$STUB/state-${4#*#}" ] || s="$(cat "$STUB/state-${4#*#}")"
echo "$s $4"
SH
# ticket-lock.sh list: $STUB/locks (lines `<target> <taken> <renewed> <login> <computer> <run>`); $STUB/nolocks: it fails.
export OPTIVEM_TICKET_LOCK_SH="$tmp/bin/ticket-lock.sh"
cat > "$OPTIVEM_TICKET_LOCK_SH" <<'SH'
#!/usr/bin/env bash
[ ! -f "$STUB/nolocks" ] || { echo "HTTP 502" >&2; exit 1; }
cat "$STUB/locks" 2>/dev/null || true
SH
# $STUB/body-<N>, $STUB/comments-<N> (a JSON array); $STUB/nobody-<N>: the read fails.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
if [ "$1 $2" = "repo view" ]; then echo o/r; exit 0; fi
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
filter="" path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac; done
echo "$path" >> "$STUB/gh.calls"
n="${path#repos/o/r/issues/}"
case "$n" in
  repos/o/h/issues/*) n="${n##*/}"   # a run ticket: $STUB/run-<N> its body; $STUB/norun-<N>: the read fails
     [ ! -f "$STUB/norun-$n" ] || { echo "HTTP 502" >&2; exit 1; }
     cat "$STUB/run-$n" 2>/dev/null; exit 0 ;;
  */comments) data="$(cat "$STUB/comments-${n%/comments}" 2>/dev/null || echo '[]')" ;;
  *) [ ! -f "$STUB/nobody-$n" ] || { echo "HTTP 502" >&2; exit 1; }
     cat "$STUB/body-$n" 2>/dev/null; exit 0 ;;
esac
jq -r "$filter" <<<"$data"
SH
chmod +x "$tmp/bin/gh"

t() { # <number> [extra JSON fields]: a list line, its ticket marked by another run, o/h#9
  [ -f "$STUB/comments-$1" ] || echo '[{"author_association":"OWNER","body":"In run o/h#9"}]' > "$STUB/comments-$1"
  printf '{"ref":"o/r#%s","labels":[],"workable":true%s}\n' "$1" "${2:+,$2}"
}
body() { printf '## Why\nx\n\nTouches: %s\n' "$2" > "$STUB/body-$1"; }
reset() { rm -f "$STUB"/*; }
clash() { # out: the candidates' lines; held: the `held` and `stale` lines before them
  rm -f "$STUB/gho.calls" "$STUB/gh.calls" "$STUB/alive.calls"
  local all l; all="$(bash "$scripts/run-clash.sh" -C "$tmp/r" "$@" 2>"$tmp/err")"; rc=$?; out="" held=""
  while IFS= read -r l; do
    if [[ "$l" == "held"$'\t'* || "$l" == "stale"$'\t'* ]]; then held+="${held:+$'\n'}$l"; else out+="${out:+$'\n'}$l"; fi
  done <<<"$all"
}
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (exit %s, out: %s, err: %s)\n' "$1" "$rc" "$out" "$(cat "$tmp/err")"; fi; }
is() { [ "$rc" -eq "$1" ] && [ "$out" = "$2" ]; echo $?; }
T=$'\t'

