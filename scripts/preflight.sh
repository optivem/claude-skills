#!/usr/bin/env bash
# Environment pre-flight for an unattended run (implement-issues): finds what would stop the run after the user has left.
# Read-only. Prints one line per finding: `ok <check>: ...`, `warn <check>: ...` (the run continues without it)
# or `fail <check>: ...` (the run can't work).
#
# Usage: preflight.sh [--workspace] [clone-dir...]
#   clone-dir    the repos to check (default: the current directory's repo)
#   --workspace  check every repo in `workspace.sh --code-workspace`, and list folders named there with no clone
#
# Checks: settings files (`config.sh --validate` on ~/.claude/optivem.json and each <repo>/.claude/optivem.json),
# gh login and token scopes (REST), push access per repo, board reachability (`board.sh find`: exit 3/4/5),
# the commit/sync allow rules (<repo>/.claude/settings*.json or ~/.claude/settings.json), the `parked` label per repo,
# the `strategyRepo` setting (reachable, issues on: the tracking issue goes there), missing clones, and whether the
# installed plugin (`claude plugin list`, else this copy) is older than the version on main (`version.sh`).
#
# Exit codes: 0 no `fail` line, 1 at least one `fail` line (invalid settings, gh not logged in, no repo access),
# 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() { sed -n '5,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

ws=false dirs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --workspace) ws=true; shift ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) dirs+=("$1"); shift ;;
  esac
done

failed=0
ok() { echo "ok $*"; }
warn() { echo "warn $*"; }
fail() { echo "fail $*"; failed=1; }

if $ws; then
  [ ${#dirs[@]} -eq 0 ] || usage
  list="$(bash "$here/workspace.sh" --code-workspace 2>/dev/null)" || { fail "workspace: workspace.sh failed; run it to see why"; list=; }
  while read -r _ d; do [ -n "$d" ] && dirs+=("$d"); done <<<"$list"
  while IFS= read -r m; do
    [ -n "$m" ] && warn "clone: $m is named in the .code-workspace file but is not a git clone; clone it or remove it there"
  done < <(bash "$here/workspace.sh" --missing 2>/dev/null)
fi
[ ${#dirs[@]} -gt 0 ] || dirs=(.)

for t in gh jq git; do command -v "$t" >/dev/null 2>&1 || fail "tool: $t is not installed"; done

# Settings files.
check_settings() {
  local f="$1" out
  [ -f "$f" ] || return 0
  if out="$(bash "$here/config.sh" --validate "$f" 2>&1)"; then ok "settings: $f"
  else fail "settings: $(tr '\n' ' ' <<<"$out")(fix it, or run /optivem:setup)"; fi
}
check_settings "$HOME/.claude/optivem.json"

# gh login and scopes.
gh_ok=false
if hdr="$(gh api -i user 2>/dev/null)"; then
  gh_ok=true
  login="$(sed -n 's/^{.*"login":"\([^"]*\)".*/\1/p' <<<"$hdr" | head -1)"
  scopes="$(grep -i '^x-oauth-scopes:' <<<"$hdr" | cut -d: -f2- | tr -d '\r' | sed 's/^ *//')"
  ok "gh: logged in${login:+ as $login}"
  if [ -n "$scopes" ]; then
    grep -qE '(^|, )repo(,|$)' <<<"$scopes" || warn "gh scopes: no 'repo' scope ($scopes); run gh auth refresh -s repo"
    grep -qE '(^|, )(read:)?project(,|$)' <<<"$scopes" \
      || warn "gh scopes: no 'project' scope ($scopes); board steps fail; run gh auth refresh -s project"
  fi
else
  fail "gh: gh api user failed; run gh auth login"
fi

rules=('Bash(bash */scripts/commit.sh*)' 'Bash(bash */scripts/sync.sh*)')
has_rules() { # <settings file>: both allow rules present
  [ -f "$1" ] && jq -e --argjson r "$(printf '%s\n' "${rules[@]}" | jq -R . | jq -s .)" \
    '(.permissions.allow // []) as $a | all($r[]; . as $x | $a | index($x))' "$1" >/dev/null 2>&1
}
checked="" own=false
plugin_slug="$(jq -r '.repository // empty' "$here/../.claude-plugin/plugin.json" 2>/dev/null | tr -d '\r' \
  | sed -nE 's#^https://github\.com/([^/]+/[^/.]+)(\.git)?/?$#\1#p')"
user_rules=false; has_rules "$HOME/.claude/settings.json" && user_rules=true

for d in "${dirs[@]}"; do
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { fail "clone: $d is not a git clone"; continue; }
  url="$(git -C "$top" remote get-url origin 2>/dev/null || true)"
  slug="$(sed -nE 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\2#p' <<<"${url%.git}")"
  name="${slug:-$top}"
  [ -z "$slug" ] || [ "$slug" != "$plugin_slug" ] || own=true
  check_settings "$top/.claude/optivem.json"

  if $gh_ok && [ -n "$slug" ]; then
    if push="$(gh api "repos/$slug" --jq '.permissions.push // false' 2>/dev/null)"; then
      [ "$push" = true ] && ok "repo $name: push access" || warn "repo $name: no push access; commits will be refused"
    else
      fail "repo $name: gh api repos/$slug failed (no access, or not attached to this session)"
    fi
  fi

  if $gh_ok && [ -n "$slug" ]; then
    if gh api "repos/$slug/labels/parked" >/dev/null 2>&1; then ok "label $name: parked"
    else warn "label $name: no 'parked' label; parked tickets are only unassigned and commented (create it: gh api repos/$slug/labels -f name=parked)"; fi
  fi

  strat="$(bash "$here/config.sh" --get strategyRepo "$top" 2>/dev/null || true)"
  if [ -z "$strat" ]; then
    ok "tracking $name: strategyRepo is null, so no tracking issue"
  elif [[ " $checked " != *" $strat "* ]] && $gh_ok; then
    checked="$checked $strat"
    if has="$(gh api "repos/$strat" --jq '.has_issues' 2>/dev/null)"; then
      [ "$has" = true ] && ok "tracking: strategyRepo $strat takes issues" \
        || warn "tracking: strategyRepo $strat has issues turned off; no tracking issue (turn issues on, or fix strategyRepo)"
    else
      warn "tracking: strategyRepo $strat can't be read (no access, or not attached to this session); no tracking issue (fix strategyRepo, or /optivem:setup)"
    fi
  fi

  bash "$here/board.sh" -C "$top" find >/dev/null 2>&1; rc=$?
  case "$rc" in
    0) ok "board $name: reachable" ;;
    3) ok "board $name: opted out (repoBoard: none)" ;;
    4) warn "board $name: no open board; board steps are skipped (create one with /optivem:setup)" ;;
    5) warn "board $name: can't be reached from this session (GraphQL blocked or repo not attached); board steps are skipped" ;;
    *) warn "board $name: board.sh find failed (exit $rc); run it to see why" ;;
  esac

  if $user_rules || has_rules "$top/.claude/settings.json" || has_rules "$top/.claude/settings.local.json"; then
    ok "allow rules $name: commit.sh and sync.sh"
  else
    warn "allow rules $name: commit.sh/sync.sh not allowed; auto mode may refuse commits (README: Allow the commit and sync scripts; /optivem:setup adds them)"
  fi
done

# Plugin version: an older installed copy runs outdated skills without any sign of it.
if v="$(bash "$here/version.sh" 2>&1)"; then
  latest="$(sed -n 's/^latest=//p' <<<"$v")"
  inst="$(claude plugin list --json 2>/dev/null | tr -d '\r' | jq -r '[.[] | select(.id == "optivem@claude-skills") | .version][0] // empty' 2>/dev/null || true)"
  [ -n "$inst" ] || inst="$(sed -n 's/^installed=//p' <<<"$v")"
  if [ "$inst" = "$latest" ] || [ "$(printf '%s\n' "$inst" "$latest" | sort -V | tail -1)" = "$inst" ]; then
    ok "plugin: $inst installed, $latest on main"
  else
    msg="plugin: installed $inst is older than $latest on main, so this run would follow outdated skills; update with /optivem:setup --update, then /reload-plugins (cloud session: claude plugin update optivem@claude-skills, then a new session)"
    $own && msg="$msg; this is the plugin's own repo: for this run, follow the clone's skills/ and agents/ files, not the installed copy"
    warn "$msg"
  fi
else
  warn "plugin: could not compare the installed version with main ($(tail -1 <<<"$v"))"
fi

exit "$failed"
