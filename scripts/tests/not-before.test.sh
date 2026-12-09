#!/usr/bin/env bash
# Tests for not-before.sh (optivem/claude-skills#209) with `gh` stubbed: the `Not before: <version>` marker read
# from a body on stdin; the released version from the latest release, else the highest semver tag, else the
# clone's version file; semver order (pre-release below its release, 1.10 above 1.9); another repo's version
# (`Not before: x/y 1.7.0` or two arguments, optivem/claude-skills#595). No network.
# Run: bash scripts/tests/not-before.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin" "$tmp/clone"
git -C "$tmp/clone" init -q && git -C "$tmp/clone" remote add origin https://github.com/o/r.git

# gh stub: $STUB_RELEASE is the latest release's tag (empty: 404), $STUB_TAGS the tags (one per line),
# $STUB_UNATTACHED=1 answers like a cloud session the repo isn't attached to.
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
if [ "${STUB_UNATTACHED:-}" = 1 ]; then echo "access to this repository is not enabled for this session" >&2; exit 1; fi
filter=""; path=""
while [ $# -gt 0 ]; do case "$1" in --jq) filter="$2"; shift 2 ;; repos/*) path="$1"; shift ;; *) shift ;; esac; done
case "$path" in
  repos/o/r/releases/latest)
    [ -n "${STUB_RELEASE:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    jq -nr --arg t "$STUB_RELEASE" '{tag_name: $t}' | jq -r "$filter" ;;
  repos/x/y/releases/latest)
    [ -n "${STUB_OTHER_RELEASE:-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    jq -nr --arg t "$STUB_OTHER_RELEASE" '{tag_name: $t}' | jq -r "$filter" ;;
  "repos/x/y/tags?per_page=100") echo "" | jq -r 'empty' ;;
  "repos/o/r/tags?per_page=100")
    printf '%s\n' "${STUB_TAGS:-}" | jq -R 'select(length > 0) | {name: .}' | jq -s . | jq -r "$filter" ;;
  *) echo "gh stub: unexpected path: $path" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"

ok() {  # $1 description, $2 condition result
  if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; fi
}
run() { out="$(bash "$scripts/not-before.sh" -C "$tmp/clone" "$@" 2>"$tmp/err")"; rc=$?; }
body() { out="$(printf '%s\n' "$1" | bash "$scripts/not-before.sh" -C "$tmp/clone" 2>"$tmp/err")"; rc=$?; }

export STUB_RELEASE=v2.1.1 STUB_TAGS=""
body $'## Why\nNo marker here.'
ok "no marker: exit 0, no output (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"
body $'## Why\nAfter the next major.\n\nNot before: 3.0.0'
ok "marker above the release: waiting, exit 1 (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 3.0.0 (latest 2.1.1)' ]; echo $?)"
body $'- **Not before:** `v2.1.0`'
ok "bold, list and v prefix; already released: exit 0 (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 2.1.0 (latest 2.1.1)' ]; echo $?)"
run 2.1.1
ok "argument equal to the release: released (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 2.1.1 (latest 2.1.1)' ]; echo $?)"
run nonsense
ok "bad version: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"

export STUB_RELEASE="" STUB_TAGS=$'v1.9.0\nv1.10.0\nnightly\nv1.10.0-rc1'
run 1.10.0
ok "no release: highest semver tag, 1.10 above 1.9 (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.10.0 (latest 1.10.0)' ]; echo $?)"
export STUB_TAGS=$'v2.0.0-rc1'
run 2.0.0
ok "a pre-release is below its release (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 2.0.0 (latest 2.0.0-rc1)' ]; echo $?)"

export STUB_TAGS=""
mkdir -p "$tmp/clone/.claude-plugin" && echo '{"name":"x","version":"2.1.1"}' > "$tmp/clone/.claude-plugin/plugin.json"
run 2.2.0
ok "no release or tag: the version file (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 2.2.0 (latest 2.1.1)' ]; echo $?)"
rm -rf "$tmp/clone/.claude-plugin"
run 0.1.0
ok "no version anywhere: waiting, latest none (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 0.1.0 (latest none)' ]; echo $?)"

# Another repo's version (optivem/claude-skills#595): its releases, never the clone's, and never the clone's version file.
export STUB_RELEASE=multitier-dotnet-v1.0.244 STUB_OTHER_RELEASE=v1.7.2
body $'## Why\nNeeds the new CLI.\n\nNot before: x/y 1.7.0'
ok "repo form in the body: that repo's release (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.7.0 (latest 1.7.2)' ]; echo $?)"
body $'- **Not before:** `x/y v1.8.0`'
ok "repo form, bold and backticks: waiting on that repo (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 1.8.0 (latest 1.7.2)' ]; echo $?)"
run x/y 1.7.2
ok "repo argument: that repo's release (got $rc: $out)" "$([ "$rc" -eq 0 ] && [ "$out" = 'released 1.7.2 (latest 1.7.2)' ]; echo $?)"
mkdir -p "$tmp/clone/.claude-plugin" && echo '{"name":"x","version":"9.0.0"}' > "$tmp/clone/.claude-plugin/plugin.json"
STUB_OTHER_RELEASE="" run x/y 1.0.0
ok "another repo without a release: the clone's version file is not read (got $rc: $out)" "$([ "$rc" -eq 1 ] && [ "$out" = 'waiting on release 1.0.0 (latest none)' ]; echo $?)"
rm -rf "$tmp/clone/.claude-plugin"
run notarepo 1.0.0
ok "bad repo argument: exit 2 (got $rc)" "$([ "$rc" -eq 2 ]; echo $?)"
export STUB_RELEASE=v2.1.1 STUB_OTHER_RELEASE=""

STUB_UNATTACHED=1 run 1.0.0
ok "repo not attached: exit 5 with the attach hint (got $rc)" "$([ "$rc" -eq 5 ] && grep -q "attach it to the session" "$tmp/err"; echo $?)"

echo "not-before: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
