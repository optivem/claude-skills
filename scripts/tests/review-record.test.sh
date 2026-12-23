#!/usr/bin/env bash
# Tests for scripts/review-record.sh (optivem/claude-skills#946) with `gh` stubbed: a ticket implement reviewed is taken from
# its recorded review, one with no record or with a later commit naming it is not; only the repo's own people's comments
# count, a rebased commit is recognised, a changed Done when leaves its line open. No network.
# Run: bash scripts/tests/review-record.test.sh
set -uo pipefail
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
fetched() { git -C "$c" push -q "$tmp/origin.git" +main:main && git -C "$c" fetch -q "$tmp/origin.git" "+refs/heads/main:refs/remotes/origin/main"; }
export GIT_ALLOW_PROTOCOL=file   # commit-map.sh's own fetch must not reach the network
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

review <<'R'
o/r#9 review: 0 important, 1 minor, x/o-r-9.review.md
Done when:
- met: The export retries 3 times. | evidence: a.sh:1
- met: A test covers it | both ways. | evidence: tests/a.test.sh
Findings:
minor a.sh:1 a detail - it matters little
R
write o/r#9 --commits "$s9"
ok "write: every line recorded" "$(is 0 "recorded o/r#9: 2 of 2 Done-when lines met")"
ok "write: the comment names the commit and the count, not the local review path" "$(grep -qx "Review: 0 important, 1 minor. Reviewed: ${s9:0:7}" "$tmp/comment.md" && ! grep -q 'review.md' "$tmp/comment.md"; echo $?)"
cp "$tmp/comment.md" "$tmp/good.md"

want="reviewed #9 ${s9:0:7} 2/2
met #9 The export retries 3 times. | evidence: a.sh:1
met #9 A test covers it | both ways. | evidence: tests/a.test.sh"
fetched; post 9 MEMBER; issues 9; check
ok "a recorded review: every line from the record" "$(is 0 "$want")"
check --only "8"; ok "--only: another ticket is not read" "$([ "$rc" -eq 0 ] && [ -z "$out" ] && [ ! -s "$tmp/calls" ]; echo $?)"

# The pull before the push rebased the commit: another SHA, the same change.
git -C "$c" reset -q --hard HEAD~1; commit other.txt x "Other work" >/dev/null; printf 'one\n' > "$c/a.sh"; git -C "$c" add -A
git -C "$c" commit -q -m "Add retry (o/r#9)"; r9="$(git -C "$c" rev-parse HEAD)"; fetched; check
ok "a rebased commit is the reviewed one" "$([ "$r9" != "$s9" ] && [ "$(is 0 "${want/${s9:0:7}/${r9:0:7}}")" = 0 ]; echo $?)"

# The Done when changed since: the new line is open.
printf -- '\n## Done when\n\n- The export retries 3 times.\n- It logs each retry.\n' > "$tmp/body-9"; issues 9; check
ok "a Done-when line the review did not have is open" "$(is 0 "reviewed #9 ${r9:0:7} 1/2
met #9 The export retries 3 times. | evidence: a.sh:1
open #9 It logs each retry. | not in the review")"

# No record: no comment, an outside account's record, someone quoting one.
printf '**Done when**: it works\n' > "$tmp/body-10"; commit b.sh b "Add b (o/r#10)" >/dev/null; fetched; issues 10; check
ok "no review: unreviewed, no comment read" "$([ "$(is 0 "unreviewed #10 no review record")" = 0 ] && [ ! -s "$tmp/calls" ]; echo $?)"
sb="$(git -C "$c" rev-parse HEAD)"
printf 'Done when:\n- met: it works | evidence: b.sh:1\nFindings: none\n' > "$tmp/review.md"; write o/r#10 --commits "$sb"
post 10 NONE; issues 10; check; ok "a record by an outside account does not count" "$(is 0 "unreviewed #10 no review record")"
{ echo "look:"; cat "$tmp/comment.md"; } > "$tmp/quoted"; post 10 OWNER "$tmp/quoted"; issues 10; check
ok "a record quoted inside another comment does not count" "$(is 0 "unreviewed #10 no review record")"
post 10 COLLABORATOR; issues 10; check
ok "a collaborator's record counts (bold Done when)" "$(is 0 "reviewed #10 ${sb:0:7} 1/1"$'\n'"met #10 it works | evidence: b.sh:1")"

# The bar: a line without evidence or not met is open; an important finding left makes the record unusable.
printf 'Done when:\n- met: it works | evidence: none\nFindings: none\n' > "$tmp/review.md"; write o/r#10 --commits "$sb"
ok "write says which line stays open" "$(is 0 "recorded o/r#10: 0 of 1 Done-when lines met"$'\n'"open it works | the review gives no evidence")"
post 10 OWNER; issues 10; check
ok "the newest record counts; met without evidence is open" "$(is 0 "reviewed #10 ${sb:0:7} 0/1"$'\n'"open #10 it works | the review gives no evidence")"
printf 'Done when:\n- met: it works | evidence: b.sh:1\nFindings:\nimportant b.sh:1 it swallows an error - silent failure\n' > "$tmp/review.md"; write o/r#10 --commits "$sb"
post 10 OWNER; issues 10; check
ok "an important finding left: unreviewed" "$(is 0 "unreviewed #10 its last review has 1 important findings")"

# A later commit that names the ticket, and one that does not.
cp "$tmp/good.md" "$tmp/comment.md"; commit z.sh z "Unrelated" >/dev/null; fetched; issues 9; check
ok "a later commit that does not name it changes nothing" "$([ "$rc" -eq 0 ] && [[ "$out" == "reviewed #9 "* ]]; echo $?)"
l9="$(commit a.sh later "Retry less (o/r#9)")"; fetched; check
ok "a later commit naming it: unreviewed" "$(is 0 "unreviewed #9 a commit naming it was not reviewed: ${l9:0:7}")"

# Errors and edges.
printf '## Done when\n- x\n' > "$tmp/body-11"; echo '[]' > "$tmp/comments-11"; issues 11; check
ok "a ticket no commit names: no line" "$(is 0 "")"
issues 9; touch "$tmp/down-9"; check
ok "comments that can't be read: unreviewed, exit 1" "$([ "$rc" -eq 1 ] && [[ "$out" == "unreviewed #9 its comments could not be read"* ]]; echo $?)"
rm "$tmp/down-9"
echo "o/r#9 review: looks good" > "$tmp/review.md"; rm -f "$tmp/comment.md"; write o/r#9 --commits "$l9"
ok "write: a review without the per-line format is an error, nothing written" "$([ "$rc" -eq 1 ] && [ ! -f "$tmp/comment.md" ]; echo $?)"
write o/r#9 --commits deadbeef; ok "write: an unknown commit is an error" "$([ "$rc" -eq 1 ]; echo $?)"

printf 'review-record.test.sh: %d passed, %d failed\n' "$pass" "$fail"; [ "$fail" -eq 0 ]
