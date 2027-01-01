---
name: start
description: Set up and open this computer's two all-day windows - the autonomous one, which works the tickets alone, and the human one, for your ideas and answers - and say what you need to do. Already running, it only says what runs.
argument-hint: "[--jobs triage,prepare,implement] [--repo <owner/repo>]... [--until HH:MM]"
disable-model-invocation: true
---

Everything the user needs to start the all-day windows of this computer or see what runs, with nothing to type into a terminal (optivem/claude-skills#1161). What the windows do: [how it works](../../../docs/how-it-works.md#the-all-day-windows). `/optivem:stop` ends them.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`. **Version first**: follow [version-first.md](../version/version-first.md) (`bash "$S/version.sh" --check`).

**In a cloud session** (`CLAUDE_CODE_REMOTE` set): say that the windows open only on your own computer, and stop.

## Steps

1. `bash "$S/day.sh" status`. Exit 1: show its line (it names the fix) and stop. `running`: say so, with its project and jobs, give **What you do now** and stop: one autonomous window per computer.
2. `first start on this computer`: say so, and that the current project is used from now on. Run `bash "$S/day.sh" --install` (the same commands for Git Bash, `~/.local/bin/optivem-day`). When `~/.claude/optivem.json` is missing, add one line: `/optivem:setup` is optional, and checks this computer and the project.
3. `gh auth status`: on a failure stop and ask the user to type `! gh auth login`, then `/optivem:start` again.
4. `bash "$S/day.sh" start $ARGUMENTS`, from the current folder. Never add `-C`: a later start uses the remembered project. To change the project, the user adds `-C <folder>`.

Report in at most five lines: first start or not, the project and the jobs, that two windows opened (or the commands it printed when Windows Terminal is missing), and `/optivem:stop` to stop. An error: its message word for word, never a retry. Then **What you do now**.

## What you do now

The user never needs the README: every run ends with these lines, in plain words, only those that apply.

- **Questions wait**: `bash "$S/topics.sh" -C <the remembered clone>` prints one line per ticket with open questions. Some: *N tickets wait for your answers: type 2 in the human window.* None: *Nothing waits for you.* An error: say that the questions could not be counted, never that none wait.
- **A new idea**: type 1 in the human window and just talk.
- **Leave the autonomous window open**: it works alone, asks nothing, and a notification comes when questions wait. To look at the work: `/optivem:progress`.
- **Done with a chat in the human window**: `/exit` brings the menu back; no `/clear` needed.
- On a first start only: **another computer**: install the plugin there and type `/optivem:start --jobs implement`.
