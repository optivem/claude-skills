---
name: version
description: Print the optivem plugin version this session runs, the version on main, and whether an update is waiting.
disable-model-invocation: true
---

Print the plugin version. Read-only: never update, never ask.

Run `S="${CLAUDE_SKILL_DIR}/../../../scripts"; bash "$S/version.sh"`. It prints `installed=<v>` (the copy this session loaded), `on_disk=<v>` only when a newer install is already on disk, `latest=<v>` (main) and `status=up-to-date|update-available`. If it fails (offline), read `version` from `${CLAUDE_SKILL_DIR}/../../../.claude-plugin/plugin.json` and say main couldn't be checked.

Reply in one or two lines, nothing else:

- Up to date: `optivem <installed>: the latest version (main is <latest>).`
- `on_disk` set: `optivem <installed> is loaded; <on_disk> is installed - run /reload-plugins (cloud session: start a new session).`
- Update available: `optivem <installed>: a newer version is out, the latest is <latest> on main - /optivem:setup --update, then /reload-plugins (cloud session: a new session updates it).`
