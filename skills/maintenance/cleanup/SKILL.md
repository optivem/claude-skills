---
name: cleanup
description: Delete leftover lane clones and branches of this repo - lists every clone in this computer's scratchpads with its session and unsaved work, deletes what is safe, and asks before one that may hold work.
disable-model-invocation: true
---

Clean up what ended sessions left behind (optivem/claude-skills#991). **Version first**, **Report format** and the other rules in [../../issues/shared-rules.md](../../issues/shared-rules.md) apply.

1. In the main clone, run `bash "${CLAUDE_SKILL_DIR}/../../../scripts/lane-cleanup.sh" run -C <main clone>`. It deletes the clones of ended sessions that have nothing unsaved and the branches its header's rules allow, and keeps everything else. If the call is refused, say so and stop: never get its deletes done another way.
2. Report: the counts first, what was deleted (a branch with its SHA), what was kept and why (a clone with its commits or files), the main clone's own unpushed commits, each doubtful clone's session and age, and every delete command the script printed for the user. A kept line is never dropped.
3. Clones `on <default> in a changed form` have only commits matching one there by title (`as <sha>`), which proves nothing (`no counterpart` clones are doubtful). List them and ask once for the whole group (recommended: delete when all say `same title and author date`, else keep); on a yes, run the printed `--changed-ok` command. Then, for each clone kept as `possibly unsaved work`, ask one at a time, naming its commits, files, any git operation in progress and the lines missing on the default branch (recommended: keep). Only on a yes for that clone: `bash "${CLAUDE_SKILL_DIR}/../../../scripts/lane-cleanup.sh" delete -C <main clone> --unsaved-ok <clone>`. The same for each clone kept with `only the user's yes deletes it` (its session's transcript is gone, or its session is not known), naming which, since when nothing in it changed, and any work and tool caches the script listed. Any other kept clone is not asked about.
