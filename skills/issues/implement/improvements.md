# Continuous improvement (plugin gaps)

The shared rule for every optivem skill. Read it as soon as a run notes its first gap. `$S` is the plugin's `scripts` folder. Off when the `improvementRepo` setting is `null` (`improve.sh` exits 3: do nothing).

## Note gaps as you go

Note each gap with one line and carry on as usual. A gap is:

- a fallback path (`gh-optivem.sh tickets` exit 5 and the like), a script error, a refused command, an instruction you found unclear;
- a step the user had to do by hand that the skill could have done;
- the user had to **correct** the skill or **add an instruction** it should have known ("no, the other repo", "don't ask me that", "you forgot X"): quote the gist and say what the skill should do instead (what the user said is asked before it is filed: [General remarks](../shared-rules.md));
- **avoidable token waste**: a large file re-read, a worker started cold for a tiny change, a big report kept in context. Name the step, the rough cost (the reported tokens, when there are any) and the cheaper way;
- an **improvement idea** for the running skill, noticed while running it even though nothing failed: a step that could be a script, a missing mode, a clearer order, a cheaper way.

A run with none of these files nothing.

## Lessons go in the plugin or the repo, never in memory

Never save to Claude Code memory (no `memory_write`, `memory_append`, `memory_str_replace`), not even on top of a ticket, and don't read it: memory stays on one computer and surface, while the user works on several and the plugin is installed on all of them (optivem/claude-skills#152). The plugin's `PreToolUse` hook (`scripts/guard-memory.sh`) denies memory writes and reads. A correction, preference or new instruction from the user becomes an improvement ticket (below) on their yes ([General remarks](../shared-rules.md)); when the session works in the plugin's own repo (`improvementRepo`), also change the skill in the same run, and a rule for one repo goes into that repo's `CLAUDE.md`.

## Propose, file on yes

The `improvementFiling` setting (`bash "$S/config.sh" --get improvementFiling`, default `auto`) decides when a draft (below) is filed:

- **`ask`**: draft each gap as it is noted and carry on; propose the drafts known by then inside the run's one sitting of questions, and the ones found after its last question under **Needs your attention** in the hand-back (one line each: title, one line of why, recommended yes), never in a second dialog; file each only on the user's yes. In an `--unattended` run (nobody answers) they stay under **Needs your attention** (and in the tracking issue) for the user's yes; none is filed. The user opts in to `ask` in their settings or with `/optivem:setup` (docs/settings.md).
- **`auto`** (the default): file each gap the tool hits by itself as soon as it is noted, without asking, and carry on.
- **`off`**: nothing is drafted, proposed or filed, except what the user said ([General remarks](../shared-rules.md)).

**Always asked, whatever the setting**: anything the user said ([General remarks](../shared-rules.md)), and an improvement that needs the user's decision (a design fork, a behaviour change they may not want) or an action only they can do joins the next question batch with a recommended answer, and is filed or done only after their yes. The hand-back lists the filed tickets under FYI. Workers, read-only subagents and skills called with `--defer-questions` return their drafts to the caller, which proposes or files them.

Errors from Claude's own ad-hoc commands (an `ls` glob that matches nothing, a typo) are not plugin gaps.

## Logged plugin errors

The plugin's `PostToolUseFailure` hook (`scripts/record-error.sh`) logs each failed Bash or PowerShell call that ran a plugin script and whose output has the script's own error line (not a `diff`/`git` in the same command, a usage error, or a GitHub 404/422; optivem/claude-skills#528) to `~/.claude/optivem-errors.log` (one log per computer; home paths cleaned). At the hand-back of `implement` and `board`, and in `/optivem:plugin-feedback`, `bash "$S/record-error.sh" --count` prints `<entries> <groups>`; when entries is not 0, one **Needs your attention** line offers them: *"N plugin errors logged (M kinds): file them in <improvementRepo>? (recommended yes)"*. On yes (or with `improvementFiling: auto`, without asking), `bash "$S/record-error.sh" --report` gives them grouped by error; each group becomes one draft (title `<skill or script>: <the error line>`, body with the count, first and last time, plugin version, cleaned command and stderr) and is filed as below (a matching open issue gets the +1 and the new case instead). Before filing, check the text once more: no private repo names (name a repo only when it is public), no file contents, no paths beyond `<user>`/`<plugin>`. Then `bash "$S/record-error.sh" --clear`. Nothing is sent without the yes (or `auto`); with `off` nothing is logged or offered. The first offer also asks the once-only auto question above.

**Session summary** (optivem/claude-skills#642): when `bash "$S/session-summary.sh" --due` prints `yes`, read `bash "$S/session-summary.sh"`. Offer its `proposals` in one line ("N session signals suggest M plugin tickets: file them?"); with `filing: auto`, file them without asking, except the one that says the user corrected Claude: what the user said is always asked first ([shared-rules.md](../shared-rules.md) → **General remarks**, optivem/claude-skills#1014). File each with create's flow in the improvementRepo (title and body as given; a duplicate becomes a comment on the open ticket). A `leftOut` above 0: say how many signals were left out. Then run `bash "$S/session-summary.sh" --done`, whether they were filed or declined. With `filing: off` it proposes nothing.

## Draft

Title `<skill>: <the gap, in a few words>`. Body in the plugin's issue format: **Why** (the gap and its effect), **Steps to reproduce** (generic), **Done when** (the suggested fix), plus the skill, the plugin version (`bash "$S/improve.sh" version`) and the fallback taken. Add one line naming the failing layer, so the fix lands in the right place (optivem/claude-skills#513): `Layer: skill text | context | script | loop | setting - <short reason>` (skill text: the prompt or skill text; context: what the brief or session was given; script: a plugin script; loop: the run's order, retries or hand-offs; setting: a setting or its default).

**Privacy**: no repo names, file paths, issue text, code or settings values from the user's work; write `<repo>`, `<path>`, `<issue>`, `<value>` instead. Never put the user's details back unasked.

## File

**Never a hand-made `gh api .../issues` call**. A gap a skill notes itself is filed through `improve.sh`, which dedupes, labels it `from-users` and `P2` (priority) and puts it on the board's backlog. When the user asks to record a bug, idea or ticket (in the plugin's repo or any other), that is `/optivem:create`, also outside a skill run. For a Bug, Feature or Task type, pass `--type <T>` to `file`.

For each approved draft (body in a scratch file):

1. `bash "$S/improve.sh" search <3-5 key words>`; if an open issue covers it, `bash "$S/improve.sh" plus-one <N> <body-file>` (a +1 and the new case as a comment) instead of filing.
2. Otherwise `bash "$S/improve.sh" file [--type Bug|Feature|Task] "<title>" <body-file>` (labelled `from-users` and with a priority label, `P2` unless the user states another: `--priority P0|P1|P2|P3`; a repo without that label gets it filed without, and `file` says so; it also puts the issue in the improvement repo board's backlog, or says the board's Auto-add workflow will).
3. Exit 4: it printed a prefilled `issues/new` link (or the issue URL to react on): give it to the user to click.

Report the issue URLs.
