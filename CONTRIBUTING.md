# Contributing

How to develop and publish the `optivem` plugin.

## Layout

What each file and folder holds is a table in [LAYOUT.md](LAYOUT.md), kept apart because it is most of the text (optivem/claude-skills#977): search it for the row you need, don't read it whole. A new script, template or skill gets its row there.

**Deterministic steps go in a command, not in skill text; skills keep only the judgment** (what to write, what to ask, how to explain a failure). The command's home is gh-optivem; `scripts/` holds it only until it moves there (see **Design principles**). A command sequence that runs the same way every time (a `gh` query, an id lookup, a board move) belongs in a script that fails loudly with an actionable message, so every skill runs it the same way and it can be tested without Claude. Skills call scripts as `$S/<name>.sh` (see Skill conventions). Issue reads and writes use REST (`gh api repos/<owner>/<repo>/issues/...`), never `gh issue ...`, which uses GraphQL and fails in phone and web sessions; scripts take the repo from `git remote get-url origin`, not `gh repo view`.

## Skill conventions

Skill text is loaded into every session that runs the skill, so these shared rules are written in full only here; each skill carries a one-line form.

- **Scripts path**: a skill says once to start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"` (the shell resolves the `..`; shell state does not persist between calls, so Claude never collapses it by hand) and then calls `bash "$S/<name>.sh"`. `${CLAUDE_PLUGIN_ROOT}` is not used because its substitution in skill text is unverified (optivem/claude-skills#250). A skill that calls a script only once writes the full path instead.
- **Settings**: `bash "$S/config.sh" --get <key> [<clone dir>]`, one call per value (empty for null; dots for nested keys, e.g. `sonar.enabled`; objects and arrays as compact JSON), never the whole JSON piped through `jq`; pass the target repo's clone so its own settings apply.
- **Script exits 3 and 5** (`issue-type.sh`; `gh-optivem.sh tickets` only 5): **3** the owner has no issue types; **5** the session blocks the call (GraphQL in a phone or web session, or the repo isn't attached). Skills skip that step, say so once, and state only what they do differently.
- **Recommended answer**: every question shows the recommended option first, marked `(Recommended)`, with one sentence of why; "go with your recommendation" is approval. Stated in `implement`; other skills point to it.
- **Report format**: every final summary, hand-back and tracking-issue comment opens with a one-line **Verdict** (fine or not), then **Needs your attention** (numbered, each with a recommended answer, or *nothing*), then **FYI** (the details); numbers are explained in plain terms (good or bad, compared with what). Stated in `implement` (Report format); other skills carry a one-line pointer.
- **Plugin gaps**: each skill proposes gaps as improvement tickets as it runs and files them straight away (`improvementFiling`, default `auto`; `ask` files on the user's yes; `off` files and logs nothing; plugin script errors logged by the `PostToolUseFailure` hook are offered the same way), and Claude never saves to or reads Claude Code memory (the user works on several computers; the plugin is on all of them; `guard-memory.sh` denies it), a user's correction becomes a ticket and, in this repo, a skill change; the rule is `implement/improvements.md`, pointed to from `implement` ("Plugin gaps"); other skills carry a one-line pointer.
- **Supporting files**: a phase, mode or flag that not every run needs (such as `implement/pipelines.md`), and text needed only for a non-default setting (`implement/rare-paths.md`: PR strategies, waiting states), go in a file beside `SKILL.md` that the skill names once and reads only at the step that needs it. A skill called by another skill or a subagent is pointed to by its absolute path.
- **Lanes** (docs/how-it-works.md → Lanes): a lane is the tickets one worker runs in order; lanes run in parallel, each in its own clone when a repo has two or more, and only tickets that change the same part of a file, share most of their code files with no parts named, or wait for each other, share one. One commit per ticket, even inside a lane. Workers run in the foreground (`run_in_background: false`) unless the orchestrator has independent work on other files, so no turn ends with a worker's edits uncommitted (a cloud session's Stop hook asks to commit them).
- **User-started skills** (`setup`; `update`; `migrate`; `version`; `wrap-up`; `unblock`; `audit`; `plugin-feedback`; and `implement`, `triage` and `refine`, which change GitHub or the repo in bulk or start long background sessions, so never on Claude's own judgment, optivem/claude-skills#408) set `disable-model-invocation: true`, so their description isn't loaded into every session. Only `create`, `help`, `workspace` (its trigger phrasing) and `commit` (Claude commits the work it was asked to do, so a session can finish it without handing back, optivem/claude-skills#482) stay model-invocable, and their descriptions are 250 characters or less. A skill that needs another reads its SKILL.md by path; none starts another through the Skill tool. A user-only mode of a model-invocable skill says in its text that it runs only when the user typed it.
- **Four main commands**: new workflow behaviour goes into `create` (getting work onto the board), `triage` (sorting the backlog), `refine` (getting tickets ready, the only one that asks about tickets) or `implement` (getting work off, asking nothing), usually as a supporting file, not as a new skill.
- **Kinds of ticket**: the plugin reads labels, so each kind works the same on org and personal repos. A **decision** (`decision`) waits on the user's judgment and is worked only in `/optivem:refine`'s single queue; a **spike** (`spike`, a Task) finds something out, is worked unattended by `/optivem:implement` (findings comment, then close, then follow-up tickets) and is never a decision topic; a **human** ticket (`human`) is an action only a person can do (`/optivem:unblock`). A skill that changes how one is handled changes all of `priority.sh`, `topics.sh`, `setup`, `create`, `implement`, `refine` (its `decisions.md`) and the README together.

## Develop

1. Clone the repo and edit skills, agents or config in place.
2. Try your changes without publishing, in one of two ways:
   - **One session:** `claude --plugin-dir <path-to-clone>` loads the plugin straight from the clone, alongside the installed one.
   - **As an install:** `/plugin marketplace add <path-to-clone>`, then `/plugin install optivem@claude-skills`. Remove the marketplace again afterwards so you go back to the GitHub one.
3. After each edit, run `/reload-plugins` in the session to pick it up.
4. Check the manifests and skills: `claude plugin validate .`

**Verification gate** (what a ticket must pass before its commit; `implement` and its workers run it): `claude plugin validate .`, `bash -n` on every changed script, and `bash scripts/tests/run.sh --changed`, which runs only the test files for the changed (and new) files, in parallel. The full suite (`bash scripts/tests/run.sh`, every `scripts/tests/*.test.sh` in parallel) runs in CI on every push (`.github/workflows/validate.yml`), and a failure there comes back through the next `implement` run's pipelines step (implement never waits on CI after a push, optivem/claude-skills#468). A test that scans a whole folder declares it with a `# Covers: <prefix>...` header line, so `--changed` picks it for any file there. The tests need locally: `bash`, `git`, `jq` 1.7 or later (jq 1.6 can't parse dates on Windows, so the date tests fail there; `preflight.sh` warns about it) and the `claude` CLI (for `claude plugin validate .`).

**Line endings**: on Windows the working tree may hold skill and doc files with CRLF endings while git stores LF, so an edit that matches several lines of text fails unless the file is read with universal newlines (e.g. Python `open(p, newline=None)`) or the CR is stripped first; write the file back with its own endings, and check the staged change with `scripts/diff-check.sh --cached`.

When you change a setting, update all four together: `config/schema.json`, `config/defaults.json`, the docs/settings.md, and the `setup` skill that detects and writes it. Run `bash scripts/config.sh` afterwards to check that the merged settings still look right.

## Publish

**The plugin's board intake**: users file improvement tickets (`improve.sh file`, label `from-users`) but usually can't write to this repo's board, so `improve.sh` can't add them itself. Keep the board's **Auto-add to project** workflow on (`<project url>/workflows`, filter `is:issue`, or at least `label:from-users`) so every filed ticket reaches the backlog.

Users install from the `main` branch on GitHub, so publishing means pushing a new version there.

1. Pull first with `bash scripts/gh-optivem.sh sync .` (or `/optivem:sync`), never a raw `git pull`: the plugin's guard blocks raw git, and the bump must start from the latest `main` (optivem/claude-skills#276).
2. Bump `version` in `.claude-plugin/plugin.json` ([semver](https://semver.org/)). The plugin is not in production yet, so there are no major bumps until the user says it is: a removed or renamed command or a breaking settings change bumps the minor version, as do new commands, flags or settings; anything else bumps the patch version. Never plan work for a future major version (e.g. `Not before: 3.0.0`). Claude Code caches each plugin by version, so a change pushed without a bump may not reach users.
3. Update the README (and `docs/`) if what users see changed (skills, settings, install steps).
4. Run `claude plugin validate .`. The evals are not run in CI on purpose, to avoid extra API costs. Before a release, run them locally with `ANTHROPIC_API_KEY=<key> claude plugin eval . --trust-plugin` (pay-per-use API billing, separate from the subscription; a few cents per run) and check every case scores 1.0; add a case under evals/<name>/ for each new core skill behaviour.
5. Commit and push to `main` (`/optivem:commit`). Put the version and the issue in the message, e.g. `Rename status role keys; v0.4.0 (optivem/claude-skills#7)`. A release that ships a migration (`scripts/migrations/`) names it in the message, e.g. `...; migration: status-labels`, so users know to run `/optivem:setup`.
6. Install the update yourself to check it, using the README's Update steps. If settings keys changed, run `/optivem:setup` to rewrite your settings files.

## Design principles

Every principle below serves the **Goal** at the top of the README. `/audit-goal` (maintainer tooling in this repo's `.claude/skills/`) checks the plugin against it.

- **Generic:** no hardcoded organisations, repositories or paths. Owner, board and workspace are derived at runtime; personal policies come from your own `CLAUDE.md`.
- **Issues are the source of truth:** work starts as a GitHub issue and progress lives in commits and issue checkboxes.
- **Autonomous by default:** questions up front, one hand-back at the end.
- **Deterministic work lives in gh-optivem; the plugin is the Claude wrapper:** anything that runs the same way every time and needs no Claude (GitHub queries, counting, board and pipeline reads, report and page generation) belongs in [gh-optivem](https://github.com/optivem/gh-optivem), where a person can run it by hand, it is tested in Go and it costs no tokens. This plugin wraps it and adds only what needs Claude: skills (judgment, questions, wording), hooks, guards, settings and version plumbing. A deterministic `scripts/*.sh` is a stopgap until its gh-optivem command exists (optivem/claude-skills#254 tracks the moves); new deterministic features go to gh-optivem first.

### Approvals: defaults and questions

Decided in optivem/claude-skills#64 and #94 (2026-12-05). A default is done without asking and listed in the skill's final summary, so you can review and reverse it.

| Action | Decision | Why |
|---|---|---|
| Creating issues: new tickets, sub-issues, follow-ups, a tracker for a blocker, Bugs for untracked pipeline failures, the `implement` tracking issue | Default | Reversible (close it); asking keeps you in the loop for no gain |
| Blocked-by and sub-issue links | Default | Reversible (remove the link) |
| Triage closes a ticket (done, duplicate, obsolete) | Ask, one question per ticket with the evidence; never a default, none in `--unattended` (optivem/claude-skills#377) | A wrong close silently removes real work from the backlog |
| Triage priorities (drift: the label follows your rank), refined tickets placed in the ready queue by priority, deleting plans of closed issues, creating missing plugin labels | Default (optivem/claude-skills#110, #111) | Reversible (relabel, drag, git revert); your existing rank is never moved |
| Closing as not planned (an issue not worth doing) | Asked | A product judgment |
| Sub-issue splits and refined issue bodies | Default | Reversible (edit history, close the sub-issue) |
| Closing a finished ticket (commits pushed, gate passed, every Done-when item verified), with a `Done in <sha>, released in <version>` comment; the tracking issue once every ticket is closed or listed for you | Default | Reversible (reopen); the gate and the comment carry the evidence |
| Closing a ticket with an unverified Done-when item (e.g. a live check that couldn't run), a split parent with open sub-issues, or one in a waiting status | Not done: listed under **Needs your attention** with the gap | It isn't finished yet |
| Closing a `human` ticket (an action only you can do) | Asked: it closes when you confirm with proof, per ticket, in `/optivem:unblock` | Only you know it's done |
| Closing a **decision** ticket (label `decision`) | Only in `/optivem:refine`'s single queue, on your answer; `implement` only warns | Its outcome is a finding or a decision, not a change a gate can verify |

Open design decisions are still asked up front, once: `/optivem:create` writes them onto the ticket with a recommendation and `/optivem:refine` asks them before the work starts; `/optivem:implement` asks nothing (optivem/claude-skills#115, #300).

**Kinds of ticket.** Besides the ordinary ticket (Bug, Feature, Task), there are three more: a **decision** (label `decision`, waits on your judgment), a **spike** (a Task with the label `spike`: find out, try, check or measure; Claude works it unattended in `/optivem:implement`, posts the findings as a comment and closes it, then files the follow-ups: a plain answer becomes a ready Feature or Task, a real judgment call becomes a `decision` ticket, and a spike for an existing ticket updates or unblocks that ticket instead of a duplicate; `/optivem:create` files it with a **Done when** naming the question, no time box; `/optivem:setup` creates the label; refine's queue does not list it) and a **human** ticket (below). Given a decision ticket by ref whose open questions name a check Claude can run, `/optivem:implement` files it as a `spike` sub-issue, works it in the same run and names it in the report; the decision ticket itself is never worked or closed.

**Decision tickets.** The `decision` label (formerly `discussion`: `priority.sh create` renames it in place, so its tickets keep it; the `Decide:` title prefix is the only one, optivem/claude-skills#534) marks tickets that wait on your judgment (a design question, a trade-off, a direction; a find-out or check is a spike instead). `/optivem:setup` creates it with the priority labels; `/optivem:create` adds it to every `Decide:` title and whenever the ticket asks a question rather than a change, and a question you ask Claude that is worth discussing (a design question, a trade-off, a direction; not a quick factual one) is filed as a `decision` ticket, with the answer as its first findings; `/optivem:triage` adds it, as a default, to open `Decide:` and research tickets that lack it. `/optivem:implement` never touches such a ticket: it warns at the start and in **Needs your attention** that N topics wait for you, and `/optivem:refine` is where they are researched, decided and closed, in one queue with the tickets it refines (no separate phase, no opening gate question). The label is the signal; a `Decide:` title without it counts too only in a run that skipped triage.

**Human tickets.** The `human` label marks an action only you can do (a secret, an account, a purchase, a setting in a web UI, a check by eye). `/optivem:create` and `/optivem:implement` file such a step as its own `human` ticket, with what to do and how to prove it, instead of a line in another ticket; triage adds the label, as a default, to open tickets that need it. Runs never close them; `/optivem:unblock` walks you through them one by one and closes each you confirm. `/optivem:setup` creates `human` and `deferred` with the priority labels (`scripts/priority.sh missing` lists them when absent).
