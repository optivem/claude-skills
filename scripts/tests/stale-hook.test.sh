#!/usr/bin/env bash
# Tests for scripts/stale-hook.sh and its use in guard-shell.sh (optivem/claude-skills#276): a hook running from an
# older cached copy than the installed version warns once per session; a current copy, a newer copy and a clone stay
# silent. Run: bash scripts/tests/stale-hook.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
unset OPTIVEM_RUN
export TMPDIR="$tmp/t" CLAUDE_CONFIG_DIR="$tmp/cfg"
mkdir -p "$TMPDIR" "$CLAUDE_CONFIG_DIR/plugins"
printf '{"plugins":{"optivem@claude-skills":[{"version":"2.4.1"}]}}\n' > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
pass=0; fail=0
ok() { pass=$((pass + 1)); }
ko() { fail=$((fail + 1)); printf 'FAIL: %s\n' "$1"; }

copy() {  # $1 version, $2 parent dir: a plugin copy with the real scripts and that version
  local d="$2/$1"
  mkdir -p "$d/.claude-plugin" "$d/scripts"
  printf '{"name":"optivem","version":"%s"}\n' "$1" > "$d/.claude-plugin/plugin.json"
  cp "$src/stale-hook.sh" "$src/guard-shell.sh" "$d/scripts/"
  echo "$d"
}
cache="$tmp/cfg/plugins/cache/claude-skills/optivem"
old="$(copy 2.2.1 "$cache")"; cur="$(copy 2.4.1 "$cache")"; new="$(copy 2.5.0 "$cache")"; clone="$(copy 2.2.1 "$tmp/clone")"

out="$(bash "$old/scripts/stale-hook.sh" "$old" s1)"
case "$out" in "first	⚠ Warning: "*"old plugin copy 2.2.1; 2.4.1 is installed. The work goes on; when convenient, run /reload-plugins (or /optivem:update, then /reload-plugins).") ok ;; *) ko "old copy warns, first, and the work goes on (optivem/claude-skills#916): got '$out'" ;; esac
script="$(OPTIVEM_RUN=script bash "$old/scripts/stale-hook.sh" "$old" s0)"
case "$script" in "first	optivem: "*"old plugin copy 2.2.1; 2.4.1 is installed. Run /reload-plugins (or /optivem:update, then /reload-plugins), then run this command again.") ok ;; *) ko "a script-started run keeps the stop wording (optivem/claude-skills#639): got '$script'" ;; esac
out2="$(bash "$old/scripts/stale-hook.sh" "$old" s1)"; [ "$out2" = "again	${out#first	}" ] && ok || ko "second call in the same session: again, the same note (optivem/claude-skills#541): got '$out2'"
out="$(bash "$old/scripts/stale-hook.sh" "$old" s2)"; case "$out" in "first	"*) ok ;; *) ko "a new session warns first again: got '$out'" ;; esac
out="$(bash "$cur/scripts/stale-hook.sh" "$cur" s3)"; [ -z "$out" ] && ok || ko "current copy is silent: got '$out'"
out="$(bash "$new/scripts/stale-hook.sh" "$new" s4)"; [ -z "$out" ] && ok || ko "newer copy is silent: got '$out'"
out="$(bash "$clone/scripts/stale-hook.sh" "$clone" s5)"; [ -z "$out" ] && ok || ko "a clone outside the cache is silent: got '$out'"
out="$(bash "$old/scripts/stale-hook.sh" "$old" "")"; [ -z "$out" ] && ok || ko "no session id is silent: got '$out'"
bs='\'; out="$(bash "$old/scripts/stale-hook.sh" "${old//\//"$bs"}" s6)"; [ -n "$out" ] && ok || ko "a root with Windows backslashes still warns"

# Through the guard: an allowed command gets a systemMessage (user) and an additionalContext (model) once; every blocked
# one carries the note in its reason, also after the first warning (optivem/claude-skills#541).
hook() { jq -n --arg c "$1" --arg s "$2" '{tool_name:"Bash",session_id:$s,tool_input:{command:$c}}' | bash "$old/scripts/guard-shell.sh"; }
out="$(hook 'ls' g1 2>/dev/null)"; rc=$?
[ "$rc" = 0 ] && [ "$(jq -r .systemMessage <<<"$out" 2>/dev/null)" != "" ] && [ "$(jq -r .systemMessage <<<"$out")" != null ] && ok || ko "allowed command: exit 0 with a systemMessage (rc=$rc, out='$out')"
case "$(jq -r '.hookSpecificOutput | "\(.hookEventName) \(.additionalContext)"' <<<"$out" 2>/dev/null)" in "PreToolUse ⚠ Warning: "*"old plugin copy 2.2.1"*) ok ;; *) ko "allowed command: the note in additionalContext for the model (out='$out')" ;; esac
out="$(hook 'ls' g1 2>/dev/null)"; rc=$?; [ "$rc" = 0 ] && [ -z "$out" ] && ok || ko "allowed command, same session: silent (rc=$rc, out='$out')"
err="$(hook 'git pull' g1 2>&1 >/dev/null)"; rc=$?
[ "$rc" = 2 ] && case "$err" in *"raw \`git pull\` is blocked"*"old plugin copy 2.2.1"*) true ;; *) false ;; esac && ok || ko "blocked command after the first warning: exit 2 with the note (rc=$rc, err='$err')"
err="$(hook 'git pull' g1 2>&1 >/dev/null)"; case "$err" in *"old plugin copy 2.2.1"*) ok ;; *) ko "every later block carries the note (err='$err')" ;; esac
err="$(hook 'git pull' g2 2>&1 >/dev/null)"; rc=$?
[ "$rc" = 2 ] && case "$err" in *"raw \`git pull\` is blocked"*"old plugin copy 2.2.1"*) true ;; *) false ;; esac && ok || ko "blocked command: exit 2 with the note (rc=$rc, err='$err')"
out="$(jq -n '{tool_name:"Bash",session_id:"g1",tool_input:{command:"ls"}}' | bash "$cur/scripts/guard-shell.sh" 2>/dev/null)"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok || ko "after /reload-plugins (current copy, same session): silent (rc=$rc, out='$out')"
out="$(jq -n '{tool_name:"Bash",session_id:"g3",tool_input:{command:"ls"}}' | bash "$cur/scripts/guard-shell.sh" 2>/dev/null)"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && ok || ko "current copy through the guard: silent (rc=$rc, out='$out')"

echo "stale-hook: $pass passed, $fail failed"
[ "$fail" = 0 ]
