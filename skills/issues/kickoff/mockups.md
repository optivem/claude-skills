# Mockups

The rule for every UI design Claude makes for the user to approve before a UI is built (a page, a screen, a site, a report view), in any skill or session. Decided in optivem/claude-skills#465.

- **The word**: a **mockup** is a styled, clickable static HTML page with realistic sample data and no real logic. Not a wireframe (grey boxes) and not a prototype (partly working code): say "mockup".
- **Where it lives**: its source is committed in the repo that will build the UI, at `docs/mockups/<name>.html` (`<name>`: short, kebab-case, after the screen or view, e.g. `run-view.html`), with its stylesheet beside it when it has one. Never only in a scratchpad or a session.
- **Words**: before writing a mockup, read the repo's glossary ([shared-rules.md](../shared-rules.md) → **Glossary**).
- **Only what changes**: the screens that change, each before and after, never the whole product.
- **How the user sees it**: publish it as an artifact from that file, so the user can review it on any device, and republish it from the file on every change (the file is the source, the artifact a view of it). A session that can't publish artifacts gives the file's path instead.
- **On the phone** (optivem/claude-skills#1013): before showing or asking about a mockup run `bash "$S/mockup-png.sh" status`; on `mobile review: on`, [mobile-review](../mobile-review/SKILL.md) wins over how it is shown and answered.
- **Approval**: the build waits for the user's explicit approval of the mockup; feedback changes the file, which is republished and asked again (in a refine sitting: **Comments on a mockup**).
- **The build reuses it**: the UI that follows starts from the mockup's template and stylesheet rather than starting over, and replaces the sample data with the real data.

This is not kickoff's prototype: `gh optivem kickoff` names that step `prototype` and writes its throwaway pages to `docs/prototype/`, never to `docs/mockups/` (optivem/claude-skills#989). `/optivem:kickoff` only shows them the same way: from the committed files, published as artifacts.

## The gate: no Ready without an accepted mockup

A ticket that changes something a person sees on a screen (a page, a dashboard, a review page) is **flagged** (optivem/claude-skills#1009). Its `## Mockup` section records where it stands: the first line under the heading is exactly one of these (`prework.sh` reads it into `mockup`; any other `Mockup status` wording counts as `draft`):

- `Mockup status: draft`: flagged, no accepted mockup. The ticket is not refined: it stays in the backlog and `/optivem:implement` builds nothing for it.
- `Mockup status: approved (YYYY-MM-DD)`: the user accepted it; the next line links it (the committed path, and the artifact's URL when published). Only a user's answer writes it (copied to a sub-issue: **Split ticket**).
- `Mockup status: cleared (YYYY-MM-DD)`: the user said it needs no mockup (a wording or one-line style fix); the reason goes on the next line.

`approved` and `cleared` are never asked again (an `outside: true` ticket still in the backlog is: its author could have typed the line).

- **Write** the section with `bash "$S/issue-body.sh" <owner/repo>#<N> --append-section <file>` (it replaces a `## Mockup` already there); in a refine sitting `bash "$S/answers.sh" add` with the same options, right after the answer, plus `--decision "- Accept the mockup page?: <accepted | cleared> (<today>)"` and, when the body has that open question, `--tick "Accept the mockup page"`. A refined body keeps the section as it stands.
- **Clear** is offered beside accept and changes. For a wording or one-line style fix, build nothing: ask *build a mockup, or clear it?*, **clear** recommended.
- **Order**: a mockup that sets a shared style (colours, layout, a part other screens reuse) is asked first; the later mockups of the run are built only after it is accepted, in that style. A question whose answer could change a screen is asked before its page is built. A ticket that needs the shared style in code is linked blocked by the ticket that builds it (`bash "$S/gh-optivem.sh" tickets link <ticket> --blocked-by <ticket>`), only when it really reuses it.
- **Prepare** (`/optivem:refine --unattended`) builds a flagged ticket's mockup ahead of the sitting, only when no open question could still change the screen; it writes the `draft` section and the `Accept the mockup page?` line with the path, and asks nothing. Otherwise it writes the section, with a line `Not built: an open question could change the screen` under the status, and the ticket's questions, and builds nothing. A `draft` with neither line is still to be prepared: `next-refine.sh` keeps it a candidate of an unattended run.
- **Split ticket**: the gate applies to every sub-issue, filed by a split or by `/optivem:create`, before it moves to Ready. A sub-issue that changes a screen which the parent's `approved` or `cleared` mockup covers gets a `## Mockup` section with the parent's status line and the line under it (the link or the reason), unchanged. Only a status the user's answer wrote on the parent is copied, never a line an `outside: true` parent already carried. Any other sub-issue that changes a screen is flagged: `Mockup status: draft` and no `Accept the mockup page?` line yet, so the next prepare run builds its mockup, and it stays in the backlog until the user accepts or clears its mockup.
- **Comments on a mockup** (refine, also by phone; optivem/claude-skills#1144): the user never waits for a new version.
  1. At once, one per change asked: `bash "$S/answers.sh" add <owner/repo>#<N> --mockup-comment "<the user's words>"`; the ticket stays `draft` with its `Accept the mockup page?` line. Go to the next question.
  2. A background `Agent` revises and republishes the page ([SKILL.md](../refine/SKILL.md) → **Mockup pages**), also after the last answer. Record each comment: `answers.sh add <ref> --mockup-result "<comment>" --mockup-note "changed: <what>"` (or `not done: <why>`, or `failed: <why>`). A session that ends first: the `--unattended` run revises every open `- [ ] Mockup comment`, on a full ready queue too.
  3. Ask accept again with each comment beside its result (changed, not done, failed or not revised yet): in the next sitting, or, when the page is ready before this one ends, as one of its last questions. Never wait for it.
- **The mockup or a UI review is the whole result**: refine finishes the ticket, never `/optivem:implement`. After the user's answer, file any follow-ups, then close it as completed with a comment linking the mockup (`bash "$S/close.sh"`); it never moves to Ready.
