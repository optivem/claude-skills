---
name: create-plan
description: Turn one big GitHub issue into a working plan file in its repo (outcomes first, then steps). Only when the issue can't be split into sub-issues. Normally called by /optivem:solve-issues, which runs the plan.
argument-hint: "<issue ref> [notes]"
---

Turn one **big** GitHub issue into a working plan file in its repo's `plans/`. A plan is the temporary working document for a big issue that can't be split into sub-issues up front (next steps depend on earlier findings, mid-work decisions need a log, or several repos must land together); it is deleted when the work is done. No code changes: this builds the plan, not the codebase.

## Modes

- **Called from `/optivem:solve-issues`** (the prompt says so; the normal case): ask nothing. Draft the plan with the decisions solve-issues settled in its up-front batch, commit it at once (the run's approval covers it), and return the plan path and the issue ref.
- **Direct** (`/optivem:create-plan <issue ref> [notes]`): if a plan for the issue exists, or the issue is small or splittable, say so and point to `/optivem:solve-issues <owner/repo>#<N>` instead. An idea with no issue goes to `/optivem:create-issue` first. Otherwise draft the plan the same way (one clarifying `AskUserQuestion` only if the issue is too vague to state outcomes), commit it, show its Outcomes and Open questions, and hand back *"Next: `/optivem:solve-issues <owner/repo>#<N>`"* (it settles the open questions and runs the plan). Never hand the user a plan path or a plan skill to run.

## Input

`$ARGUMENTS`: an issue ref (`#12`, `api#12`, `my-org/api#12`, or a URL), optionally followed by notes. A bare `#12` or `api#12` takes the owner from `git remote get-url origin`. Read the issue with `gh api repos/<owner/repo>/issues/<N> --jq '{title,body}'` and its comments with `gh api repos/<owner/repo>/issues/<N>/comments --jq '.[].body'`; its Why and Done when become the TL;DR and Outcomes. Don't scan the codebase unless the issue is too vague to draft outcomes from.

## Where

`$(git rev-parse --show-toplevel)/plans/<N>-<slug>.md` in the issue's repo (`mkdir -p` it), `<slug>` 3-6 kebab-case words of the topic. Other skills find a plan by that `<N>-` prefix and its `**Issue:**` line; if one exists, continue it rather than creating a second.

## Plan skeleton

Write it in one `Write`; later changes are targeted `Edit`s.

```markdown
# <YYYY-MM-DD HH:MM:SS UTC> — <Human-readable title>

**Issue:** <owner/repo>#<N>

## TL;DR

**Why:** <1-3 sentences: the problem.>
**End result:** <1-3 sentences: what is true once the plan is done.>

## Outcomes

- <observable result, not a task>

## ▶ Next executable step (resume here)

<The single next concrete unit: what to change, which files and commands, the gate to stop at, what it unblocks. For a linear plan, Step 1. If only design remains, say so.>

## Steps

- [ ] Step 1: <action>

## Open questions

- <anything unresolved; drop the section if none>
```

`**Issue:**`, `## TL;DR` (this exact shape) and `## ▶ Next executable step (resume here)` are mandatory: `/optivem:execute-plan` and `/optivem:solve-issues` key off them.

Steps, so the plan runs unattended:

- Each has a testable acceptance criterion ("done when `<command>` passes"), naming the target repo's gate from its `CLAUDE.md`.
- Self-contained (files, constraints, why; never "as discussed"), small, one checkable change each.
- Dependencies and ordering stated; non-goals and invariants listed.
- Open questions are settled before execution (solve-issues' up-front batch); workers never settle design forks.

`/optivem:execute-plan` removes each step when done and deletes the file (and an empty `plans/`) when none remain.

## Commit

Only the plan file, in its repo, as `Add plan: <title> (<owner/repo>#<N>)`: with the `commitCommand` setting (`CFG=$(bash "${CLAUDE_SKILL_DIR}/../../../scripts/config.sh" "$REPO_ROOT")`, `jq -r '.commitCommand // empty' <<<"$CFG"`) as `<cmd> --repo <repo> --yes --paths "<plan path>" "<message>"`, or, when it is null, `bash "${CLAUDE_SKILL_DIR}/../../../scripts/commit.sh" --repo "$REPO_ROOT" --paths "<plan path>" "<message>"`.
