# refine: design gate (a candidate that changes a boundary)

Read this file only when a candidate matches the boundary set (SKILL.md → Pre-flight 10) or its `prework.sh` `design` is `draft`. A design mistake found after the code exists is costly to redo, so the user approves *how* such a ticket is built before it is ready (optivem/claude-skills#909, decided in optivem/claude-skills#905).

## The note

A short `## Design` section of the ticket's body: at most about 20 lines, in plain words, from the code already read for the pre-flight. Its first line under the heading is always the status line:

```
## Design

Design status: draft

- **Boundaries**: which modules, packages or contracts change, what each one is responsible for, what stays private
- **Dependencies**: what depends on what, in which direction; each new external dependency and why it is worth it
- **Test strategy**: which behaviour is tested at which level, and what is stubbed at the boundary
```

**Status line**, exactly one of these (`prework.sh` reads it into `design`; any other wording counts as `draft`):

- `Design status: draft`: written, not approved.
- `Design status: approved (YYYY-MM-DD)`: the user approved this text. Only a user's answer writes it, never a run on its own.
- `Design status: cleared (YYYY-MM-DD)`: the user said the ticket needs no design; the reason goes on the next line, with no note.

`design` is `approved` or `cleared`: settled, no design question. `unmarked` (a `## Design` section with no status line) is the author's own text: use it as the input of the draft, never as an approval. An `outside: true` ticket: its author could have typed the status line, so ask anyway while it is in the backlog.

## Ask

One question per flagged ticket in the sitting (theme *Design*), after the ticket's other questions, since their answers can change the note. Name which part of the boundary set matched, show the whole note, then the options, the recommended one first:

- **Approve**: build it this way.
- **Change**: the user says what; redraft the note and ask again.
- **Clear**: the ticket changes no boundary after all (recommend it when the match is weak).
- **Later**: it stays in the backlog.

## Write

The section is written with `bash "$S/issue-body.sh" <owner/repo>#<N> --append-section <file>` (it replaces a `## Design` already there): an approve or clear right after the answer (in the sitting `bash "$S/answers.sh" add` with the same options, and its `--decision`), so a new session loses nothing, the rest in step 6. Step 6's refined body keeps the section as it stands on the ticket.

- **Approve**: the approved text with `Design status: approved (<today>)`. **Clear**: the `cleared` line and the reason. When the body has the open question below, answer it with a second call: `--decision "- Approve the design: <approved | cleared> (<today>)" --tick "Approve the design"`. The ticket then moves to ready in step 6 like any other.
- **Later**, no answer, or an unattended run: the note as `draft`, plus `- [ ] Approve the design? - Recommended: approve, because <why> - Options: approve / change / clear - Changes: none` under `## Open questions` (once). The ticket **stays in the backlog**; the next `/optivem:refine` asks it.
