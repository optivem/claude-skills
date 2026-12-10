# Shared rules

The rules every issue skill follows: `create`, `board`, `setup`, `commit`, `wrap-up`, `refine`, `triage` and `implement` link here. The question rules (**Always surface a recommended answer**, **Ask one by one**) are in [refine/SKILL.md](refine/SKILL.md).

## Report format

Every final summary, hand-back and tracking-issue comment opens with three parts, in this order:

1. **Verdict**: one line: *all fine*, *fine, N items for you*, or *failed: <why>*.
2. **Needs your attention**: numbered, each item with its recommended answer and one line of why, so "1 yes, 2 as recommended" answers it; or the word *nothing*.
3. **FYI**: the details (per-ticket table, defaults taken, tickets closed, improvement tickets filed, usage).

Numbers are explained in plain terms: good or bad, compared with what (e.g. "~40k tokens per ticket, half the previous run's ~80k"; "3 of 5 done, 2 deferred on decisions"), never a bare figure.

**Script output for the user goes in the message text** (optivem/claude-skills#502): the Claude Code terminal collapses a Bash result longer than a few lines (`… +N lines (ctrl+o to expand)`), so a table or report a script renders for the user to read (implement's progress table from `progress.sh`, `help.sh`, a report built from `status.sh` lines) is never left only in the Bash result. Each time it is shown, copy the script's output verbatim into the assistant's own message (a markdown table as markdown, other text in a code block), every line of it, so it is visible without ctrl+o. Output the session only reads for itself (facts it acts on) stays in the Bash result.

## Stage prefix and Next line

So the user always knows which stage asked or reported, `/optivem:triage`, `/optivem:refine` and `/optivem:implement` follow three rules:

- **Status line**: the stage is also shown in the Claude Code status line, between messages and while agents work. The skill's first command runs `bash "$S/stage.sh" start <triage|refine|implement>` (with `<done>/<total>` once the ticket count is known); each time a ticket finishes, `bash "$S/stage.sh" progress <done>/<total>`; after its final report, `bash "$S/stage.sh" end`. A skill called by another (an `implement` started in a background session) records its own stage the same way. The status line then reads `optivem: refine · 3/7 tickets` during the run and `optivem: last: refine, 2h ago` after it (`/optivem:setup` offers to add it to `statusLine`).

- **Stage prefix**: every question dialog and every report starts with the stage name and a middle dot: `Triage ·`, `Refine ·`, `Implement ·`, `Run ·` (a question: `Refine · Question 3 of 7 (40%), ~5 min left: owner/repo#12 ...`; a report: `Refine · Verdict: ...`).
- **Next line**: every report ends with a **Next:** line naming the next stage and its command (triage: `/optivem:refine`; refine: `/optivem:implement <refs>`; implement: `/optivem:refine` or the ticket refs to run again; or *the board is clear*), so a report never ends without saying what comes next.

## Defaults, not questions

Reversible actions are done without asking and listed in the final summary (CONTRIBUTING.md's Approvals table): creating issues (sub-issues, follow-ups, a tracker for a blocker, new work found, Bugs for untracked pipeline failures, the tracking issue), creating missing plugin labels (`P0`–`P3`, `decision`, `spike`, `deferred`, `stuck`: `bash "$S/priority.sh" -C <clone dir> create`), priority labels (`/optivem:triage`; its closes are asked, never defaults), sub-issue splits and refined bodies (`/optivem:refine`), blocked-by and sub-issue links, and **closing finished tickets** (see **Auto-close** in [implement/SKILL.md](implement/SKILL.md)).

**Only the user defers** (optivem/claude-skills#624): `deferred` means the user chose not to do a ticket now, so only the user sets it (in `/optivem:create`, only when the request says so). No skill or script adds it, and none calls its own outcome "deferred". A ticket a run wanted to work but couldn't (not refined, big and not split, a hard-to-undo question, a blocked tool call, a commit conflict or refusal, failed twice) gets `stuck` instead (or `human` / `decision` when that is the real cause): moved to the backlog, unassigned, with a `Stuck:` comment giving the reason. Implement skips `stuck` tickets, refine takes them, resolves them and removes the label. Every skill still reads `deferred` the same way: those tickets stay out of the work until the user removes it. A `P0` ticket is never parked silently: a stuck one heads **Needs your attention**.

**Never delete an issue**: a deleted issue loses its history, comments and links, and a hook blocks `gh issue delete` and the GraphQL `deleteIssue` mutation. Retire a ticket by closing it (not planned, duplicate or completed) with an evidence comment (`close.sh`).

**Decision tickets** (label `decision`, the single signal: `/optivem:triage` adds it to `Decide:` and research tickets; a `Decide:` title without the label counts too): their outcome is a finding or a decision, not a gated change, and it is the user's to discuss. **Warn, don't act**: a run never works, comments on, moves or closes one, also when it is named by ref or found done, obsolete or a duplicate. The one exception is a **spike** it files for one (a `spike` Task sub-issue, when the decision ticket's open questions name a check Claude can run: [implement/SKILL.md](implement/SKILL.md) → **Spikes**): that is worked, and named in the report, but the decision ticket stays untouched. It only warns, in one line at the top of the first progress table and in the tracking issue and again under **Needs your attention**: *"N topics wait for your judgment: <refs>. This run leaves them alone; `/optivem:refine` asks them in its single queue."* (deferred tickets waiting on a decision are counted too). Refine's decision queue (`/optivem:refine`, or `/optivem:refine <ref>` for one topic) is where they are researched, decided and closed. A question the user asks during a run that is worth discussing becomes such a ticket too (`create`, a default).

**Human tickets** (label `human`): a step only a person can do (a secret, an account, a purchase, a setting in a web UI, a check by eye), found anywhere in a run, becomes its own `human` ticket (`create`, a default), never a line in prose; triage labels such existing tickets (a default). They close only on the user's yes (`/optivem:unblock`).

## Scope flags

**Scope** is one ordered list, the first match wins: (1) issue refs: those tickets; (2) `--repo <name|owner/repo|path>` (repeatable, or a comma list: `--repo a,b` is `--repo a --repo b`): those repos (`bash "$S/workspace.sh" --repo <x>[,<y>]` prints `<owner/repo> <path>` per line; an unknown name fails); with `--workspace` too, the `--repo` list wins and the run prints one FYI line saying so (`scope.sh` writes it to stderr), never an error (optivem/claude-skills#470); (3) `--workspace`: every repo of the workspace, `bash "$S/workspace.sh" --code-workspace`: the `.code-workspace` folders, else every git subfolder, in `repoPriority` order; (4) nothing given: the repos in scope.json, in its order, when it exists (`bash "$S/workspace.sh" --scope`, from any repo; `--repo` still narrows it), else the current repo. To keep a repo out of runs for good (e.g. a review-queue repo `implement` must never work), leave it out of scope.json: there is no exclude setting. **Resolve it with the script, never by reading**: `bash "$S/scope.sh" -C <clone dir> [--workspace] [--repo <x>]...` applies (2) to (4) and prints `scope <repo|workspace|scope.json|current> <count>[ <file>]`, then `<owner/repo> <path>` per repo. Several `--repo` flags behave as `--workspace` over exactly those repos (one set of questions, one tracking issue); a scope.json scope works the same way, and where a skill runs `status.sh` or `preflight.sh` with `--workspace`, a scope.json scope runs it with `--scope` instead. **Report the scope**: a run over several repos names the repos it covered, and, for the default scope, that they came from scope.json (`bash "$S/workspace.sh" --source` prints `scope.json <path>`, or nothing when there is none), so the switch is visible. `--label <label>` then applies to each repo.

## Pull first

`/optivem:triage`, `/optivem:refine` (its decision queue included) and `/optivem:implement` start by bringing **every clone in the run's scope** up to date, before any code or issue is read, so no run works from a stale picture (optivem/claude-skills#480): a fix pushed from another computer is seen, and a ticket another session shipped is not started again. The scope is the one **Scope flags** resolves (`scope.sh`): no flag, the current repo (or the scope.json repos); `--repo`, exactly those repos; `--workspace`, every repo `workspace.sh` lists. One `bash "$S/sync.sh" <clone dir>` per clone (or the `syncCommand` setting, run **inside** that clone with no argument: `cd <clone dir> && <syncCommand>`, since a custom sync command such as `gh optivem sync` takes no path and syncs the repo it runs in; every `syncCommand` call of a skill has this shape); several clones a few at a time, at most 4 at once (e.g. `printf '%s
' <clone dirs> | xargs -P 4 -I{} bash "$S/sync.sh" {}`; the per-clone lock keeps two syncs of one clone apart). **Each sync targets only its own clone**: never `sync.sh --all` or a `syncCommand` run outside the clone or with `--workspace`, so another repo's uncommitted work never shows up as this run's failure. A clone with uncommitted changes (`sync.sh` skips it and says so in its line) or whose pull fails gets one line under **Needs your attention**, and the run goes on without pulling it: never stashed by hand, never silent.

## Board exit 3, 4, 5

`board.sh` exit 3 (opted out), 4 (no open board) or 5 (unreachable) means no usable board: use the status labels, else the open list, as the skill says.

## Token budgets

Each stage states its expected cost per ticket (the `tokenBudgets` setting; the defaults are given): **triage** ~1k tokens per ticket in the triage set, **refine** ~2k per candidate, **implement** ~100k per ticket (an initial estimate, to calibrate from recorded cycle spend, optivem/claude-skills#412); work in a helper subagent adds ~30k of start-up. At hand-back, compare each measured count (an `Agent` result's tokens, a cycle log) with it: `bash "$S/token-budget.sh" <triage|refine|implement> <tokens> <tickets> [--subagent]` prints one plain-terms line (put it under FYI). Exit 1 means over 2x the budget: that is **avoidable token waste**, a plugin gap, proposed as an improvement ticket (filed on the user's yes, or straight away when the user chose auto filing, per **Plugin gaps** below). A stage with no measured count (work done in the session, a cycle whose spend is not reported) is said to have none, never guessed.

## Mockups

- **Mockups**: a UI design for the user to approve follows [mockups.md](kickoff/mockups.md): committed at `docs/mockups/<name>.html` in the repo that builds it, published as an artifact from that file, built only after the user approves (optivem/claude-skills#465).

## Plugin gaps

Note each plugin gap as it happens (a fallback, a script error, a refused command, an unclear step, a manual step, a user correction or extra instruction, avoidable token waste) and carry on. File each as an improvement ticket straight away (the `improvementFiling` setting, default `auto`), or, with `ask`, propose it and file it only on the user's yes, inside the run's one sitting of questions when it is known by then, else under **Needs your attention**: never a second dialog after the last question (nothing with `off`), per [improvements.md](implement/improvements.md) (off with `improvementRepo: null`); that file also covers the plugin errors the hook logged, offered in one line of the hand-back. Never save to (or read) Claude Code memory, not even on top of a ticket (the user works on several computers; a hook denies it): a user correction or preference becomes a ticket, and in the plugin's own repo a skill change in the same run (a rule for one repo: its `CLAUDE.md`).
