# Shared set-up of the review-record*.test.sh files of review-record.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0; out="" rc=0
export HOME="$tmp/home" STUB="$tmp" PATH="$tmp/bin:$PATH"; mkdir -p "$HOME" "$tmp/bin"
# gh stub: an issue's comments are $STUB/comments-<N> (none: []), its body $STUB/body-<N>; every call is logged.
cat > "$tmp/bin/gh" <<'SH2'
#!/usr/bin/env bash
filter="" path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac; done
echo "$path" >> "$STUB/calls"
case "$path" in
  repos/o/r/issues/*/comments) n="${path%/comments}"; n="${n##*/}"; [ ! -f "$STUB/down-$n" ] || { echo "HTTP 500" >&2; exit 1; }
    jq -c "$filter" <<<"$(cat "$STUB/comments-$n" 2>/dev/null || echo '[]')" ;;
  repos/o/r/issues/*) jq -r "$filter" <<<"$(jq -n --rawfile b "$STUB/body-${path##*/}" '{body: $b}')" ;;
  *) echo "gh stub: unexpected: $path" >&2; exit 1 ;;
esac
SH2
chmod +x "$tmp/bin/gh"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s (exit %s, out: %s, err: %s)\n' "$1" "$rc" "$out" "$(cat "$tmp/err")"; fi; }

# A clone whose origin is a local bare repo behind a github.com URL.
git init -q --bare "$tmp/origin.git"; git -C "$tmp/origin.git" symbolic-ref HEAD refs/heads/main
c="$tmp/clone"; git init -q "$c"; git -C "$c" checkout -q -b main
git -C "$c" config user.name t; git -C "$c" config user.email t@t; git -C "$c" config commit.gpgsign false
git -C "$c" remote add origin https://github.com/o/r.git
fetched() { git -C "$c" push -q "$tmp/origin.git" +main:main; }   # pushed: the script's own fetch gets it
# That fetch reads the local bare repo, through a git wrapper, so `git remote get-url` still gives the github.com URL.
# $STUB/offline: it fails.
export REAL_GIT="$(command -v git)" ORIGIN="$tmp/origin.git" GIT_ALLOW_PROTOCOL=file
cat > "$tmp/bin/git" <<'SH2'
#!/usr/bin/env bash
if [[ " $* " == *" fetch "* ]]; then
  [ ! -f "$STUB/offline" ] || { echo "fatal: unable to access origin" >&2; exit 128; }
  exec "$REAL_GIT" -c "url.$ORIGIN.insteadOf=https://github.com/o/r.git" "$@"
fi
exec "$REAL_GIT" "$@"
SH2
chmod +x "$tmp/bin/git"
commit() { printf '%s\n' "$2" >> "$c/$1"; git -C "$c" add -A; git -C "$c" commit -q -m "$3"; git -C "$c" rev-parse HEAD; }

commit base.txt base "base" >/dev/null
s9="$(commit a.sh one "Add retry (o/r#9)")"
printf '## Why\n\n- not this\n\n## Done when\n\n- [ ] The export retries\n  3 times.\n- A test covers it | both ways.\n\n## Decisions\n- none\n' > "$tmp/body-9"
review() { cat > "$tmp/review.md"; }
write() { out="$(bash "$scripts/review-record.sh" write -C "$c" "$@" --review "$tmp/review.md" --out "$tmp/comment.md" 2>"$tmp/err")"; rc=$?; }
# post <N> <association> [<file>]: add the comment to the ticket
post() { local f="$tmp/comments-$1"; [ -f "$f" ] || echo '[]' > "$f"
  jq --arg a "$2" --rawfile b "${3:-$tmp/comment.md}" '. + [{user: {login: "u"}, author_association: $a, body: $b}]' "$f" > "$f.new" && mv "$f.new" "$f"; }
issues() { : > "$tmp/list"; for n in "$@"; do jq -nc --argjson n "$n" --rawfile b "$tmp/body-$n" \
  --argjson k "$(jq length "$tmp/comments-$n" 2>/dev/null || echo 0)" '{number: $n, body: $b, comments: $k, outside: false}' >> "$tmp/list"; done; }
check() { : > "$tmp/calls"; out="$(bash "$scripts/review-record.sh" check -C "$c" --list "$tmp/list" "$@" 2>"$tmp/err")"; rc=$?; }
is() { [ "$rc" -eq "$1" ] && [ "$out" = "$2" ]; echo $?; }

