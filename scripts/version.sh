#!/usr/bin/env bash
# Show the installed optivem plugin version and the latest version on main, or update the plugin.
# The installed version is this copy's .claude-plugin/plugin.json (the plugin cache, when run as a skill).
# The latest version is the same file at the current commit of main in the manifest's `repository` (read by SHA, so a CDN-cached copy is never used).
# Usage: version.sh           print installed=<v>, latest=<v>, status=up-to-date|update-available
#        version.sh update    update the plugin, print old=<v>, running=<v> (only when the copy this session runs is
#                             not <old>), installed=<v>, path=<install path>, new_settings=<keys>
#                             (if any), `drift <kind> <repo>: <what>` lines (read-only setup drift check of the new copy over
#                             the repos in scope; none when nothing is needed, optivem/claude-skills#582) and a `gh-optivem: ...` line (gh-optivem installed or upgraded, see below); then
#                             run /reload-plugins, or follow <install path>'s skill files in this session
#                             When the new version changes a working rule (working_rule_files below), one
#                             `working rules changed: <rules>; run /optivem:setup ...` line, or `working rules: unknown ...`
#                             when the two versions could not be compared; it reads no CLAUDE.md (optivem/claude-skills#999)
#        version.sh rules [<file>...]   the working rules as `<hash>\t<file>\t<rule>` lines: the plugin's own, or the rules
#                             in the given files (e.g. a CLAUDE.md), for /optivem:setup's comparison. A rule is a heading,
#                             list item or bold lead with the text under it; the hash ignores spacing and line endings
#        version.sh gh-optivem   install gh-optivem (`gh optivem`) when missing, upgrade it when stale; prints one
#                             `gh-optivem: installed <v> | <old> → <new> | up to date (<v>) | warning: ...` line; exits 0
#                             (the --check --hook form does this too, at most once an hour, unless pluginAutoUpdate is false)
#        version.sh gh-optivem --check   read-only: gh_optivem=<v|none>, gh_optivem_latest=<v> and
#                             gh_optivem_status=missing|dev|stale|current|unknown, plus gh_optivem_path=<linked clone|unknown> for a
#                             local dev link (also part of the plain version.sh output)
#        version.sh --check   cheap stale check for the SessionStart hook and each skill's first step: one curl (3s) of
#                             plugin.json on main, cached in ${TMPDIR:-/tmp}/optivem-version-<installed> for 5 minutes
#                             (short, so a release made during a session is seen by the next skill run, optivem/claude-skills#157);
#                             prints one line only when the loaded copy is older than the installed one or than main:
#                             `⚠ Warning: optivem plugin <loaded> is loaded; a newer version is out, the latest is <v> on
#                             main. ...` with the command to run when convenient, exit 0: the skill goes on with the loaded
#                             copy (optivem/claude-skills#916, replacing the stop of #639); yellow on a terminal only.
#                             A script-started run (OPTIVEM_RUN=script) keeps the stop:
#                             `optivem plugin <loaded> is loaded (<installed> installed): a newer version is out, the latest
#                             is <v> on main. Run /reload-plugins, then run this command again.` (or `Run /optivem:update, then
#                             /reload-plugins` when the latest is not installed yet: the one command that fixes it, #701) and
#                             exits 3, so a cycle that changes things ends on it (optivem/claude-skills#639); when the git clone
#                             of the current directory is this plugin's repo at the latest version (this session's own release)
#                             the line is a warning, exit 0 (#701);
#                             with pluginAutoUpdate false and nothing newer installed (a pinned version) the line is a
#                             warning, exit 0. Silent, exit 0, when current or offline (never a stop).
#                             --check --hook prints it as SessionStart hook JSON (user + model), always exit 0.
#        version.sh --check --command "<text>"   the same, and a script-started run's stop line ends with the stopped command, ready to paste
#                             (`then run: `<text>``); a text over 200 characters or with a newline is saved to
#                             ${CLAUDE_SCRATCHPAD:-$TMPDIR}/optivem-stopped-command.txt and the line names that file (#729)
#        version.sh --check --status   the same cached answer as installed=<v>, latest=<v> (empty when offline) and
#                             status=up-to-date|update-available|unknown, for preflight.sh (optivem/claude-skills#133)
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"
manifest="$here/../.claude-plugin/plugin.json"

usage() { echo "Usage: version.sh [update | rules [<file>...] | gh-optivem [--check] | --check [--hook | --status]]" >&2; exit 2; }

# jq on Windows ends lines with CRLF; strip the CR so values compare and build URLs cleanly.
jqr() { jq -er "$@" | tr -d '\r'; }

check() {
  local installed repo slug sha raw url latest
  installed="$(jqr '.version' "$manifest")" || { echo "optivem: no version in $manifest" >&2; exit 1; }
  repo="$(jqr '.repository' "$manifest")" || { echo "optivem: no repository in $manifest" >&2; exit 1; }
  slug="$(printf '%s' "$repo" | sed -nE 's#^https://github\.com/([^/]+/[^/.]+)(\.git)?/?$#\1#p')"
  [ -n "$slug" ] || { echo "optivem: repository '$repo' in $manifest is not a github.com URL; cannot find the latest version" >&2; exit 1; }
  # raw.githubusercontent.com caches a branch URL for minutes after a push, so read main's current
  # commit first (ls-remote is not cached) and fetch the manifest at that commit.
  sha="$(GIT_TERMINAL_PROMPT=0 git ls-remote "https://github.com/$slug.git" refs/heads/main | cut -f1)" \
    || { echo "optivem: 'git ls-remote https://github.com/$slug.git' failed (check your network connection, or that the repository is public)" >&2; exit 1; }
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "optivem: no main branch found in https://github.com/$slug.git; cannot find the latest version" >&2; exit 1; }
  url="https://raw.githubusercontent.com/$slug/$sha/.claude-plugin/plugin.json"
  raw="$(curl -fsSL "$url")" || { echo "optivem: could not fetch $url (check your network connection, or that the repository is public)" >&2; exit 1; }
  latest="$(printf '%s' "$raw" | jqr '.version')" || { echo "optivem: no version in $url (the manifest on main may be malformed)" >&2; exit 1; }
  echo "installed=$installed"
  # A newer install on disk than this copy: updated, but this session still runs this copy until /reload-plugins.
  on_disk="$(registry_version)"
  [ -n "$on_disk" ] && [ "$on_disk" != "$installed" ] && echo "on_disk=$on_disk"
  echo "latest=$latest"
  if [ "$installed" = "$latest" ]; then echo "status=up-to-date"; else echo "status=update-available"; fi
  gh_optivem_versions
}

# gh-optivem's installed version (`none` when it is not installed) and its latest release tag, read-only, for
# /optivem:version (optivem/claude-skills#507). Either is empty when gh is missing or the read fails: never an error.
gh_optivem_versions() {
  local inst="" latest="" dev_path=""
  if command -v gh >/dev/null 2>&1; then
    inst="$(gh extension list 2>/dev/null | tr -d '\r' | awk -F'\t' '$2 == "optivem/gh-optivem" {print $3}')" || inst=""
    [ -n "$inst" ] || { gh extension list >/dev/null 2>&1 && inst=none; }
    # A local dev link (`gh extension install .` from a clone) lists no optivem/gh-optivem repo: dev, not missing.
    if [ "$inst" = none ] && dev_path="$(gh_optivem_dev)"; then inst=dev; fi
    latest="$(OPTIVEM_GH_WAIT=0 gh_t api repos/optivem/gh-optivem/releases/latest --jq .tag_name 2>/dev/null | tr -d '\r')" || latest=""
  fi
  echo "gh_optivem=$inst"
  echo "gh_optivem_latest=$latest"
  # missing | stale (older than the latest release) | current | unknown (gh missing or a read failed), for
  # /optivem:setup's prerequisites (optivem/claude-skills#449).
  local st=unknown
  if [ "$inst" = dev ]; then st=dev; echo "gh_optivem_path=${dev_path:-unknown}"
  elif [ "$inst" = none ]; then st=missing
  elif [ -n "$inst" ] && [ -n "$latest" ]; then
    if [ "${inst#v}" = "${latest#v}" ] || [ "$(printf '%s
%s
' "${inst#v}" "${latest#v}" | sort -V | tail -n1)" = "${inst#v}" ]; then st=current
    else st=stale; fi
  fi
  echo "gh_optivem_status=$st"
}

# gh's extensions folder, as gh resolves its data dir: GH_DATA_DIR, XDG_DATA_HOME/gh, %LOCALAPPDATA%/GitHub CLI on
# Windows, else ~/.local/share/gh.
gh_extensions_dir() {
  local d
  if [ -n "${GH_DATA_DIR:-}" ]; then d="$GH_DATA_DIR"
  elif [ -n "${XDG_DATA_HOME:-}" ]; then d="$XDG_DATA_HOME/gh"
  elif [ -n "${LOCALAPPDATA:-}" ] && [ -d "$(printf '%s' "$LOCALAPPDATA" | tr '\\' '/')/GitHub CLI" ]; then d="$(printf '%s' "$LOCALAPPDATA" | tr '\\' '/')/GitHub CLI"
  else d="$HOME/.local/share/gh"; fi
  printf '%s/extensions' "$d"
}

# A gh-optivem installed as a local dev link (`gh extension install .` from a clone, optivem/claude-skills#611): the
# extension entry is a symlink, or on Windows a link file holding the clone's path, not a release install's folder; or,
# with no such entry found, `gh optivem --version` prints `dev-<sha>`. Prints the linked path (`unknown` when only the
# version says dev) and exits 0; exits 1 when it is not a dev install.
gh_optivem_dev() {
  local e target=""
  e="$(gh_extensions_dir)/gh-optivem"
  if [ -L "$e" ]; then target="$(readlink "$e" 2>/dev/null)" || target=""
  elif [ -f "$e" ]; then target="$(head -n1 "$e" 2>/dev/null | tr -d '\r' | tr '\\' '/')"
  fi
  if [ -n "$target" ] && [ -d "$target" ]; then printf '%s\n' "$target"; return 0; fi
  if gh optivem --version 2>/dev/null | tr -d '\r' | grep -q 'dev-'; then echo unknown; return 0; fi
  return 1
}

# The installed version: this copy's manifest when it is the plugin cache; run from a clone (the plugin's own
# repo), the version Claude Code actually loaded, from installed_plugins.json, so a stale install isn't hidden
# behind the clone's newer manifest (optivem/claude-skills#133).
registry_version() {
  jq -r '.plugins["optivem@claude-skills"][0].version // empty' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/installed_plugins.json" 2>/dev/null | tr -d '\r' || true
}
installed_version() {
  local v
  case "$here" in
    */plugins/cache/*) ;;
    *) v="$(registry_version)"
       [ -n "$v" ] && { echo "$v"; return 0; } ;;
  esac
  jqr '.version' "$manifest" 2>/dev/null
}

# Allow rules a new release needs (optivem/claude-skills#256): `preflight.sh --allow-rules` (of the copy in <scripts dir>)
# lists the rules no settings file has yet. Prints one sentence when some are missing, one when the check itself failed,
# nothing when all are there or the session is not in a git clone (no repo, no commit/sync/close rules to need). It only
# says so: writing to settings.json is /optivem:setup's job, after the user's yes. Bounded to 20 s so the hook stays fast.
rules_note() { # <scripts dir> <version>
  local out rc=0 n
  git rev-parse --show-toplevel >/dev/null 2>&1 || return 0
  if command -v timeout >/dev/null 2>&1; then out="$(timeout 20 bash "$1/preflight.sh" --allow-rules 2>&1)" || rc=$?
  else out="$(bash "$1/preflight.sh" --allow-rules 2>&1)" || rc=$?; fi
  out="$(printf '%s\n' "$out" | tr -d '\r')"
  if [ "$rc" -ne 0 ]; then
    printf 'could not check for new allow rules (preflight.sh --allow-rules failed with exit %s: %s); run `/optivem:setup allow-rules` to check.' "$rc" "$(printf '%s' "$out" | tail -n1)"
  elif [ -n "$out" ]; then
    n="$(printf '%s\n' "$out" | grep -c .)"
    printf '%s needs %s new allow rule%s (%s): run `/optivem:setup allow-rules`.' "$2" "$n" "$([ "$n" -gt 1 ] && echo s)" "$(printf '%s' "$out" | paste -sd, - | sed 's/,/, /g')"
  fi
}

# Cheap check: never fails, never slows a session start by more than ~3s, at most one fetch per 5 minutes
# (a 60-minute cache hid a release made during the session from every later check, optivem/claude-skills#157).
# The hook form also updates a stale plugin itself, on a computer as in a cloud session (optivem/claude-skills#167;
# a cloud environment's setup script runs only when a container is built fresh, so a reused container would keep an
# old install for good, optivem/claude-skills#124), and prints one line with the old, new and latest versions. The
# session that ran the hook still has the old commands loaded, so the message points Claude at the new copy's skill
# files; the next session loads the new version. A failed update says to update by hand (/reload-plugins after it).
# The pluginAutoUpdate setting false pins the installed version: the hook then only warns.
# The stop line's ending (optivem/claude-skills#729): "run this command again." becomes the stopped command itself, ready to
# paste (--command "<text>"); a long or multi-line one is saved to a file and the line names the file.
stopped_cmd=""
again() {
  local t="$1" c="$stopped_cmd" f
  [ -n "$c" ] || { printf '%s' "$t"; return 0; }
  if [ "${#c}" -le 200 ] && [[ "$c" != *$'\n'* ]]; then c="\`$c\`"
  else
    f="${CLAUDE_SCRATCHPAD:-${TMPDIR:-/tmp}}/optivem-stopped-command.txt"
    printf '%s\n' "$stopped_cmd" > "$f" 2>/dev/null || true
    c="the command saved in $f (paste its content)"
  fi
  printf '%s' "${t%run this command again.}run: $c"
}

# Whether version <a> is newer than version <b>.
newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" = "$1" ]; }

# The one warning line of an interactive session (optivem/claude-skills#916); colour only on a terminal, never in a pipe.
warn_line() {
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then printf '\033[33m⚠ Warning: %s\033[0m\n' "$1"
  else printf '⚠ Warning: %s\n' "$1"; fi
}

# The skills' first step in an interactive session: warn, exit 0, the skill goes on with the loaded copy
# (optivem/claude-skills#916, replacing the stop of #639). <latest> is empty when offline.
warn_stale() { # <loaded> <latest>
  local loaded="$1" latest="$2" disk what fix pin=""
  disk="$(registry_version)"; [ -n "$disk" ] && newer "$disk" "$loaded" || disk=""
  if [ -n "$latest" ] && newer "$latest" "$loaded"; then what="a newer version is out, the latest is $latest on main"
  elif [ -n "$disk" ]; then what="a newer copy, $disk, is installed"; latest="$disk"
  else return 0; fi
  if [ -n "$disk" ] && ! newer "$latest" "$disk"; then fix="/reload-plugins"
  else
    fix="/optivem:update, then /reload-plugins"
    [ -n "$disk" ] || [ "$(bash "$here/config.sh" --get pluginAutoUpdate 2>/dev/null | tr -d '\r')" != false ] \
      || pin=" (the pluginAutoUpdate setting is false: the installed version is pinned)"
  fi
  [ "${CLAUDE_CODE_REMOTE:-}" = true ] && fix="claude plugin update optivem@claude-skills, then start a new session"
  warn_line "optivem plugin $loaded is loaded; $what. Going on with $loaded; when convenient, run $fix$pin."
}

quick_check() {
  local hook="${1:-}" installed slug cache latest="" line out path note="" gh_note=""
  installed="$(installed_version)" || return 0
  [ -n "$installed" ] || return 0
  slug="$(jqr '.repository' "$manifest" 2>/dev/null | sed -nE 's#^https://github\.com/([^/]+/[^/.]+)(\.git)?/?$#\1#p')" || return 0
  [ -n "$slug" ] || return 0
  cache="${TMPDIR:-/tmp}/optivem-version-$installed"
  if [ -f "$cache" ] && [ -n "$(find "$cache" -mmin -5 2>/dev/null)" ]; then
    latest="$(cat "$cache")"
  else
    latest="$(curl -fsSL -m 3 "https://raw.githubusercontent.com/$slug/main/.claude-plugin/plugin.json" 2>/dev/null | jq -r '.version // empty' 2>/dev/null | tr -d '\r')" || latest=""
    printf '%s' "$latest" > "$cache" 2>/dev/null || true   # empty = offline, also cached so an offline session isn't slowed again
  fi
  # raw.githubusercontent.com serves main a few minutes late after a push; the marketplace clone the user-level hook
  # has just refreshed (git) is current, so its manifest counts as a newer answer.
  case "$here" in
    */plugins/marketplaces/*)
      local mv; mv="$(jqr '.version' "$manifest" 2>/dev/null)" || mv=""
      if [ -n "$mv" ] && [ -n "$latest" ] && { [ "$(printf '%s\n%s\n' "$latest" "$mv" | sort -V | tail -n1)" = "$mv" ]; }; then latest="$mv"; fi ;;
  esac
  if [ "$hook" = "--status" ]; then
    echo "installed=$installed"; echo "latest=$latest"
    if [ -z "$latest" ]; then echo "status=unknown"
    elif [ "$latest" = "$installed" ] || [ "$(printf '%s\n%s\n' "$installed" "$latest" | sort -V | head -n1)" != "$installed" ]; then echo "status=up-to-date"
    else echo "status=update-available"; fi
    return 0
  fi
  if [ -z "$hook" ] && [ "${OPTIVEM_RUN:-}" != script ]; then warn_stale "$installed" "$latest"; return 0; fi
  # Run from the marketplace clone in a cloud session, the hook is the user-level one from self-update-hook.sh: it always
  # says the version, so every cloud session shows it at start; the plugin's own hook (from the cache) and any hook on
  # a computer (CLAUDE_CODE_REMOTE not true) stay silent when current (optivem/claude-skills#177).
  if [ -z "$latest" ] || [ "$latest" = "$installed" ] || [ "$(printf '%s\n%s\n' "$installed" "$latest" | sort -V | head -n1)" != "$installed" ]; then
    # A newer copy installed but not loaded is stale whatever main says (offline too): a script-started run stops (optivem/claude-skills#639).
    if [ -z "$hook" ]; then
      local d; d="$(registry_version)"
      if [ -n "$d" ] && [ "$d" != "$installed" ] && [ "$(printf '%s\n%s\n' "$installed" "$d" | sort -V | tail -n1)" = "$d" ]; then
        local fix="Run /reload-plugins"
        if [ -n "$latest" ] && [ "$(printf '%s\n%s\n' "$d" "$latest" | sort -V | tail -n1)" != "$d" ]; then fix="Run /optivem:update, then /reload-plugins"; fi
        echo "optivem plugin $installed is loaded ($d installed): a newer copy is installed. $(again "$fix, then run this command again.")"
        exit 3
      fi
    fi
    if [ "$hook" = "--hook" ]; then
      note="$(rules_note "$here" "$installed")"
      gh_note="$(gh_optivem_hook)"; [ -z "$gh_note" ] || note="${note:+$note }$gh_note"
    fi
    case "$hook:$here:${CLAUDE_CODE_REMOTE:-}" in
      --hook:*/plugins/marketplaces/*:true)
        if [ -n "$latest" ]; then line="optivem plugin $installed: the latest version (main is $latest)."; else line="optivem plugin $installed: could not check main for a newer version (offline)."; fi
        jq -cn --arg m "$line${note:+ $note}" '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $m}}' ;;
      --hook:*)
        # A note shows only when something is missing, so a current, fully set up session stays silent.
        [ -z "$note" ] || jq -cn --arg m "optivem plugin $installed: $note" '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $m}}' ;;
    esac
    return 0
  fi
  # The hint names this session's own way only: a cloud session needs a new session only because the plugin changed
  # (optivem/claude-skills#189); setup is never part of it there.
  local how="Update: /optivem:update, then /reload-plugins."
  [ "${CLAUDE_CODE_REMOTE:-}" = true ] && how="Update: claude plugin update optivem@claude-skills, then a new session (it loads the new version)."
  # A script-started run's first step (optivem/claude-skills#639): the loaded copy is older than the installed one or than main, so a
  # skill that changes things stops (exit 3) until the user reloads. A pinned version (pluginAutoUpdate false) with
  # nothing newer installed only warns (exit 0).
  if [ "$hook" != "--hook" ]; then
    local disk; disk="$(registry_version)"; [ -n "$disk" ] || disk="$installed"
    if [ "$disk" = "$installed" ] || [ "$(printf '%s\n%s\n' "$installed" "$disk" | sort -V | tail -n1)" != "$disk" ]; then disk="$installed"
      if [ "$(bash "$here/config.sh" --get pluginAutoUpdate 2>/dev/null | tr -d '\r')" = false ]; then
        echo "optivem plugin $installed: a newer version is out, the latest is $latest on main. $how Not a stop: the pluginAutoUpdate setting is false (pins the installed version)."
        return 0
      fi
    fi
    # The one command that fixes it (optivem/claude-skills#701): reload alone when the latest is already installed,
    # update then reload when it is not (a reload alone would then load the same old copy).
    if [ "$disk" = "$latest" ]; then how="Run /reload-plugins, then run this command again."
    else how="Run /optivem:update, then /reload-plugins, then run this command again."; fi
    # This session's own release (#701): the working clone is the plugin's repo and its manifest is already main's
    # version, so the loaded copy only lacks what this session released: a warning, never a stop.
    local top cv; top="$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null)" || top=""
    if [ -n "$top" ] && [ -f "$top/.claude-plugin/plugin.json" ] && [ "$top/.claude-plugin/plugin.json" != "$manifest" ]; then
      cv="$(jqr '.version' "$top/.claude-plugin/plugin.json" 2>/dev/null)" || cv=""
      if [ "$cv" = "$latest" ] && [ "$(jqr '.name' "$top/.claude-plugin/plugin.json" 2>/dev/null)" = "$(jqr '.name' "$manifest" 2>/dev/null)" ]; then
        echo "optivem plugin $installed is loaded ($disk installed): $latest, released from this clone, is newer. ${how%, then run this command again.} when you want it. Not a stop: this session made the release."
        return 0
      fi
    fi
    [ "${CLAUDE_CODE_REMOTE:-}" = true ] && how="Update: claude plugin update optivem@claude-skills, then a new session (it loads the new version), then run this command again."
    echo "optivem plugin $installed is loaded ($disk installed): a newer version is out, the latest is $latest on main. $(again "$how")"
    exit 3
  fi
  line="optivem plugin $installed: a newer version is out, the latest is $latest on main. $how"
  if [ "$hook" = "--hook" ] && [ "$(bash "$here/config.sh" --get pluginAutoUpdate 2>/dev/null | tr -d '\r')" = false ]; then
    line="$line Not updated automatically: the pluginAutoUpdate setting is false (pins the installed version)."
  elif [ "$hook" = "--hook" ] && command -v claude >/dev/null 2>&1; then
    # Two hooks may run this at once (the plugin's own and the user-level one from self-update-hook.sh,
    # optivem/claude-skills#158): one updates, the other waits and, finding the install current, stays silent.
    # A portable lock (macOS has no flock, optivem/claude-skills#175), stale after 1 min, waits up to 100 s: the
    # file owner in the lock dir, created with bash's noclobber, not mkdir's exit code, which uutils coreutils
    # (Ubuntu 26.04) also gives when another process created the dir at the same moment (optivem/claude-skills#251).
    local lock="${TMPDIR:-/tmp}/optivem-update.lock.d" waited=0
    until mkdir -p "$lock" 2>/dev/null && (set -C; echo "$$" >"$lock/owner") 2>/dev/null; do
      if [ -n "$(find "$lock" -mmin +1 2>/dev/null)" ]; then rm -rf "$lock"; continue; fi
      sleep 1; waited=$((waited + 1)); [ "$waited" -ge 100 ] && break
    done
    [ "$waited" -lt 100 ] && { trap "rm -rf '$lock'" EXIT; }
    [ "$(registry_version)" = "$latest" ] && return 0
    local drift="" new="" where="on this computer"
    [ "${CLAUDE_CODE_REMOTE:-}" = "true" ] && where="in this container"
    if out="$(update 2>&1)"; then
      new="$(printf '%s\n' "$out" | sed -n 's/^installed=//p')"; path="$(printf '%s\n' "$out" | sed -n 's/^path=//p')"
    fi
    if [ -n "$new" ] && [ "$new" != "$installed" ] && [ -n "$path" ]; then
      line="optivem plugin updated from $installed to $new $where (the latest on main is $latest); this session still has $installed's /optivem commands loaded. For any /optivem:<name> command (also one reported as missing), read and follow $path/skills/*/<name>/SKILL.md instead, with \$S = $path/scripts; a new session loads the new version. Its hooks (the guards) keep running $installed's copy until /reload-plugins or a new session."
      # The new copy's own list of rules: the update may have added a command that needs one.
      [ -f "$path/scripts/preflight.sh" ] && { note="$(rules_note "$path/scripts" "$new")"; [ -z "$note" ] || line="$line $note"; }
      # update() also installed or upgraded gh-optivem: say so unless it was already current.
      gh_note="$(printf '%s\n' "$out" | grep '^gh-optivem: ' | grep -v '^gh-optivem: up to date\|^gh-optivem: dev install' | tail -n1)" || gh_note=""
      [ -z "$gh_note" ] || line="$line $gh_note."
      # A working rule the new version changed (optivem/claude-skills#999).
      note="$(printf '%s\n' "$out" | grep '^working rules' | head -n1)" || note=""
      [ -z "$note" ] || line="$line $note."
      # Unattended: the drift items are only reported, nothing is written (optivem/claude-skills#582).
      drift="$(printf '%s\n' "$out" | grep '^drift ' | sed 's/^drift //' | paste -sd';' - | sed 's/;/; /g')" || drift=""
      [ -z "$drift" ] || line="$line Needs your attention after the update (nothing was changed; /optivem:update or /optivem:setup applies them): $drift."
    else
      out="$(printf '%s\n' "$out" | grep '^optivem:' | tail -n1)"
      line="optivem plugin $installed: a newer version is out, the latest is $latest on main, but the automatic update failed${out:+ ($out)}. $how"
      gh_note="$(gh_optivem_hook)"; [ -z "$gh_note" ] || line="$line $gh_note"
    fi
  fi
  if [ "$hook" = "--hook" ]; then
    jq -cn --arg m "$line" '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $m}}'
  else
    echo "$line"
  fi
}

# The plugin files that hold its working rules: how work is done, which a user's CLAUDE.md can contradict or repeat
# (optivem/claude-skills#999). /optivem:setup compares CLAUDE.md files with these; an update says when one changed.
working_rule_files=(hooks/session-rules.md skills/issues/shared-rules.md skills/issues/implement/schedule.md)

# The rules in one Markdown file, one `<rule>\t<text>` line each: a heading, list item or bold lead starts a rule, the
# lines under it belong to it. The name is the heading, or `<heading>: <bold lead or first words>`.
rules_of() { # <file>
  awk '
    function lead(s) {
      sub(/^[ ]*([-*+]|[0-9]+[.)])[ ]+/, "", s)
      if (s ~ /^\*\*/) { s = substr(s, 3); sub(/\*\*.*/, "", s) }
      else if (match(s, / \(|[:;,]|\. |\.$/)) s = substr(s, 1, RSTART - 1)
      return substr(s, 1, 80)
    }
    function flush() { if (name != "" && text != "") print name "\t" text; name = text = "" }
    { gsub(/\r/, ""); gsub(/\t/, " ") }
    /^[ ]*(```|~~~)/ { fence = !fence }
    !fence && /^#+ / { flush(); head = $0; sub(/^#+ +/, "", head); sub(/ \(.*/, "", head); name = head; next }
    !fence && (/^[ ]*([-*+]|[0-9]+[.)]) / || /^\*\*/) { flush(); name = (head == "" ? "" : head ": ") lead($0) }
    NF { if (name == "") name = lead($0); $1 = $1; text = text (text == "" ? "" : " ") $0 }
    END { flush() }
  ' "$1"
}

# `<hash>\t<file>\t<rule>` per rule; one git call per file hashes them all.
rules() { # [<file>...]
  local f root="" list tmpd names n
  if [ $# -eq 0 ]; then root="$here/../"; set -- "${working_rule_files[@]}"; fi
  tmpd="$(mktemp -d)"; trap "rm -rf '$tmpd'" EXIT
  for f in "$@"; do
    [ -f "$root$f" ] && [ -r "$root$f" ] || { echo "optivem: cannot read the rules file $root$f" >&2; exit 1; }
    list="$(rules_of "$root$f")"
    [ -n "$list" ] || continue
    rm -rf "$tmpd/r"; mkdir "$tmpd/r"
    printf '%s\n' "$list" | awk -F'\t' -v d="$tmpd/r" '{ p = sprintf("%s/%05d", d, NR); printf "%s", $2 > p; close(p) }'
    names="$(printf '%s\n' "$list" | cut -f1)"
    n="$(cd "$tmpd/r" && git hash-object --no-filters -- *)" || { echo "optivem: 'git hash-object' failed for the rules in $f" >&2; exit 1; }
    paste <(printf '%s\n' "$n" | tr -d '\r' | cut -c1-12) <(printf '%s\n' "$names" | F="$f" awk '{ print ENVIRON["F"] "\t" $0 }')
  done
}

# One line when a working rule differs between two installed copies, nothing when none does. A copy that can't be read is
# `unknown`, never "no rule changed". Local files only.
rules_changed() { # <old version> <new version> <new copy's dir>
  local old="$1" new="$2" to="$3" from="" d f why="" a="" b="" names n
  local todo="run /optivem:setup claude-rules to check your CLAUDE.md files against"
  [ "$old" != "$new" ] || return 0
  if [ -n "$old" ]; then
    for d in "$(dirname "$to")/$old" "$here/../../$old" "$here/.."; do
      if [ "$(jqr '.version' "$d/.claude-plugin/plugin.json" 2>/dev/null)" = "$old" ]; then from="$d"; break; fi
    done
  fi
  if [ -z "$old" ]; then why="the old version is not known"
  elif [ -z "$from" ]; then why="the copy of the old version $old was not found"
  elif [ -z "$to" ]; then why="the install path of $new is not known"
  else
    for d in "$from" "$to"; do
      n=0
      for f in "${working_rule_files[@]}"; do
        # A file only one version has: its rules are new or gone. A file that is there but unreadable: unknown.
        [ -e "$d/$f" ] || continue
        names="$(rules_of "$d/$f" 2>/dev/null)" && [ -n "$names" ] || { why="$f of $([ "$d" = "$from" ] && echo "$old" || echo "$new") could not be read"; break 2; }
        n=$((n + 1))
        if [ "$d" = "$from" ]; then a+="$names"$'\n'; else b+="$names"$'\n'; fi
      done
      [ "$n" -gt 0 ] || { why="$([ "$d" = "$from" ] && echo "$old" || echo "$new") has none of the rule files"; break; }
    done
  fi
  if [ -n "$why" ]; then echo "working rules: unknown whether $new changes one ($why); $todo them"; return 0; fi
  # Changed, new and dropped rules alike, each named once.
  names="$(LC_ALL=C comm -3 <(printf '%s' "$a" | LC_ALL=C sort -u) <(printf '%s' "$b" | LC_ALL=C sort -u) | sed 's/^\t//' | cut -f1 | LC_ALL=C sort -u)"
  [ -n "$names" ] || return 0
  n="$(printf '%s\n' "$names" | grep -c .)"
  echo "working rules changed: $(printf '%s\n' "$names" | sed -n '1,5p' | paste -sd'|' - | sed 's/|/ | /g')$([ "$n" -le 5 ] || echo " and $((n - 5)) more"); $todo $([ "$n" -eq 1 ] && echo it || echo them)"
}

# gh-optivem, the gh extension the skills call as `gh optivem`, kept current with the plugin (optivem/claude-skills#501):
# installed when missing, upgraded when stale. Prints one `gh-optivem: ...` line; a failure is a warning line, never an
# exit code, so it never stops a plugin update. Stamps the time, so the session-start hook skips it for an hour after.
gh_optivem() {
  local list out ver
  : > "${TMPDIR:-/tmp}/optivem-gh-optivem-checked" 2>/dev/null || true
  command -v gh >/dev/null 2>&1 || { echo "gh-optivem: warning: gh is not installed, so gh-optivem was not installed or upgraded"; return 0; }
  list="$(gh extension list 2>&1 | tr -d '\r')" || { echo "gh-optivem: warning: 'gh extension list' failed: $(printf '%s' "$list" | tail -n1)"; return 0; }
  if ! printf '%s\n' "$list" | grep -q 'optivem/gh-optivem'; then
    # A local dev link already provides `gh optivem`: a release install would fail over it (optivem/claude-skills#611).
    local dev; if dev="$(gh_optivem_dev)"; then
      echo "gh-optivem: dev install linked to $dev, not installed or upgraded from releases (to switch: gh extension remove optivem && gh extension install optivem/gh-optivem)"
      return 0
    fi
    out="$(OPTIVEM_GH_WAIT=0 OPTIVEM_GH_TIMEOUT=0 gh_t extension install optivem/gh-optivem 2>&1 | tr -d '\r')" \
      || { echo "gh-optivem: warning: 'gh extension install optivem/gh-optivem' failed: $(printf '%s' "$out" | tail -n1)"; return 0; }
    ver="$(gh extension list 2>/dev/null | tr -d '\r' | awk -F'\t' '$2 == "optivem/gh-optivem" {print $3}')" || ver=""
    echo "gh-optivem: installed ${ver:-(version unknown)}"
    return 0
  fi
  out="$(OPTIVEM_GH_WAIT=0 OPTIVEM_GH_TIMEOUT=0 gh_t extension upgrade optivem 2>&1 | tr -d '\r')" \
    || { echo "gh-optivem: warning: 'gh extension upgrade optivem' failed: $(printf '%s' "$out" | tail -n1)"; return 0; }
  if [[ "$out" =~ upgraded\ from\ ([^ ]+)\ to\ ([^ ]+) ]]; then
    echo "gh-optivem: ${BASH_REMATCH[1]} → ${BASH_REMATCH[2]}"
  else
    ver="$(printf '%s\n' "$list" | awk -F'\t' '$2 == "optivem/gh-optivem" {print $3}')"
    echo "gh-optivem: up to date${ver:+ ($ver)}"
  fi
}

# The session-start form of gh_optivem: at most once an hour, not when pluginAutoUpdate is false, and silent when
# gh-optivem was already current, so a current session start stays quiet. Prints the line ending in a period, ready to
# append to the hook message.
gh_optivem_hook() {
  local stamp="${TMPDIR:-/tmp}/optivem-gh-optivem-checked" line
  [ "$(bash "$here/config.sh" --get pluginAutoUpdate 2>/dev/null | tr -d '\r')" = false ] && return 0
  [ -f "$stamp" ] && [ -n "$(find "$stamp" -mmin -60 2>/dev/null)" ] && return 0
  line="$(gh_optivem)"
  case "$line" in "gh-optivem: up to date"*|"gh-optivem: dev install"*) ;; *) printf '%s.' "$line" ;; esac
}

# `claude plugin update` is the step that bumps the installed plugin: it refreshes the marketplace clone,
# then installs the plugin if the marketplace's version is newer. `claude plugin marketplace update` alone only
# refreshes the catalog and leaves the installed version as it was.
# Prints old=<v>, installed=<v> (from `claude plugin list`), and new_settings=<keys> when the new
# config/defaults.json has keys this copy's doesn't.
update() {
  local id="optivem@claude-skills" out old new list path added
  claude plugin marketplace update claude-skills >/dev/null || { echo "optivem: 'claude plugin marketplace update claude-skills' failed" >&2; exit 1; }
  out="$(claude plugin update "$id" --json | tr -d '\r')" || { echo "optivem: 'claude plugin update $id' failed: $out" >&2; exit 1; }
  old="$(printf '%s' "$out" | jq -r '.oldVersion // empty')"
  list="$(claude plugin list --json | tr -d '\r')" || { echo "optivem: 'claude plugin list --json' failed" >&2; exit 1; }
  new="$(printf '%s' "$list" | jq -er --arg id "$id" '.[] | select(.id == $id) | .version')" || { echo "optivem: $id is not in 'claude plugin list'" >&2; exit 1; }
  path="$(printf '%s' "$list" | jq -r --arg id "$id" '.[] | select(.id == $id) | .installPath' | tr '\\' '/')"
  echo "old=${old:-unknown}"
  # The copy this session runs, when it is not the one the update started from (a newer copy was already installed
  # but not loaded, optivem/claude-skills#476): the session stays on it until /reload-plugins.
  local running; running="$(jqr '.version' "$manifest" 2>/dev/null)" || running=""
  case "$here" in */plugins/cache/*) [ -n "$running" ] && [ "$running" != "${old:-}" ] && echo "running=$running" ;; esac
  echo "installed=$new"
  [ -n "$path" ] && echo "path=$path"
  settings_keys() { jq -r '[paths(type != "object" and type != "array") | map(tostring) | join(".")] | .[]' "$1" | tr -d '\r' | sort; }
  if [ -f "$here/../config/defaults.json" ] && [ -f "$path/config/defaults.json" ]; then
    added="$(comm -13 <(settings_keys "$here/../config/defaults.json") <(settings_keys "$path/config/defaults.json") | paste -sd, -)"
    [ -n "$added" ] && echo "new_settings=$added"
  fi
  rules_changed "$old" "$new" "$path"
  # The read-only setup drift check of the new copy over the repos in scope (optivem/claude-skills#582): one
  # `drift <kind> <repo>: <what>` line per step the new version needs; nothing printed when none. Writes nothing.
  [ -f "$path/scripts/preflight.sh" ] && bash "$path/scripts/preflight.sh" --drift --scope 2>/dev/null | tr -d '\r' | grep '^drift ' || true
  gh_optivem
  echo "Run /reload-plugins to load the new version."
}

case "$#:${1:-}" in
  0:) check ;;
  1:update) update ;;
  *:rules) shift; rules "$@" ;;
  1:gh-optivem) gh_optivem ;;
  2:gh-optivem) [ "$2" = --check ] || usage; gh_optivem_versions ;;
  1:--check) quick_check ;;
  2:--check) case "$2" in --hook) export OPTIVEM_GH_WAIT=0; quick_check "$2" ;; --status) quick_check "$2" ;; *) usage ;; esac ;;
  3:--check) [ "$2" = --command ] || usage; stopped_cmd="$3"; quick_check ;;
  *) usage ;;
esac
