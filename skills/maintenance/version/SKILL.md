---
name: version
description: Print the optivem plugin version this session runs, the version on main, whether an update is waiting, and the installed and latest gh-optivem.
disable-model-invocation: true
---

Print the plugin version. Read-only: never update, never ask.

Run `S="${CLAUDE_SKILL_DIR}/../../../scripts"; bash "$S/version.sh"`. It prints `installed=<v>` (the copy this session loaded), `on_disk=<v>` only when a newer install is already on disk, `latest=<v>` (main) and `status=up-to-date|update-available`, then `gh_optivem=<v|none>` (the installed gh-optivem, the `gh optivem` extension; empty when gh can't be read) and `gh_optivem_latest=<tag>` (its latest release; empty when unknown). If it fails (offline), read `version` from `${CLAUDE_SKILL_DIR}/../../../.claude-plugin/plugin.json` and say main couldn't be checked.

Reply with the plugin line, then the gh-optivem line, nothing else. The plugin line:

- Up to date: `optivem <installed>: the latest version (main is <latest>).`
- `on_disk` set: `optivem <installed> is loaded; <on_disk> is installed - run /reload-plugins (cloud session: start a new session).`
- Update available: `optivem <installed>: a newer version is out, the latest is <latest> on main - /optivem:update, then /reload-plugins (cloud session: a new session updates it).`

The gh-optivem line:

- Current: `gh-optivem <gh_optivem>: the latest release.`
- Older than `gh_optivem_latest`: `gh-optivem <gh_optivem>: <gh_optivem_latest> is out - /optivem:update upgrades it (a session start does too).`
- `none`: `gh-optivem is not installed - /optivem:update installs it.`
- `gh_optivem` empty: `gh-optivem: could not be checked (gh is missing or not logged in).`; `gh_optivem_latest` empty only: `gh-optivem <gh_optivem>: could not check for a newer release.`
