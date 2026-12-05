# Continuous improvement (plugin gaps)

The shared rule for every optivem skill (optivem/claude-skills#72, #100). Read it as soon as a run notes its first gap. `$S` is the plugin's `scripts` folder. Off when the `improvementRepo` setting is `null` (`improve.sh` exits 3: do nothing).

## Note gaps as you go

Note each gap with one line and carry on as usual. A gap is:

- a fallback path (`board.sh` exit 3/4/5 and the like), a script error, a refused command, an instruction you found unclear;
- a step the user had to do by hand that the skill could have done;
- the user had to **correct** the skill or **add an instruction** it should have known ("no, the other repo", "don't ask me that", "you forgot X"): quote the gist and say what the skill should do instead;
- **avoidable token waste**: a large file re-read, a worker started cold for a tiny change, a big report kept in context. Name the step, the rough cost (the reported tokens, when there are any) and the cheaper way;
- an **improvement idea** for the running skill, noticed while running it even though nothing failed: a step that could be a script, a missing mode, a clearer order, a cheaper way (optivem/claude-skills#103).

A run with none of these files nothing.

## Lessons go in the plugin or the repo, never in memory

Never save to Claude Code memory (no `memory_write`, `memory_append`, `memory_str_replace`), not even on top of a ticket, and don't read it: memory stays on one computer and surface, while the user works on several and the plugin is installed on all of them (optivem/claude-skills#152). The plugin's `PreToolUse` hook (`scripts/guard-memory.sh`) denies memory writes and reads. A correction, preference or new instruction from the user becomes an improvement ticket (below); when the session works in the plugin's own repo (`improvementRepo`), also change the skill in the same run, and a rule for one repo goes into that repo's `CLAUDE.md`.

## File automatically

File each gap as soon as it is noted (Draft, then File, below), without asking, and carry on. **Except when it needs the user**: an improvement that needs their decision (a design fork, a behaviour change they may not want) or an action only they can do is not filed silently; it joins the next question batch (or **Needs your attention** in the hand-back) with a recommended answer, and is filed or done only after their yes. The hand-back lists the filed tickets under FYI. Workers, read-only subagents and skills called with `--defer-questions` return their drafts to the caller, which files them.

## Draft

Title `<skill>: <the gap, in a few words>`. Body in the plugin's issue format: **Why** (the gap and its effect), **Steps to reproduce** (generic), **Done when** (the suggested fix), plus the skill, the plugin version (`bash "$S/improve.sh" version`) and the fallback taken.

**Privacy**: no repo names, file paths, issue text, code or settings values from the user's work; write `<repo>`, `<path>`, `<issue>`, `<value>` instead. Never put the user's details back unasked.

## File

**Never a hand-made `gh api .../issues` call** (optivem/claude-skills#159). A gap a skill notes itself is filed through `improve.sh`, which dedupes, labels it `from-users` and `P2` (priority) and puts it on the board's backlog. When the user asks to record a bug, idea or ticket (in the plugin's repo or any other), that is `/optivem:create`, also outside a skill run. For a Bug, Feature or Task type, pass `--type <T>` to `file`.

For each approved draft (body in a scratch file):

1. `bash "$S/improve.sh" search <3-5 key words>`; if an open issue covers it, `bash "$S/improve.sh" plus-one <N> <body-file>` (a +1 and the new case as a comment) instead of filing.
2. Otherwise `bash "$S/improve.sh" file [--type Bug|Feature|Task] "<title>" <body-file>` (labelled `from-users` and with a priority label, `P2` unless the user states another: `--priority P0|P1|P2|P3`; a repo without that label gets it filed without, and `file` says so; it also puts the issue in the improvement repo board's backlog, or says the board's Auto-add workflow will).
3. Exit 4: it printed a prefilled `issues/new` link (or the issue URL to react on): give it to the user to click.

Report the issue URLs.
