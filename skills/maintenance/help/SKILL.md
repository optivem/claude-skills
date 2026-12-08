---
name: help
description: List the optivem commands - one line each with its main flags, and which to use when. Read-only, no GitHub calls. Use it when an /optivem: command name was not found or the user asks which command to run.
---

List the plugin's commands. Read-only: no `gh` calls, no questions.

Run `bash "${CLAUDE_SKILL_DIR}/../../../scripts/help.sh"` and print its output as is, in a code block, with nothing added. If the user typed a command name that doesn't exist, add one line naming the closest command from the list.
