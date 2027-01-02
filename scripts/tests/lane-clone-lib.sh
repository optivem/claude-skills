# Shared set-up of the lane-clone*.test.sh files of lane-clone.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
. "$scripts/tests/gh-optivem-stub.sh"; gh_optivem_stub "$tmp/bin"
# df: the free KB of $tmp/free, on a file system whose name has a space (Git Bash)
printf '#!/usr/bin/env bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "C:/Program Files/Git 999999999 1 $(cat "%s/free") 7%% /"\n' "$tmp" > "$tmp/bin/df"; chmod +x "$tmp/bin/df"
export PATH="$tmp/bin:$PATH" HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1; mkdir -p "$HOME" "$tmp/sp"
echo 50000000 > "$tmp/free"
pass=0; fail=0
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "$out"; fi; }
lc() { out="$(bash "$scripts/lane-clone.sh" "$@" 2>&1)"; rc=$?; }
has() { ok "$1" "$(grep -qE -- "$2" <<<"$out"; echo $?)"; }
commit() { git -C "$1" add -A && git -C "$1" commit -qm "$2"; }

git init -q --bare -b main "$tmp/shop.git"
git init -q -b main "$tmp/main"; m="$(git -C "$tmp/main" rev-parse --show-toplevel)"
git -C "$m" config user.name "Ana Test"; git -C "$m" config user.email ana@test; git -C "$m" config core.autocrlf false; git -C "$m" config core.longpaths true
seq 1 30 > "$m/a.txt"; printf 'node_modules/\nvendor/\n.venv/\n' > "$m/.gitignore"; mkdir -p "$m/web"; echo '{}' > "$m/web/package-lock.json"
commit "$m" start; git -C "$m" remote add origin "$tmp/shop.git"; git -C "$m" push -q -u origin main
mkdir -p "$m/web/node_modules/dep" "$m/vendor/other"; echo dep > "$m/web/node_modules/dep/index.js"; echo x > "$m/vendor/other/x"
echo open > "$m/open.txt"
mk() { lc make -C "$m" --dir "$tmp/sp" --run "o/home#311" --lane "$@"; }

kept() { ok "$1" "$([ "$rc" -eq 3 ] && [ -d "$2" ]; echo $?)"; }
