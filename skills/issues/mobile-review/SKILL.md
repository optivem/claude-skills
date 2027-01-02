---
name: mobile-review
description: Review from the phone - one mockup picture per turn, no dialogs, until `off`. Use it when the user says "I am on my phone" or "mobile review", and with `off` when they say they are back at the computer.
argument-hint: "[off]"
---

The user is on their phone: no local page opens there, and dialogs, wide tables and several files at once are hard to use. `S="${CLAUDE_SKILL_DIR}/../../../scripts"`.

- **On**: `bash "$S/mockup-png.sh" on`. **Off** (`off`, or they say they are back at the computer): `bash "$S/mockup-png.sh" off`, then list what was collected for the computer. It stays on until then, also after a `/clear`; `bash "$S/mockup-png.sh" status` tells, and a new session is told at its start. Say which in one line.

While it is on, in every skill, these rules win over the skill's own way of asking and showing (optivem/claude-skills#1013):

- **A mockup is a picture**: `bash "$S/mockup-png.sh" render <page.html> <out.png in the scratchpad> --note <text file>`, then send the PNG with the session's tool for sending the user a file (none: say so). `--only <css selector>` shows one decision of a page with several. A failed render is fixed, never sent.
- **Look at it first**: read the PNG and check that nothing is cut off and nothing is unstyled.
- **One picture per turn**, the newest version only, and the turn ends after it: the app lists all files of a turn together. Slow work, such as building the next mockups, is done before the picture is sent.
- **No `AskUserQuestion`**: everything to say stands in the picture (the `--note` text): number and total, the ticket, what is wrong today, the proposal and the reason. The user answers "ok" or writes a comment.
- **What is new is highlighted**: put `data-new="<short reason>"` on the changed element in the mockup page; the picture frames it and shows the reason.
- **A comment comes first**: apply it to that picture and to every later one it affects before anything else is shown (in a refine sitting instead: [mockups.md](../kickoff/mockups.md) → **Comments on a mockup**, then the next question). Only a clear yes or no to the picture counts; no answer is never a yes.
- **A question without a picture** is one short line in the chat with the recommendation and its reason, one at a time.
- **Messages** are a few lines, with no wide tables, and never ask for a local page, a file path or a terminal command: collect the steps that need the computer and give them when the user is back.
