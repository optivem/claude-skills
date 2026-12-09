# Version first (shared by every skill)

One behaviour for every skill's first step; `/optivem:implement` adds its own run details in its SKILL.md.

1. Run `bash "$S/version.sh" --check` (silent when current or offline; cached 5 minutes). Nothing printed: go on.
2. A line is printed (the copy this session runs is stale): put it **once, at the top of your output**, before any other work, and go on with the loaded copy. Don't update the plugin or switch to another copy mid-skill: `/optivem:update` and `/reload-plugins` are the user's commands, and only `/reload-plugins` (or a new session) loads a newer copy, so the line tells the user what to run (optivem/claude-skills#476). Don't repeat it later in the output.
3. A session-start message that says the plugin was updated and names the new copy's path (the session-start hook updated it): follow that copy, `<path>/skills/<group>/<this skill>/SKILL.md` with `$S = <path>/scripts`, as the message says. If it also says `Needs your attention after the update` (the setup drift check, optivem/claude-skills#582), put those items under your output's Needs your attention too: nothing was changed, and `/optivem:update` offers each step.
