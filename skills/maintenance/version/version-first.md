# Version first (shared by every skill)

One behaviour for every skill's first step (optivem/claude-skills#178); `/optivem:implement` adds its own run details in its SKILL.md.

1. Run `bash "$S/version.sh" --check` (silent when current or offline; cached 5 minutes). Nothing printed: go on.
2. A line is printed (the plugin is stale): unless `bash "$S/config.sh" --get pluginAutoUpdate` prints `false` (then only put the line at the top of your output and go on with this copy), update without asking: run `bash "$S/version.sh" update` (prints `old=`, `installed=`, `path=`), put `optivem plugin updated from <old> to <installed>` at the top of your output, then **continue on the new copy**: read `<path>/skills/<group>/<this skill>/SKILL.md` and follow it from here on, with `$S = <path>/scripts` (its supporting files from `<path>` too). A session-start message that already names a new copy's path means the same: follow that copy.
3. Only when the update fails: put its error and "start a new session (computer: `/reload-plugins`)" at the top of your output, and go on with this version.
