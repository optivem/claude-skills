# Shared set-up of the lane-cleanup*.test.sh files of lane-cleanup.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)" || exit 1; tmp="$(cd "$tmp" && pwd -P)"; trap 'rm -rf "$tmp"' EXIT
. "$scripts/tests/gh-optivem-stub.sh"; gh_optivem_stub "$tmp/bin"; mv "$tmp/bin/gh" "$tmp/bin/gh-optivem"
cat >"$tmp/bin/gh" <<STUB
#!/usr/bin/env bash
[ "\${1:-}" = api ] || exec "$tmp/bin/gh-optivem" "\$@"
case "\$*" in
  *"/pulls?"*) [ ! -f "$tmp/pr-fail" ] || exit 1; cat "$tmp/prs" ;;
  *"/issues/"*) n="\${2##*/}"; [ -f "$tmp/issues/\$n" ] || exit 1; cat "$tmp/issues/\$n" ;;
  *) exit 1 ;;
esac
STUB
# a "link" in every clone named linked*: find reports <clone>/alink, readlink says it points at $tmp/outside
cat >"$tmp/bin/find" <<STUB
#!/usr/bin/env bash
if [ "\${3:-}" = -type ] && [ "\${4:-}" = l ]; then case "\$2" in */linked*) echo "\$2/alink"; exit 0 ;; esac; fi
# FIND_FAIL: the transcript search fails; the search for clones finds them and fails
# WALK_FAIL: the walk over a clone's own files fails
if [ -n "\${WALK_FAIL:-}" ]; then case " \$* " in *" -exec stat "*) echo 1000; exit 1 ;; esac; fi
if [ -n "\${FIND_FAIL:-}" ]; then case " \$* " in *" -mmin "*) exit 1 ;; *" -maxdepth 4 "*) "$(command -v find)" "\$@"; exit 1 ;; esac; fi
exec "$(command -v find)" "\$@"
STUB
cat >"$tmp/bin/readlink" <<STUB
#!/usr/bin/env bash
case "\${1:-}" in */alink) echo "$tmp/outside" ;; *) exec "$(command -v readlink)" "\$@" ;; esac
STUB
# GREP_FAIL: the search of the transcripts for scratchpads fails
cat >"$tmp/bin/grep" <<STUB
#!/usr/bin/env bash
if [ -n "\${GREP_FAIL:-}" ] && [ "\${1:-}" = -rHoE ]; then exit 2; fi
exec "$(command -v grep)" "\$@"
STUB
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1
export OPTIVEM_SCRATCH_ROOT="$tmp/claude" CLAUDE_CONFIG_DIR="$tmp/cfg"
unset CLAUDE_CODE_SESSION_ID LOCALAPPDATA
mkdir -p "$HOME" "$tmp/claude" "$tmp/cfg/projects/p" "$tmp/cfg/sessions" "$tmp/issues" "$tmp/outside" "$tmp/o"
echo precious >"$tmp/outside/file"; : >"$tmp/prs"
pass=0; fail=0; out=""
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "$out"; fi; }
has() { ok "$1" "$(grep -qE -- "$2" <<<"$out"; echo $?)"; }
# $1 = name, $2 = a clone path suffix, $3 = what its block of the report must say
block() { awk -v c="$2" '/^(clone|branch|clones)/ { on = ($1 == "clone" && substr($2, length($2) - length(c) + 1) == c) } on' <<<"$out"; }
says() { ok "$1" "$(block x "$2" | grep -qE -- "$3"; echo $?)"; }
lc() { out="$(bash "$scripts/lane-cleanup.sh" "$@" 2>&1)"; rc=$?; }
commit() { git -C "$1" add -A && git -C "$1" commit -qm "$2"; }
old() { GIT_COMMITTER_DATE="$(($(date +%s) - 300000)) +0000" "$@"; }

git init -q --bare -b main "$tmp/o/shop.git"
git init -q -b main "$tmp/main"; m="$tmp/main"
git -C "$m" config user.name "Ana Test"; git -C "$m" config user.email ana@test; git -C "$m" config core.autocrlf false
export GIT_AUTHOR_NAME="Ana Test" GIT_AUTHOR_EMAIL=ana@test GIT_COMMITTER_NAME="Ana Test" GIT_COMMITTER_EMAIL=ana@test
seq 1 30 >"$m/a.txt"; printf 'build/\n.phpunit.cache/\n' >"$m/.gitignore"; commit "$m" start
git -C "$m" remote add origin "$tmp/o/shop.git"; git -C "$m" push -q -u origin main

# scratchpads: s/1 ended, s/2 running (fresh transcript), s/3 open, s/4 unknown, <project>/<uuid> ended
u=11111111-2222-3333-4444-555555555555
pad() { mkdir -p "$tmp/claude/$1/scratchpad"; }
transcript() { printf '{"attachment":{"type":"environment","scratchpadDirectory":"%s"}}\n' "$tmp/claude/$2/scratchpad" >"$tmp/cfg/projects/p/$1.jsonl"; }
for d in s/1 s/2 s/3 s/4 "proj/$u"; do pad "$d"; done
transcript ended1 s/1; transcript running2 s/2; transcript open3 s/3; echo '{}' >"$tmp/cfg/projects/p/$u.jsonl"
touch -d '3 days ago' "$tmp/cfg/projects/p/ended1.jsonl" "$tmp/cfg/projects/p/open3.jsonl" "$tmp/cfg/projects/p/$u.jsonl"
echo '{"pid":1,"sessionId":"open3"}' >"$tmp/cfg/sessions/1.json"
e="$tmp/claude/s/1/scratchpad"
clone() { git clone -q "$m" "$1"; git -C "$1" remote set-url origin "$tmp/o/shop.git"; }
br() { git -C "$m" switch -q -c "$1" main && echo "$1" >"$m/$2" && git -C "$m" add -A && old git -C "$m" commit -qm "$3" && git -C "$m" push -q origin "$1" && git -C "$m" switch -q main && git -C "$m" branch -q -D "$1"; }
ll() { lc list -C "$m"; }
