#!/usr/bin/env bash
# Tests for scripts/workspace.sh --repo (repeatable) and the repos file (--scope, --missing --scope, --source, --generate-code-workspace; --code-workspace is unaffected);
# a repo with no origin or a non-GitHub origin fails the listing (optivem/claude-skills#659).
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }

ws="$tmp/ws"; mkdir -p "$ws"
for r in alpha beta gamma; do mkdir -p "$ws/$r"; git -C "$ws/$r" init -q; git -C "$ws/$r" remote add origin "https://github.com/o/$r.git"; done
run() { out="$(bash "$scripts/workspace.sh" "$@" "$ws/alpha" 2>"$tmp/err")"; rc=$?; }

case=none; run
ok "lists all three" "$([ "$(wc -l <<<"$out")" -eq 3 ]; echo $?)"

case=two-repeated; run --repo gamma --repo o/alpha
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "two lines" "$([ "$(wc -l <<<"$out")" -eq 2 ]; echo $?)"
ok "alpha first (listing order)" "$(head -1 <<<"$out" | grep -q '^o/alpha '; echo $?)"
ok "gamma second" "$(tail -1 <<<"$out" | grep -q '^o/gamma '; echo $?)"
ok "beta left out" "$(! grep -q beta <<<"$out"; echo $?)"

case=comma-list; run --repo gamma,o/alpha
ok "comma list: exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "comma list: the same as two --repo flags" "$([ "$(awk '{print $1}' <<<"$out" | paste -sd, -)" = o/alpha,o/gamma ]; echo $?)"

case=comma-unknown; run --repo beta,nope
ok "comma list with an unknown repo: exit 1, names it" "$([ "$rc" -eq 1 ] && grep -q "no repo 'nope'" "$tmp/err"; echo $?)"

case=path; run --repo "$(cd "$ws/beta" && { pwd -W 2>/dev/null || pwd; })"
ok "a path picks the repo" "$(grep -q '^o/beta ' <<<"$out"; echo $?)"

case=path-trailing-slash; run --repo "$(cd "$ws/beta" && { pwd -W 2>/dev/null || pwd; })/"
ok "a path with a trailing slash picks the repo" "$(grep -q '^o/beta ' <<<"$out"; echo $?)"

case=unknown; run --repo beta --repo nope
ok "exit 1" "$([ "$rc" -eq 1 ]; echo $?)"
ok "names the unknown repo" "$(grep -q "no repo 'nope'" "$tmp/err"; echo $?)"

# --- repos file (home repo repo list) ---
RF=testrepos.json; export OPTIVEM_REPOS_FILE=$RF
ws2="$tmp/ws2"; mkdir -p "$ws2"
for r in home gamma alpha beta; do mkdir -p "$ws2/$r"; git -C "$ws2/$r" init -q; git -C "$ws2/$r" remote add origin "https://github.com/o/$r.git"; done
run2() { out="$(bash "$scripts/workspace.sh" "$@" "$ws2/alpha" 2>"$tmp/err")"; rc=$?; }
echo '{"folders":[{"path":"alpha"}]}' > "$ws2/x.code-workspace"

case=no-file; run2 --scope
ok "--scope without a repos file fails (exit 1)" "$([ "$rc" -eq 1 ]; echo $?)"
ok "--scope names the file" "$(grep -q "no $RF" "$tmp/err"; echo $?)"
run2 --source
ok "--source prints nothing without a repos file" "$([ "$rc" -eq 0 ] && [ -z "$out" ]; echo $?)"

echo '{"repos": ["gamma", "o/home", "ghost", "alpha"]}' > "$ws2/home/$RF"
case=scope; run2 --scope
ok "exit 0 (got $rc)" "$rc"
ok "file order kept (gamma home alpha)" "$([ "$(awk '{print $1}' <<<"$out" | paste -sd, -)" = "o/gamma,o/home,o/alpha" ]; echo $?)"
ok "beta (unlisted) left out" "$(! grep -q beta <<<"$out"; echo $?)"
ok "missing clone noted on stderr" "$(grep -q "'ghost' is listed in" "$tmp/err"; echo $?)"
run2 --missing --scope
ok "--missing --scope lists ghost only" "$([ "$out" = ghost ]; echo $?)"
run2 --scope --repo alpha
ok "--repo narrows" "$([ "$(wc -l <<<"$out")" -eq 1 ] && grep -q '^o/alpha ' <<<"$out"; echo $?)"
run2 --source
ok "source is the repos file" "$(grep -q "^$RF .*home/$RF$" <<<"$out"; echo $?)"
run2 --code-workspace
ok "--code-workspace ignores the repos file (1 repo, alpha)" "$([ "$(wc -l <<<"$out")" -eq 1 ] && grep -q '^o/alpha ' <<<"$out"; echo $?)"
run2 --missing
ok "--missing (no --scope) does not report the repos file's ghost" "$([ -z "$out" ]; echo $?)"
run2 --generate-code-workspace
ok "generate: folders in order" "$([ "$(jq -r '[.folders[].path] | join(",")' <<<"$out")" = "gamma,home,ghost,alpha" ]; echo $?)"
ok "generate: settings object" "$([ "$(jq -c .settings <<<"$out")" = "{}" ]; echo $?)"

case=two-files; echo '{"repos": ["beta"]}' > "$ws2/beta/$RF"
run2 --scope
ok "two repos files fail" "$([ "$rc" -eq 1 ]; echo $?)"
ok "message names the files" "$(grep -q "more than one $RF" "$tmp/err" && grep -q "beta/$RF" "$tmp/err"; echo $?)"
rm "$ws2/beta/$RF"
echo '{"not": "a repo list"}' > "$ws2/beta/$RF"
run2 --scope
ok "a file without a repos array is ignored" "$rc"

case=gen-none; run --generate-code-workspace
ok "generate without a repos file fails" "$([ "$rc" -eq 1 ]; echo $?)"

# A repo whose origin is not a GitHub URL, or that has no origin, fails the listing with the folder, the cause and the
# fix; it is never named `-` (optivem/claude-skills#659).
ws3="$tmp/ws3"; mkdir -p "$ws3/good" "$ws3/bad"
git -C "$ws3/good" init -q; git -C "$ws3/good" remote add origin "https://github.com/o/good.git"
git -C "$ws3/bad" init -q
case=no-origin; out="$(bash "$scripts/workspace.sh" "$ws3/good" 2>"$tmp/err")"; rc=$?
ok "no origin: exit 1" "$([ "$rc" -eq 1 ]; echo $?)"
ok "no origin: names the folder, the cause and the fix" "$(grep -q "bad.*no origin remote.*git -C .*bad.\{0,1\} remote add origin https://github.com/<owner>/<repo>" "$tmp/err"; echo $?)"
ok "no origin: never prints - as a name" "$(! grep -q '^- ' <<<"$out"; echo $?)"
git -C "$ws3/bad" remote add origin "https://gitlab.example.com/o/bad.git"
case=non-github; out="$(bash "$scripts/workspace.sh" "$ws3/good" 2>"$tmp/err")"; rc=$?
ok "non-GitHub origin: exit 1" "$([ "$rc" -eq 1 ]; echo $?)"
ok "non-GitHub origin: names the folder, the URL and the fix" "$(grep -q "bad.*https://gitlab.example.com/o/bad.git.*git -C .*bad.\{0,1\} remote set-url origin https://github.com/<owner>/<repo>" "$tmp/err"; echo $?)"
ok "non-GitHub origin: never prints - as a name" "$(! grep -q '^- ' <<<"$out"; echo $?)"
case=other-repo-picked; out="$(bash "$scripts/workspace.sh" --repo good "$ws3/good" 2>"$tmp/err")"; rc=$?
ok "--repo picking a GitHub repo is not failed by an unpicked one" "$rc"

echo "workspace: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
