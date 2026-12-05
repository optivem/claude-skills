---
name: create-plan
description: Turn one big GitHub issue into a working plan file in the issue's repo (outcomes first, steps below), then discuss and refine it in place with the user, committing only on confirmation. Use only when a big issue can't just be split into sub-issues - next steps depend on what earlier steps find, decisions mid-work need a running log, or changes in several repos must land together. Normally called by /optivem:solve-issues, which then runs the plan in the same run; other big issues are split there, and small ones go straight to it.
argument-hint: "<issue ref> [notes]"
---

Turn one **big** GitHub issue into a working plan file, then discuss it with the user and refine the plan in place. Work is tracked in issues; a plan exists only as the temporary working document for a big issue that is being actively worked on (multi-session, multi-repo, or decisions to record as you go), and is deleted when the work is done. Creates the file from the issue, leads with the outcomes (goals + what you get), fills in steps below, and only commits when the user confirms. No code changes — this builds the *plan*, not the codebase.

## When to use which plan command

- `/optivem:create-issue` — you have an **idea, a bug or a hand-off**: it becomes an issue, not a plan. Start there.
- `/optivem:solve-issues` — implement **small** issues directly from the issue, with no plan file; a big issue is split into sub-issues there by default.
- `/optivem:create-plan` (this one) — a **big issue** is about to be worked on and needs a working plan: its next steps depend on what earlier steps find, mid-work decisions need a running log, or changes in several repos must land together. Creates the file, then iterates with you. Outputs a new `plans/*.md` in the **issue's repo**.
- `/optivem:execute-plan` — **implement** an existing plan (code changes + commits). Normally called by `/optivem:solve-issues`, which continues an issue's plan.
- `/optivem:coordinate-plans` — several plans are in flight; work out their dependencies, conflicts and which can run in parallel.

If the user invoked `/optivem:create-plan` but a plan file for this issue already exists, point that out and offer to continue discussing it here, or to work it with `/optivem:solve-issues <owner/repo>#<N>` (which continues the plan and settles its open questions up front). If the issue is small, or big but splittable into sub-issues that each ship alone (none of the three cases above), recommend `/optivem:solve-issues` instead of a plan.

## Input

`$ARGUMENTS` is an issue ref (`#12`, `api#12`, `my-org/api#12`, or a URL), optionally followed by notes. Read it with `gh api repos/<owner/repo>/issues/<N> --jq '{title,body}'` and `gh api repos/<owner/repo>/issues/<N>/comments --jq '.[].body'`; its Why / Done when become the plan's TL;DR and Outcomes. For a bare `#12` or `api#12`, derive the owner at runtime from `git remote get-url origin`.

If `$ARGUMENTS` is an idea with no issue, don't write a plan for it: run `/optivem:create-issue` first (recommend this), then come back with the issue ref. If no argument is given, ask for the issue in one line.

**Called from `/optivem:solve-issues`** (the prompt says so): ask nothing, and skip the discussion and the commit question. Draft the plan with the decisions solve-issues settled in its up-front batch (its open questions were asked there), commit it at once (`Add plan: <title> (<owner/repo>#<N>)`, the run's approval covers it), and return the plan path and the issue ref to solve-issues, which runs it in the same run.

## Where the plan is saved

Plans live in the **issue's repo's own `plans/` directory** (normally the repo of the working directory this chat is in), *not* a hardcoded central repo. A plan about a repo's code belongs with that code, so it travels with the repo and is found by anyone working there. Named `<N>-<slug>.md`, where `<N>` is the issue number, so a closed issue's plan is found by name. The issue number wins over any other plan-naming convention the repo's `plans/` uses.

Resolve the path dynamically (never hardcode):
```bash
REPO_ROOT="$(git rev-parse --show-toplevel)"
PLANS_DIR="$REPO_ROOT/plans"
mkdir -p "$PLANS_DIR"   # plans/ may not exist yet in this repo
ls "$PLANS_DIR"/<N>-*.md 2>/dev/null; grep -l "^\*\*Issue:\*\* <owner/repo>#<N>$" "$PLANS_DIR"/*.md 2>/dev/null
```

**Existing plan first.** If `plans/<N>-*.md` already exists, continue that plan instead of creating a second one. An older plan for the issue under another name (found by its `**Issue:**` line) is continued too, after renaming it to `<N>-<slug>.md` (`git mv`); there is no bulk rename of other plans.

Derive `<slug>` from the idea: 3–6 kebab-case words capturing the topic (e.g. `add-dark-mode-toggle`). Don't ask the user to approve the filename — derive it, state it, and move on. The user can rename later.

## Plan structure

The file leads with outcomes and puts steps below. Use this skeleton:

```markdown
# <YYYY-MM-DD HH:MM:SS UTC> — <Human-readable title>

**Issue:** <owner/repo>#<N>

## TL;DR

**Why:** <1–3 sentences — the problem/motivation behind the idea.>
**End result:** <1–3 sentences — what is true once the plan is fully executed.>

## Outcomes

What we get out of this — the goals and deliverables:

- <concrete outcome 1 — observable, not a task>
- <concrete outcome 2>
- ...

## ▶ Next executable step (resume here)

<The single next concrete, executable unit of work — grounded enough that a fresh run continuing this plan (from `/optivem:solve-issues <owner/repo>#<N>`) can act without re-deriving it: what to change, which files/commands, the gate to stop at, and what it unblocks. For a simple linear plan this just restates Step 1. For a multi-session or coordination plan it names the specific next move. If only design/planning remains (not a mechanical edit), say so explicitly and point at the plan to draft/refine — so the next run refines the plan instead of hunting for edits.>

## Steps

- [ ] Step 1: <action>
- [ ] Step 2: <action>
- ...

## Open questions

- <anything unresolved that the discussion still needs to settle>
```

- **`**Issue:**`** is mandatory: the plan is the working document for that issue, and the issue stays the source of truth.
- **`## TL;DR`** is mandatory and goes first: it tells a reader what the plan is for at a glance, and `/optivem:execute-plan` keys off this exact block.
- **`## Outcomes`** is the user's headline ask: goals and what you walk away with, stated as results ("dark mode persists across reloads"), not tasks ("add a toggle"). This is what the user reviews first.
- **`## ▶ Next executable step (resume here)`** is the internal **resume marker**: `/optivem:solve-issues <owner/repo>#<N>` reads it to continue the plan, so the user never handles the plan file and needs no custom prompt. It always names the *single* next concrete unit, fully grounded. `/optivem:execute-plan` keeps it current (replaces it as each unit completes). Mandatory on every plan; for a trivial linear plan it can simply mirror the first open Step.
- **`## Steps`** is the how. Keep steps coarse at creation time; the discussion sharpens them.
- Drop **`## Open questions`** if there are none.

### Authoring rules for steps (so any plan can run unattended)

- Each step has a testable acceptance criterion ("done when `<command>` passes" / "file X contains Y"); no vague steps.
- Self-contained: name files, constraints and the why; never "as discussed".
- Small and independently verifiable: one checkable change per step.
- State dependencies and ordering between steps explicitly (dependent run sequentially, independent with disjoint files may run in parallel).
- Include non-goals and invariants (what must not change).
- Name the verification gate: read the target repo's `CLAUDE.md` for its build/test gate and rules, and reference that gate in the acceptance criteria.
- Resolve open questions before execution (here, or in `/optivem:execute-plan`'s pre-flight); workers never settle design forks.

### Plan lifecycle

As the plan is executed, each step is removed from the plan once it is done (progress lives in commits and the issue, not in a growing list of ticked boxes). When the plan has no steps left, the plan file is deleted, and the `plans/` directory is deleted too if it is then empty. Then propose closing the issue.

## Phase 1 — Draft from the idea

1. Read the issue (and the notes in `$ARGUMENTS`). Do **not** scan the codebase or run other tools unless the issue is too vague to draft outcomes from — creating the skeleton should be cheap. If the idea is genuinely ambiguous, ask **one** clarifying question (via `AskUserQuestion`), then draft.
2. Write the skeleton above to `$PLANS_DIR/<N>-<slug>.md` in **one `Write`**. Fill in TL;DR, Outcomes, and a first coarse pass at Steps. Mark anything you inferred (rather than the user stated) in `## Open questions` so it surfaces for discussion.
3. Show the user the **Outcomes** and **Open questions** in chat (not the whole file) and invite discussion: *"Drafted `<filename>`. Here's what I think you get out of it — what's off?"*

## Phase 2 — Discuss & refine (token-efficient)

This is a conversation. The user reacts; you adjust the plan. **Edit strategy matters for token cost:**

- **Hold fluid changes in the conversation; write through only when a point settles.** While a section is still churning (the user is thinking out loud, changing their mind), keep the working state in the chat — do **not** Edit the file on every exchange. The moment a decision is firm, apply **one targeted `Edit`** for just that section.
- **Always `Edit`, never re-`Write`.** Once the skeleton exists, every change is a surgical `Edit` of the affected lines — `Edit` sends only the diff; re-`Write` resends the whole file (~50× the tokens for a small change). Even several `Edit`s beat one full rewrite.
- **Batch settled changes per turn.** If a single reply from the user settles three things, apply them as a few `Edit`s in that turn — don't spread them across turns, and don't wait until the very end to write everything (a mid-discussion interruption would lose it).
- **Move resolved open questions** out of `## Open questions` and into the relevant Outcome/Step as they're answered.

The net rule: *don't rewrite the file on every message, and don't defer all writes to one giant update at the end — write each chunk through the moment it's settled, as a targeted `Edit`.*

Keep iterating until the user signals the plan is good ("looks right", "that's it", "done").

## Phase 3 — Commit (only on confirmation)

When the user signals the plan is ready, **do not commit automatically.** Ask:

> Plan ready. Commit `<filename>` to the `<current repo>` repo? (yes / not yet)

- **yes** → commit only the current repo (the one the plan file lives in), scoped to the plan file. Use the `commitCommand` setting from the plugin settings (see the plugin README → Settings) if it is non-null:
  ```bash
  REPO_ROOT="$(git rev-parse --show-toplevel)"
  REPO="$(basename "$REPO_ROOT")"
  CFG=$(bash "${CLAUDE_SKILL_DIR}/../../../scripts/config.sh" "$REPO_ROOT")
  COMMIT_CMD=$(jq -r '.commitCommand // empty' <<<"$CFG")
  $COMMIT_CMD --repo "$REPO" --yes --paths "<plan file path, relative to the repo root>" "Add plan: <human-readable title>"
  ```
  Otherwise use plain git:
  ```bash
  OPTIVEM_ALLOW_RAW_GIT=1 git -C "$REPO_ROOT" add -- "<plan file path>" && git -C "$REPO_ROOT" commit -m "Add plan: <human-readable title>" && git -C "$REPO_ROOT" pull --rebase && git -C "$REPO_ROOT" push
  ```
- **not yet** → leave the file uncommitted and stop. Mention the user can run `/optivem:commit` later, or resume refining.

## Rules

- **No code changes.** This command produces a plan file only. If the discussion surfaces work, capture it as a Step — don't implement it here. Hand back the issue ref: *"Next: `/optivem:solve-issues <owner/repo>#<N>`"* (it runs the plan). Never hand the user a plan path or a plan skill to run.
- **Outcomes first, steps second.** The file must lead with TL;DR + Outcomes. Steps live below. Don't bury the goals under a task list.
- **TL;DR block is mandatory and exact.** Use the `## TL;DR` / **Why** / **End result** shape verbatim so the rest of the plan tooling can read it.
- **`## ▶ Next executable step (resume here)` block is mandatory.** Every plan carries it so `/optivem:solve-issues <owner/repo>#<N>` can resume it. Ground it enough to act on without re-derivation; for a trivial linear plan it may just mirror Step 1.
- **Write the skeleton once, then `Edit`.** One `Write` to create the file; every later change is a targeted `Edit`. Never re-`Write` the whole file to make a small change.
- **Write through settled chunks; don't batch-to-the-end.** Apply each firm decision as an `Edit` when it settles — so an interruption can't lose work — but don't thrash the file on still-fluid discussion.
- **Don't commit without confirmation.** Phase 3 is an explicit gate. Scope the commit to the current repo only (the one the plan file lives in).
- **Current repo, not a central one.** Save the plan in the current repo's `plans/` dir (`$(git rev-parse --show-toplevel)/plans`), never a hardcoded central plans folder. The plan lives with the code it concerns.
- **Dynamic paths only.** Resolve the repo root at runtime; never hardcode a local path. The filename starts with the issue number, never a timestamp.
- **One plan per issue, and only for a big issue.** Ideas and small work go into issues (`/optivem:create-issue`, `/optivem:solve-issues`), never into a plan.
