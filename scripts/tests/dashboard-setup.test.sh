#!/usr/bin/env bash
# Tests for scripts/dashboard-setup.sh (optivem/claude-skills#638): the home copy, the clones of scope.json's repos (a gh stub),
# the owner, --repo, the printed paths, and the failure paths; then dashboard.sh on the set-up workspace (gh api stubbed).
# No network: jq is on PATH, gh is a stub. Run: bash scripts/tests/dashboard-setup.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; if command -v cygpath >/dev/null 2>&1; then tmp="$(cygpath -m "$tmp")"; fi  # Git Bash: one C:/ path for bash and the native jq alike
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
ok() { if [ "$1" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $2"; fi; }
has() { grep -qF -- "$2" "$1"; ok $? "expected in $(basename "$1"): $2"; }
hasnt() { ! grep -qF -- "$2" "$1"; ok $? "unexpected in $(basename "$1"): $2"; }

# gh stub: `gh repo clone <ref> <dir> -- ...` logs the call and makes a git repo with that origin; a ref with "bad" fails.
mkdir -p "$tmp/stub"
cat > "$tmp/stub/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
# dashboard.sh's reads (gh api <path>): nothing open, no workflows, every label, a rate limit.
if [ "$1" = api ]; then
  case "$*" in
    *rate_limit*) echo "4900 5000 1796940000" ;;
    */labels*) echo '[{"name":"P0"},{"name":"P1"},{"name":"P2"},{"name":"P3"},{"name":"decision"},{"name":"spike"},{"name":"human"},{"name":"deferred"},{"name":"live-check"},{"name":"setup"},{"name":"stuck"},{"name":"run"}]' ;;
    *actions/workflows*) echo '{"workflows":[]}' ;;
    *) echo '[]' ;;
  esac
  exit 0
fi
[ "$1 $2" = "repo clone" ] || exit 9
case "$3" in *bad*) echo "not found" >&2; exit 1 ;; esac
git init -q "$4" && git -C "$4" remote add origin "https://github.com/$3.git"
EOF
chmod +x "$tmp/stub/gh"
export PATH="$(if command -v cygpath >/dev/null 2>&1; then cygpath -u "$tmp/stub"; else echo "$tmp/stub"; fi):$PATH" GH_LOG="$tmp/gh.log"

git -C "$tmp" init -q src; git -C "$tmp/src" remote add origin https://github.com/o/home.git
printf '{"repos": ["home", "a", "x/b"]}\n' > "$tmp/src/scope.json"

bash "$scripts/dashboard-setup.sh" -C "$tmp/src" --into "$tmp/w" >"$tmp/out" 2>"$tmp/err"
ok $? "setup exits 0"
ws="$(cd "$tmp/w" && pwd)"
has "$tmp/out" "bin $ws/bin"; has "$tmp/out" "home $ws/root/home"
[ -f "$tmp/w/root/home/scope.json" ] && [ -e "$tmp/w/root/home/.git" ]; ok $? "home is copied with its .git"
has "$tmp/gh.log" "repo clone o/a $ws/root/a -- --depth 1 --filter=blob:none --quiet"
has "$tmp/gh.log" "repo clone x/b $ws/root/b"
hasnt "$tmp/gh.log" "clone o/home"
hasnt "$tmp/err" "installing"   # jq and gh are on PATH: nothing is downloaded

# The set-up workspace is what dashboard.sh needs: every scope.json repo read, exit 0.
bash "$scripts/dashboard.sh" -C "$tmp/w/root/home" -o "$tmp/d.html" >/dev/null 2>"$tmp/derr"
ok $? "dashboard.sh on the set-up workspace exits 0"
has "$tmp/d.html" "3 repos from scope.json"; hasnt "$tmp/d.html" "not cloned"

# --repo: only the named repos; --owner: the owner of bare names.
: > "$tmp/gh.log"
bash "$scripts/dashboard-setup.sh" -C "$tmp/src" --into "$tmp/w2" --owner p --repo a >/dev/null 2>&1
ok $? "--repo setup exits 0"
has "$tmp/gh.log" "repo clone p/a"; hasnt "$tmp/gh.log" "x/b"

# Failures: a repo not in scope.json, a clone that fails, no scope.json, bad arguments.
bash "$scripts/dashboard-setup.sh" -C "$tmp/src" --into "$tmp/w3" --repo nope >/dev/null 2>"$tmp/e3"
[ $? -eq 1 ]; ok $? "--repo not in scope.json exits 1"; has "$tmp/e3" "nope is not in"
printf '{"repos": ["home", "bad"]}\n' > "$tmp/src/scope.json"
bash "$scripts/dashboard-setup.sh" -C "$tmp/src" --into "$tmp/w4" >/dev/null 2>"$tmp/e4"
[ $? -eq 1 ]; ok $? "a failed clone exits 1"; has "$tmp/e4" "could not clone o/bad"
rm "$tmp/src/scope.json"
bash "$scripts/dashboard-setup.sh" -C "$tmp/src" --into "$tmp/w5" >/dev/null 2>"$tmp/e5"
[ $? -eq 1 ]; ok $? "no scope.json exits 1"; has "$tmp/e5" "no scope.json"
bash "$scripts/dashboard-setup.sh" -C "$tmp/src" >/dev/null 2>&1; [ $? -eq 2 ]; ok $? "no --into exits 2"
bash "$scripts/dashboard-setup.sh" --bogus >/dev/null 2>&1; [ $? -eq 2 ]; ok $? "bad argument exits 2"

# Downloads are checked against a pinned SHA-256 (optivem/claude-skills#654). A PATH without jq and gh, `uname` saying
# Linux x86_64 and a `curl` stub that writes $CURL_BODY: no network, the download path taken on any machine.
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*)  # the PATH-without-jq-and-gh below needs symlinks and a PATH of plain executables, which Windows Git Bash lacks
  echo "dashboard-setup.test.sh: $pass passed, $fail failed (the download checksum cases are skipped on Windows Git Bash: no symlinks to build the tool-less PATH; CI runs them)"
  [ "$fail" -eq 0 ]; exit $? ;;
esac
nt="$tmp/notools"; mkdir -p "$nt"
nt2="$tmp/notools2"; mkdir -p "$nt2"
IFS=: read -ra pdirs <<<"$PATH"
for d in "${pdirs[@]}"; do   # every tool on PATH but jq and gh: the first of each name, then the second (a wrapper's next one)
  for p in "$d"/*; do t="${p##*/}"
    { [ -x "$p" ] && [ "$t" != jq ] && [ "$t" != gh ]; } || continue
    if [ ! -e "$nt/$t" ]; then ln -s "$p" "$nt/$t"; elif [ ! -e "$nt2/$t" ]; then ln -s "$p" "$nt2/$t"; fi
  done
done
rm -f "$nt/uname" "$nt/curl"
printf '#!/usr/bin/env bash\n[ "$1" = -s ] && echo Linux || echo x86_64\n' > "$nt/uname"
printf '#!/usr/bin/env bash\nwhile [ $# -gt 0 ]; do [ "$1" = -o ] && { printf %%s "$CURL_BODY" > "$2"; shift; }; shift; done\n' > "$nt/curl"
chmod +x "$nt/uname" "$nt/curl"
printf '{"repos": ["home"]}\n' > "$tmp/src/scope.json"
bashp="$(command -v bash)"
PATH="$nt:$nt2" CURL_BODY=tampered "$bashp" "$scripts/dashboard-setup.sh" -C "$tmp/src" --into "$tmp/w6" >/dev/null 2>"$tmp/e6"
[ $? -eq 1 ]; ok $? "a jq download with a bad checksum exits 1"
has "$tmp/e6" "jq download failed its checksum"; has "$tmp/e6" "expected 5942c9b0934e510ee61eb3e30273f1b3fe2590df93933a93d7c58b81d19c8ff5"
[ ! -e "$tmp/w6/bin/jq" ] && [ ! -e "$tmp/w6/jq.download" ]; ok $? "the bad jq download is not left behind"
PATH="$nt:$nt2" CURL_BODY=x OPTIVEM_JQ_VERSION=9.9 "$bashp" "$scripts/dashboard-setup.sh" -C "$tmp/src" --into "$tmp/w7" >/dev/null 2>"$tmp/e7"
[ $? -eq 1 ]; ok $? "another jq version with no checksum exits 1"; has "$tmp/e7" "no pinned SHA-256 for jq; set OPTIVEM_JQ_SHA256"
# jq passes its (overridden) checksum and is installed; gh then fails its own pinned one.
sum="$(printf %s good | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)"
PATH="$nt:$nt2" CURL_BODY=good OPTIVEM_JQ_SHA256="$sum" "$bashp" "$scripts/dashboard-setup.sh" -C "$tmp/src" --into "$tmp/w8" >/dev/null 2>"$tmp/e8"
[ $? -eq 1 ]; ok $? "a gh download with a bad checksum exits 1"
[ -x "$tmp/w8/bin/jq" ]; ok $? "a jq download with a matching checksum is installed"
has "$tmp/e8" "gh download failed its checksum"; [ ! -e "$tmp/w8/gh.tar.gz" ] && [ ! -e "$tmp/w8/bin/gh" ]; ok $? "the bad gh download is not left behind"

echo "dashboard-setup.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
