#!/usr/bin/env bash
# Tests for scripts/dashboard-setup.sh (optivem/claude-skills#638): the home copy, the clones of scope.json's repos (a gh stub),
# the owner, --repo, the printed paths, and the failure paths; then dashboard.sh on the set-up workspace (a status.sh stub).
# No network: jq is on PATH, gh is a stub. Run: bash scripts/tests/dashboard-setup.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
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
[ "$1 $2" = "repo clone" ] || exit 9
case "$3" in *bad*) echo "not found" >&2; exit 1 ;; esac
git init -q "$4" && git -C "$4" remote add origin "https://github.com/$3.git"
EOF
chmod +x "$tmp/stub/gh"
export PATH="$tmp/stub:$PATH" GH_LOG="$tmp/gh.log"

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
printf '#!/usr/bin/env bash\nfor r in o/home o/a x/b; do printf "%%s\\tsource\\tlabels\\n%%s\\tpipeline\\tpass\\n" "$r" "$r"; done\n' > "$tmp/status.sh"
OPTIVEM_STATUS_SH="$tmp/status.sh" bash "$scripts/dashboard.sh" -C "$tmp/w/root/home" -o "$tmp/d.html" >/dev/null 2>"$tmp/derr"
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

echo "dashboard-setup.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
