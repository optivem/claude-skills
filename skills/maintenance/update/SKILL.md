---
name: update
description: Update the optivem plugin to the latest version - from main, then confirm the new version.
disable-model-invocation: true
---

Update the optivem plugin to the latest version on main, then stop.

1. Run `S="${CLAUDE_SKILL_DIR}/../../../scripts"; bash "$S/version.sh"` and show the installed and latest version. If `status=up-to-date`, say so and stop. If the check fails, report the error and stop.
2. Run it again with `update`. It updates the plugin and prints `old=`, `installed=` (read from `claude plugin list`) and, when the new version added settings, `new_settings=<keys>`. If it fails, report the error and stop.
3. Report the old and the new installed version. If `installed` doesn't equal the latest version from step 1, say the update didn't take and suggest updating `optivem` from `/plugin` → **Installed**.
4. Tell the user to run `/reload-plugins` to load the new version (a skill can't reload itself). If `new_settings` was printed, list the keys: their defaults apply, and `/optivem:setup` sets them only if the user wants other values (optional; no new session needed).
5. **Pipeline-Bug caller** (optivem/claude-skills#527), in a git clone only: run `bash "$S/pipeline-bug-workflow.sh" --check <clone>`. `ok` or `missing`: say nothing (setup offers a missing one). `stale missing=[...] unwatched=[...]` (a watched workflow was renamed or added): show the line and the diff against the rendered file (`bash "$S/pipeline-bug-workflow.sh" <clone>`), and ask *"Rewrite .github/workflows/pipeline-bug.yml? (yes / no)"* (recommended: yes, else those pipelines file no Bug). On yes, `bash "$S/pipeline-bug-workflow.sh" --write <clone>`, then commit only that file with `bash "$S/commit.sh" --repo <clone> --paths ".github/workflows/pipeline-bug.yml" "Refresh the pipeline-bug caller's watched workflows"`.
6. **Setup drift** (optivem/claude-skills#582): step 2's output has one `drift <kind> <repo>: <what>` line per step the new version needs in the repos in scope (read-only; no line when nothing is needed: then say nothing). Never run the full `/optivem:setup` here. For each kind, offer only that step: `allow-rules` (missing allow rules): add them with `bash "$S/preflight.sh" --allow-rules <clone>` piped to `--write-allow-rules ~/.claude/settings.json`; `label-rename` (a repo has `parked` but no `deferred`): ask once *"Rename the `parked` label to `deferred` in <repo>? Its tickets keep it. (yes / no)"* (recommended: yes), on yes run the `gh label edit parked --name deferred -R <owner/repo>` from the line; `pipeline-bug`: step 5 above. The safe, reversible steps (allow rules) are applied as the defaults, after naming them in one line; ask about the rest. A new setting whose default changes behaviour is listed under `new_settings` (step 4).
