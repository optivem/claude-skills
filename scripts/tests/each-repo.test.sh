#!/usr/bin/env bash
# Tests for scripts/each-repo.sh (optivem/claude-skills#645): repos run side by side, output in repo order with the
# repo prefix (or raw), {dir} and {repo} filled in, a failing repo named and the exit 1, the batch capped at 7, and
# the scope resolved by scope.sh. Throwaway folders, no network. Run: bash scripts/tests/each-repo.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
# gh is a stub (the batch check reads the allowance): a full one unless LEFT says otherwise, and no wait is real.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >>"${RATE_CALLS:-/dev/null}"
echo "${LEFT:-5000} 2000"
SH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH" OPTIVEM_GH_SLEEP=true OPTIVEM_GH_NOW=1000 OPTIVEM_GH_WAIT_LOG="$tmp/waits.log"
pass=0; fail=0
ok() { if [ "$2" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
eq() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '  want: %s\n  got:  %s\n' "$2" "$3"; fi; }
for r in a b c; do mkdir -p "$tmp/$r"; done
# a slow first repo: its output still comes first. With MEET set, each repo marks that it started and ends only once
# all three have (up to 60 s): run one after another they fail, so passing proves the overlap, however loaded the
# machine is (optivem/claude-skills#942).
cat > "$tmp/cmd.sh" <<'SH'
#!/usr/bin/env bash
if [ -n "${MEET:-}" ]; then
  : > "$MEET/$2"; SECONDS=0
  while met=("$MEET"/*); [ "${#met[@]}" -lt 3 ]; do
    [ "$SECONDS" -lt 60 ] || { echo "$2: the other repos did not start" >&2; exit 1; }
    sleep 0.1
  done
fi
case "$1" in */a) sleep 3 ;; */b) sleep 2 ;; */c) sleep 1 ;; esac
echo "in $(basename "$1") as $2"
SH
er() { bash "$scripts/each-repo.sh" --dir "$tmp/a" --dir "$tmp/b" --dir "$tmp/c" "$@"; }

mkdir "$tmp/meet"
out="$(MEET="$tmp/meet" er -- bash "$tmp/cmd.sh" {dir} {repo} | tr -d '\r')"; rc=$?
ok "side by side: all three repos started before any ended, exit 0" "$rc"
eq "repo order kept, prefixed, {dir} and {repo} filled in" "$(printf 'a\tin a as a\nb\tin b as b\nc\tin c as c')" "$out"

eq "--no-prefix: raw output" "$(printf 'in a as a\nin b as b\nin c as c')" "$(er --no-prefix -- bash "$tmp/cmd.sh" {dir} {repo} | tr -d '\r')"

s=$(date +%s); er --jobs 1 -- bash "$tmp/cmd.sh" {dir} {repo} >/dev/null; e=$(date +%s)
ok "--jobs 1: one at a time" "$([ $((e - s)) -ge 6 ] && echo 0 || echo 1)"

cat > "$tmp/flaky.sh" <<'SH'
#!/usr/bin/env bash
case "$1" in */b) echo "b broke" >&2; exit 4 ;; esac
echo "ok $(basename "$1")"
SH
out="$(er -- bash "$tmp/flaky.sh" {dir} 2>"$tmp/err" | tr -d '\r')"; rc=$?
ok "a failing repo: exit 1" "$([ "$rc" = 1 ] && echo 0 || echo 1)"
eq "the others still run" "$(printf 'a\tok a\nc\tok c')" "$out"
ok "the failing repo is named with its exit" "$(grep -q 'each-repo: b exit 4' "$tmp/err"; echo $?)"
ok "its stderr is kept, prefixed" "$(grep -q "$(printf 'b\tb broke')" "$tmp/err"; echo $?)"

# the batch is capped at 7: 8 repos, each records how many run at once
mkdir -p "$tmp/many"; dd=()
for n in 1 2 3 4 5 6 7 8; do mkdir -p "$tmp/many/r$n"; dd+=(--dir "$tmp/many/r$n"); done
cat > "$tmp/count.sh" <<'SH'
#!/usr/bin/env bash
touch "$1/.on"; sleep 1; ls "$1/.." | while read -r d; do [ -e "$1/../$d/.on" ] && echo "$d"; done | wc -l > "$1/.seen"; rm -f "$1/.on"
SH
bash "$scripts/each-repo.sh" "${dd[@]}" --jobs 20 -- bash "$tmp/count.sh" {dir} >/dev/null
most=$(cat "$tmp"/many/*/.seen | sort -n | tail -1 | tr -d ' ')
ok "never more than 7 at once (saw $most)" "$([ "$most" -le 7 ] && echo 0 || echo 1)"

bash "$scripts/each-repo.sh" --dir "$tmp/a" >/dev/null 2>&1; ok "no command: exit 2" "$([ $? = 2 ] && echo 0 || echo 1)"
bash "$scripts/each-repo.sh" --dir "$tmp/none" -- true >/dev/null 2>&1; ok "a missing folder: exit 2" "$([ $? = 2 ] && echo 0 || echo 1)"
bash "$scripts/each-repo.sh" --dir "$tmp/a" --jobs x -- true >/dev/null 2>&1; ok "a bad --jobs: exit 2" "$([ $? = 2 ] && echo 0 || echo 1)"

# --timeout S (optivem/claude-skills#862): a repo over S seconds is stopped and named; the others still pass.
printf '#!/usr/bin/env bash\ncase "$1" in */a) exec sleep 30 ;; esac\necho "in ${1##*/} as $2"\n' > "$tmp/stall.sh"
s=$(date +%s); out="$(er --timeout 2 -- bash "$tmp/stall.sh" {dir} {repo} 2>"$tmp/err" | tr -d '\r')"; rc=$?; e=$(date +%s)
ok "--timeout: exit 1 when one repo ran over" "$([ "$rc" = 1 ] && echo 0 || echo 1)"
ok "--timeout: the slow repo is named on stderr (got: $(cat "$tmp/err"))" "$(grep -q '^each-repo: a timed out after 2 s$' "$tmp/err" && echo 0 || echo 1)"
eq "--timeout: the others' output kept" "$(printf 'b\tin b as b\nc\tin c as c')" "$out"
ok "--timeout: stopped within the limit, not after 30 s (took $((e - s)) s)" "$([ $((e - s)) -lt 15 ] && echo 0 || echo 1)"
# The time a command waits for GitHub does not count against --timeout (optivem/claude-skills#1106).
cat > "$tmp/waits.sh" <<'SH'
OPTIVEM_GH_LIB_ONLY=1 . "$1"
gh_sleep 3
echo waited
SH
out="$(er --timeout 1 -- bash "$tmp/waits.sh" "$scripts/lib.sh" 2>"$tmp/err" | tr -d '\r')"; rc=$?
eq "--timeout: a wait for GitHub is not counted" "$(printf 'a\twaited\nb\twaited\nc\twaited')" "$out"
bash "$scripts/each-repo.sh" --dir "$tmp/a" --timeout x -- true >/dev/null 2>&1; ok "a bad --timeout: exit 2" "$([ $? = 2 ] && echo 0 || echo 1)"

# --in-dir (optivem/claude-skills#865): the command runs with the repo's clone dir as its working directory.
out="$(er --in-dir --no-prefix -- pwd | tr -d '\r' | sed 's#.*/##' | tr '\n' ' ')"
eq "--in-dir: each command runs in its own clone dir" "a b c " "$out"

# no --dir: the repos come from scope.sh (a single clone: the current repo)
export HOME="$tmp/home"; mkdir -p "$HOME/.claude"
git init -q "$tmp/ws/one" && git -C "$tmp/ws/one" remote add origin https://github.com/o/one.git
out="$(bash "$scripts/each-repo.sh" -C "$tmp/ws/one" -- echo {repo} | tr -d '\r')"
eq "the scope's repos, named owner/repo" "$(printf 'o/one\to/one')" "$out"
eq "{repos}: every repo of the run, comma-separated" "$(printf 'x a,b,c\nx a,b,c\nx a,b,c')" "$(er --no-prefix -- echo x {repos} | tr -d '\r')"


# optivem/claude-skills#1106: a low allowance slows the batch down: one repo at a time, paced, and it says so.
mkdir "$tmp/meet2"
cat > "$tmp/pace.sh" <<'SH'
#!/usr/bin/env bash
echo "pace ${OPTIVEM_GH_PACE:-none}"
SH
: > "$tmp/waits.log"
export RATE_CALLS="$tmp/rate-calls"
out="$(LEFT=100 er --no-prefix -- bash "$tmp/pace.sh" 2>/dev/null | tr -d '\r')"
eq "low allowance: the allowance is read once per batch" "1" "$(: >"$tmp/rate-calls"; LEFT=100 er --no-prefix -- true >/dev/null 2>&1; grep -c . "$tmp/rate-calls")"
eq "low allowance: every repo's command is paced" "$(printf 'pace 10\npace 10\npace 10')" "$out"
ok "low allowance: recorded for the hand-back" "$(grep -q 'allowance low (100 calls left)' "$tmp/waits.log"; echo $?)"
eq "enough allowance: no pacing" "$(printf 'pace none\npace none\npace none')" "$(er --no-prefix -- bash "$tmp/pace.sh" | tr -d '\r')"

echo "each-repo: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
