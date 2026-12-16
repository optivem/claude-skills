#!/usr/bin/env bash
# Tests for scripts/scope.sh: the Scope flags order (--repo, --workspace, the repos file, the current repo).
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
export OPTIVEM_REPOS_FILE=testrepos.json
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: [%s] %s\n' "$case" "$1"; fi; }

ws="$tmp/ws"; mkdir -p "$ws"
for r in home alpha beta gamma; do mkdir -p "$ws/$r"; git -C "$ws/$r" init -q; git -C "$ws/$r" remote add origin "https://github.com/o/$r.git"; done
echo '{"folders":[{"path":"beta"},{"path":"gamma"}]}' > "$ws/x.code-workspace"
run() { out="$(bash "$scripts/scope.sh" -C "$ws/alpha" "$@" 2>"$tmp/err")"; rc=$?; }
repos() { tail -n +2 <<<"$out" | awk '{print $1}' | paste -sd, -; }

case=current; run --scope
ok "exit 0 (got $rc: $(cat "$tmp/err"))" "$rc"
ok "no repos file: the current repo" "$(head -1 <<<"$out" | grep -qx 'scope current 1'; echo $?)"
ok "lists alpha" "$([ "$(repos)" = o/alpha ]; echo $?)"

echo '{"repos": ["gamma", "home", "alpha"]}' > "$ws/home/testrepos.json"
case=default-current; run
ok "no flag, repos file present: the current repo only (optivem/claude-skills#810)" "$(head -1 <<<"$out" | grep -qx 'scope current 1' && [ "$(repos)" = o/alpha ]; echo $?)"
case=default-own-file; out="$(bash "$scripts/scope.sh" -C "$ws/home" 2>"$tmp/err")"; rc=$?
ok "no flag, the current clone has its own repos file: its repos (optivem/claude-skills#833) (got $(head -1 <<<"$out"))" "$([ "$rc" -eq 0 ] && head -1 <<<"$out" | grep -q '^scope scope.json 3 .*home/testrepos.json$' && [ "$(repos)" = o/gamma,o/home,o/alpha ]; echo $?)"
case=scope-json; run --scope
ok "exit 0 (got $rc)" "$rc"
ok "--scope: repos file wins over the current repo" "$(head -1 <<<"$out" | grep -q '^scope scope.json 3 .*home/testrepos.json$'; echo $?)"
ok "file order kept" "$([ "$(repos)" = o/gamma,o/home,o/alpha ]; echo $?)"

case=missing; echo '{"repos": ["gamma", "nothere", "alpha"]}' > "$ws/home/testrepos.json"; run --scope
ok "without --missing: output unchanged, warning on stderr" "$(head -1 <<<"$out" | grep -q '^scope scope.json 2 ' && ! grep -q '^missing' <<<"$out" && grep -q "'nothere' is listed" "$tmp/err"; echo $?)"
run --scope --missing
ok "--missing: exit 0 (got $rc)" "$rc"
ok "--missing: one missing line after the repos, owner/repo and expected path (got $(tail -1 <<<"$out"))" "$(tail -1 <<<"$out" | grep -qE '^missing o/nothere .*/ws/nothere$' && [ "$(grep -c '^missing' <<<"$out")" -eq 1 ]; echo $?)"
echo '{"repos": ["gamma", "other/elsewhere", "alpha"]}' > "$ws/home/testrepos.json"; run --scope --missing
ok "--missing: an owner/repo entry keeps its owner (got $(tail -1 <<<"$out"))" "$(tail -1 <<<"$out" | grep -qE '^missing other/elsewhere .*/ws/elsewhere$'; echo $?)"
ok "--missing: count is the cloned repos" "$(head -1 <<<"$out" | grep -q '^scope scope.json 2 '; echo $?)"
ok "--missing: no not-cloned warning on stderr" "$(! grep -q 'not cloned' "$tmp/err"; echo $?)"
echo '{"repos": ["gamma", "home", "alpha"]}' > "$ws/home/testrepos.json"

# optivem/claude-skills#688: the repos file's repos are named from their .git/config, no git process per repo.
case=no-per-repo-git; mkdir -p "$tmp/bin"; realgit="$(command -v git)"
printf '#!/usr/bin/env bash\necho "$*" >> "%s"\nexec "%s" "$@"\n' "$tmp/gitcalls" "$realgit" > "$tmp/bin/git"; chmod +x "$tmp/bin/git"
: > "$tmp/gitcalls"; PATH="$tmp/bin:$PATH" run --scope
ok "exit 0 and the same list (got $(repos))" "$([ "$rc" -eq 0 ] && [ "$(repos)" = o/gamma,o/home,o/alpha ]; echo $?)"
ok "no git remote call per repo, only the current repo's for the not-in-scope FYI (got: $(grep -c remote "$tmp/gitcalls"))" "$([ "$(grep -c remote "$tmp/gitcalls")" -le 1 ]; echo $?)"
case=insteadof; git -C "$ws/alpha" config url."https://github.com/o/".insteadOf "gh:"; git -C "$ws/alpha" remote set-url origin gh:alpha.git; run --scope
ok "a URL rewrite (insteadOf) still resolves through git (got $(repos))" "$([ "$rc" -eq 0 ] && [ "$(repos)" = o/gamma,o/home,o/alpha ]; echo $?)"
git -C "$ws/alpha" config --unset url."https://github.com/o/".insteadOf; git -C "$ws/alpha" remote set-url origin https://github.com/o/alpha.git

case=workspace; run --workspace
ok "--workspace: the .code-workspace folders, not the repos file" "$(head -1 <<<"$out" | grep -qx 'scope workspace 2' && [ "$(repos)" = o/beta,o/gamma ]; echo $?)"

case=repo; run --repo beta --workspace
ok "--repo wins over --workspace and the repos file" "$(head -1 <<<"$out" | grep -qx 'scope repo 1' && [ "$(repos)" = o/beta ]; echo $?)"

ok "--repo with --workspace: one FYI line on stderr" "$([ "$(grep -c 'FYI: --repo and --workspace both given; the --repo list wins' "$tmp/err")" -eq 1 ]; echo $?)"

case=comma; run --repo gamma,beta
ok "--repo a,b: both repos, listing order (got $out)" "$(head -1 <<<"$out" | grep -qx 'scope repo 2' && [ "$(repos)" = o/beta,o/gamma ]; echo $?)"
ok "no FYI without --workspace" "$([ ! -s "$tmp/err" ]; echo $?)"

case=unknown; run --repo nope
ok "unknown --repo fails" "$([ "$rc" -eq 1 ] && grep -q "no repo 'nope'" "$tmp/err"; echo $?)"

case=usage; run --bogus
ok "bad flag: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

# optivem/claude-skills#775: the repos file's source and list come from one workspace.sh call.
case=one-workspace-call; mkdir -p "$tmp/wbin"; cp "$scripts/scope.sh" "$tmp/wbin/scope.sh"
printf '#!/usr/bin/env bash\necho x >> "%s"\nexec bash "%s/workspace.sh" "$@"\n' "$tmp/wscalls" "$scripts" > "$tmp/wbin/workspace.sh"
: > "$tmp/wscalls"; out="$(bash "$tmp/wbin/scope.sh" -C "$ws/alpha" --scope 2>&1)"
ok "scope.json resolve calls workspace.sh once (got $(grep -c x "$tmp/wscalls"))" "$([ "$(grep -c x "$tmp/wscalls")" -eq 1 ] && head -1 <<<"$out" | grep -q '^scope scope.json 3 '; echo $?)"

# optivem/claude-skills#810: --scope with the current repo not in the repos file: one FYI line, the list unchanged.
case=not-listed; echo '{"repos": ["gamma", "beta"]}' > "$ws/home/testrepos.json"; run --scope
ok "FYI names the current repo (got: $(cat "$tmp/err"))" "$(grep -c 'FYI: the current repo o/alpha is not in scope.json' "$tmp/err" | grep -qx 1; echo $?)"
ok "list unchanged" "$([ "$(repos)" = o/gamma,o/beta ]; echo $?)"
echo '{"repos": ["gamma", "home", "alpha"]}' > "$ws/home/testrepos.json"; run --scope
ok "listed: no FYI" "$([ ! -s "$tmp/err" ]; echo $?)"
rm "$ws/home/testrepos.json"; run --scope
ok "--scope without a repos file: the current repo" "$(head -1 <<<"$out" | grep -qx 'scope current 1'; echo $?)"

echo "scope.test.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
