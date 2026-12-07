---
name: update
description: Update the optivem plugin to the latest version on main and confirm the new version.
disable-model-invocation: true
---

Update the optivem plugin to the latest version on main, then stop.

1. Run `S="${CLAUDE_SKILL_DIR}/../../../scripts"; bash "$S/version.sh"` and show the installed and latest version. If `status=up-to-date`, say so and stop. If the check fails, report the error and stop.
2. Run it again with `update`. It updates the plugin and prints `old=`, `installed=` (read from `claude plugin list`) and, when the new version added settings, `new_settings=<keys>`. If it fails, report the error and stop.
3. Report the old and the new installed version. If `installed` doesn't equal the latest version from step 1, say the update didn't take and suggest updating `optivem` from `/plugin` → **Installed**.
4. Tell the user to run `/reload-plugins` to load the new version (a skill can't reload itself). If `new_settings` was printed, list the keys: their defaults apply, and `/optivem:setup` sets them only if the user wants other values (optional; no new session needed).
