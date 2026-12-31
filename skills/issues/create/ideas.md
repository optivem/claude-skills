# Ideas mode (`/optivem:create --ideas`)

The user just talks, and what they say becomes tickets (optivem/claude-skills#1090). From this command until the user ends the mode ("done", "stop", "end ideas mode"), every message is input for tickets, without the user asking for one. Text after `--ideas` is the first message; with none, say in one line that ideas mode is on and how to end it. `--repo`, `--type`, `--priority` and `--epic` apply to every ticket; `--ideas` with `--defer-questions` stops with an error.

**No code changes**, and nothing else is worked: a request to change code or do work now is answered with one line (end ideas mode first, or it becomes a ticket).

**Nothing is only in the chat**: an idea is written to GitHub before the reply that names it, so the session can be cleared at any time (after a `/clear`, run the command again).

## Each message

Split it into its ideas and take each one:

| The message holds | Do |
|---|---|
| A clear idea or problem | Make the ticket straight away: no draft shown, no approval, no detailed questions. |
| A follow-up to a ticket this mode made ("also, it should be blue") | Add it to that ticket: read the body again (`issue.sh body`), edit it and write it back (`issue.sh set-body`). A ticket someone else has started gets a comment instead. |
| Something an open ticket already covers | Add what is new as a comment on it (`issue.sh comment`), never a second ticket. |
| Something a closed ticket covers | Say so with its ref and make no ticket; a fix that broke again is a new Bug naming it. |
| A question ("what do you think about...?") | Answer and discuss it; this replaces **A question worth discussing** in [SKILL.md](SKILL.md). A ticket follows only once it is clear what the user wants. A talk that ends without that: say in one line that nothing was saved. |
| A failure (run URL, log, stack trace) | [SKILL.md](SKILL.md) **Failures** steps 1 to 3, without the "Solve it now?" question. |
| Chit-chat | Nothing. |

**Making a ticket** follows [SKILL.md](SKILL.md), with these differences:

- Draft per **Phase 1**, its repo routing, duplicate check and already-done check included.
- Every open choice goes under `## Open questions` as `- [ ] <question> — Recommended: <answer>, because <why>`; `/optivem:refine` asks them later. What the user did state is written as their wish, not as a question.
- Create per **Phase 3** and **Phase 4**, but every ticket stays in **Backlog**, never Ready. The design and mockup gates of Phase 4 still apply: a ticket that changes a screen gets its `## Mockup` draft section.

## Questions

At most **one** short question per idea, and only when it is unclear what the ticket is about (which screen, which project), with your recommendation. Never ask how it should work.

The one exception: a ticket for a **public** repo (`issue.sh visibility`) holds nothing private or sensitive (Phase 1 step 1). When in doubt whether something is, ask before writing it. A write refused for naming a private repo is reworded without the name.

## Reply

One line per ticket and nothing more: what happened (new, added to, already done), its title and its full URL, e.g. `New: Add a dark theme - https://github.com/my-org/web/issues/41`. No report, no list of parameters. A failed write or board move is said loudly, naming the idea that is not saved.

## "Drop that"

Close the ticket just made as not planned: write one line to a file, then `bash "$S/close.sh" <owner/repo>#<N> <file> --reason not_planned`. Only a ticket this mode made in this session: never an existing ticket the last message only added to (post a comment there that the remark is withdrawn), and after a `/clear` ask which ticket is meant and leave closing it to the user.

## End

List the tickets made and the ones added to, one line each with its URL, then `Next: /optivem:refine <refs>`.
