# Shared set-up of the in-progress*.test.sh files of in-progress.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export LOCK_GIT="$tmp/locks.git" LOCK_STUB="$(cd "$(dirname "$0")" && pwd)/ticket-lock-stub.sh"
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
export STUB_DIR="$tmp/stub"; mkdir -p "$STUB_DIR" "$tmp/bin"
export PATH="$tmp/bin:$PATH"
export OPTIVEM_GHO_SH="$tmp/bin/gho.sh"
export OPTIVEM_SCRATCH_ROOT="$tmp/scratch"; mkdir -p "$OPTIVEM_SCRATCH_ROOT"   # no real lane clone is read

old="2020-01-01T00:00:00Z" new="$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%SZ)"
line() { printf '{"ref":"o/r#%s","title":"T%s","assignees":%s,"updated_at":"%s"}\n' "$1" "$1" "$2" "$3"; }
{ line 1 '["me"]' "$old"; line 2 '["me"]' "$old"; line 3 '[]' "$old"; line 4 '["bob"]' "$old"
  line 5 '["me"]' "$old"; line 6 '["me"]' "$new"; line 7 '["me"]' "$old"; line 8 '["me"]' "$old"
  line 9 '[]' "$old"; line 10 '["me"]' "$old"; line 11 '["me"]' "$old"; line 13 '["me"]' "$old"
  line 14 '["me"]' "$old"; line 15 '["bob"]' "$new"; } > "$STUB_DIR/list"

# gh-optivem.sh stub: tickets list prints $STUB_DIR/list (or exits $STUB_DIR/rc); move is logged.
cat > "$tmp/bin/gho.sh" <<'SH'
#!/usr/bin/env bash
[ ! -f "$STUB_DIR/rc" ] || exit "$(cat "$STUB_DIR/rc")"
[ "${1:-}" = tickets ] || exit 9; shift
while [ $# -gt 0 ]; do case "$1" in -C) shift 2 ;; *) break ;; esac; done
case "$1" in
  list) if [ "$2" = ready ]; then cat "$STUB_DIR/ready" 2>/dev/null || true; else cat "$STUB_DIR/list"; fi ;;
  move) [ ! -f "$STUB_DIR/movefail" ] || { echo "HTTP 500: move refused" >&2; exit 1; }; echo "$2 $3" >> "$STUB_DIR/moves" ;;
  *) exit 1 ;;
esac
SH
# gh stub: o/r#40 is an open run holding o/r#1 (unticked) and o/r#2 (ticked); bodies of #1 and #2 have a Done when.
# Its last own write (over REST) is a comment 5 minutes ago. o/r#42 (holds o/r#13) last wrote in 2020; o/r#43 (holds
# o/r#14) too, but its updated_at is recent (a transfer bumped it): both are dead runs (optivem/claude-skills#650).
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in *"/git/"*) exec bash "$LOCK_STUB" "$@" ;; esac   # ticket locks (#1084)
filter="" path="" method="" gn=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; -X) method="$2"; shift 2 ;; -f|-F) [[ "$2" != n=* ]] || gn="${2#n=}"; shift 2 ;; api) shift ;; *) path="$1"; shift ;; esac
done
if [ "$path" = graphql ]; then echo graphql >> "$STUB_DIR/gql"; echo "HTTP 403: GraphQL is blocked in this session" >&2; exit 1; fi
method="${method:-GET}"
if [ "$method" = DELETE ]; then echo "$path" >> "$STUB_DIR/deletes"; echo '{}'; exit 0; fi
case "$path" in
  user) data='{"login":"me"}' ;;
  repos/o/r/issues\?state=open*) data='[{"number":40,"title":"Implement run 2026-12-08","body":"Last audit: never\n- [ ] o/r#1 T1\n- [x] o/r#2 T2\n- [ ] o/r#12 T12"},{"number":41,"title":"Other","body":"- [ ] o/r#3 T3"},{"number":42,"title":"Implement run 2026-12-01","updated_at":"2020-01-02T00:00:00Z","body":"- [ ] o/r#13 T13"},{"number":43,"title":"Implement run 2026-12-07","updated_at":"'"$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%SZ)"'","body":"- [ ] o/r#14 T14"}]' ;;
  repos/o/r/issues/50/comments) data='[{"author_association":"OWNER","created_at":"2026-01-01T00:00:00Z","body":"In run o/r#91"},{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"In run o/r#90"}]' ;;
  repos/o/r/issues/51/comments) data='[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"In run o/r#91"}]' ;;
  repos/o/r/issues/52/comments) data='[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"mine, hands off"}]' ;;
  repos/o/r/issues/53/comments) data='[{"author_association":"OWNER","created_at":"2026-01-02T00:00:00Z","body":"In run o/r#92"}]' ;;
  repos/o/r/issues/58/events) echo "HTTP 503: server error" >&2; exit 1 ;;
  repos/o/r/issues/*/events) data='[]' ;;
  repos/o/r/issues/5[6-9]/comments)
    case "$path" in */56/*) claim=91 ;; */57/*) claim=92 ;; */58/*) claim=91 ;; *) claim=99 ;; esac
    data='[{"id":1,"author_association":"OWNER","user":{"login":"me"},"created_at":"2026-01-01T00:00:00Z","body":"In run o/r#92"},{"id":2,"author_association":"OWNER","user":{"login":"me"},"created_at":"2026-01-02T00:00:00Z","body":"optivem-claim: run o/r#'"$claim"'\n(the earliest claim comment wins)"}]' ;;
  repos/o/r/issues/77) data='{"created_at":"2020-01-01T00:00:00Z","body":"- [ ] o/r#1 T1"}' ;;
  repos/o/r/issues/40) data='{"created_at":"2020-01-01T00:00:00Z","body":"- [ ] o/r#1 T1"}' ;;
  repos/o/r/issues/40/comments\?per_page=100) data='[{"created_at":"'"$(date -u -d '-5 minutes' +%Y-%m-%dT%H:%M:%SZ)"'","updated_at":null}]' ;;
  repos/o/r/issues/42/comments\?per_page=100|repos/o/r/issues/43/comments\?per_page=100) data='[]' ;;
  repos/o/r/issues/42|repos/o/r/issues/43) data='{"created_at":"2020-01-02T00:00:00Z","body":"just an idea"}' ;;
  repos/o/r/issues/1|repos/o/r/issues/2|repos/o/r/issues/10) data='{"body":"## Why\nx\n\n## Done when\n- it works"}' ;;
  repos/o/r/issues/*) data='{"body":"just an idea"}' ;;
  *) echo "gh stub: unexpected: $path" >&2; exit 1 ;;
esac
jq -r "$filter" <<<"$data"
SH
chmod +x "$tmp/bin/gh" "$tmp/bin/gho.sh"

git init -q "$tmp/clone" && git -C "$tmp/clone" remote add origin https://github.com/o/r.git
# Old pushed commits on origin/main: #7 named bare (shipped), #9 by full ref (shipped), #8 only by a WIP commit (stale),
# #10 only by a partial commit (stale), #11 only by a version bump commit (stale).
for m in "Fix export (#7)" "WIP: export (o/r#8)" "Fix import (o/r#9)" "Add stage (partial, o/r#10)" "Bump to 2.9.0 (o/r#11)"; do
  GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty --date=2020-01-01T00:00:00Z -m "$m"
done
git -C "$tmp/clone" update-ref refs/remotes/origin/main HEAD
s7="$(git -C "$tmp/clone" log --format=%h -n1 --grep='#7')" s9="$(git -C "$tmp/clone" log --format=%h -n1 --grep='#9')"
git -C "$tmp/clone" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "Start on export (#5)"

ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }
run() { out="$(bash "$scripts/in-progress.sh" -C "$tmp/clone" --tracking o/r "$@" 2>"$tmp/err" | tr -d '\r')"; rc=${PIPESTATUS[0]}; }
has() { grep -qx -- "$1" <<<"$out"; echo $?; }
# A ticket lock written by hand: <number> <run> <renewed>
plant() {
  local tree sha blob
  [ -d "$LOCK_GIT" ] || git init -q --bare "$LOCK_GIT"
  blob="$(printf optivem-lock | git --git-dir="$LOCK_GIT" hash-object -w --stdin)"
  tree="$(printf '100644 blob %s\tlock\n' "$blob" | git --git-dir="$LOCK_GIT" mktree)"
  sha="$(printf 'tree %s\nauthor t <t@t> 0 +0000\ncommitter t <t@t> 0 +0000\n\noptivem-lock\nrun: %s\ncomputer: pc9\nlogin: me\ntaken: %s\nrenewed: %s\n' "$tree" "$2" "$3" "$3" \
    | git --git-dir="$LOCK_GIT" hash-object -t commit -w --stdin)"
  git --git-dir="$LOCK_GIT" update-ref "refs/optivem/locks/ticket-$1/1" "$sha"
}
holder() { bash "$scripts/ticket-lock.sh" read "o/r#$1" | awk '$1 == "held" { sub(/^([^ ]+ ){6}/, ""); print }'; }

