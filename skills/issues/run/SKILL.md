---
name: run
description: One session for the whole flow - triage the backlog, refine the top tickets with you, then implement them, without /clear between. Stage work stays out of this session. Takes --repo (repeatable), --workspace or nothing.
argument-hint: "[--repo <name>... | --workspace]"
---

Run triage, then refine, then implement in **one session**, so `/clear` is never needed between them. This skill only coordinates: each stage keeps its own rules, in its own skill, and none of them is restated here. The session talks to the user only where a person is needed (a stage's questions).

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"` (the shell resolves the `..`; shell state does not persist between calls), then call `bash "$S/<name>.sh"`. Reports and hand-backs follow the [shared rules](../shared-rules.md) (**Report format**, **Stage prefix and Next line**).

**Version first**: follow [version-first.md](../../maintenance/version/version-first.md); the new copy's file to follow is `<path>/skills/issues/run/SKILL.md`.

## Scope

The same as the stages: nothing (the current repo), a repeatable `--repo <name>`, or `--workspace`. Pass it unchanged to every stage below.

## Run

1. **Triage**: follow `${CLAUDE_SKILL_DIR}/../triage/SKILL.md` (its **Run**), whose classify step already runs in a read-only subagent, so only its report and questions enter this session. Ask its questions as it says.
2. **Refine**: follow `${CLAUDE_SKILL_DIR}/../refine/SKILL.md` (its **Steps**) for the top backlog tickets triage ranked (its **Next up for refine**), with its pre-flight in a read-only subagent (its step 3), so only the report and the questions enter this session. Ask the questions **one by one**, as `/optivem:refine` does, then apply and move the ready tickets.
3. **Implement**: follow `${CLAUDE_SKILL_DIR}/../implement/SKILL.md` for what refine made ready (and was ready before).
4. **Hand back** in the Report format: the Verdict; **Needs your attention** (what each stage left for the user); **FYI** (one line per stage: what it did). Nothing ready after refine: say so and stop; never implement tickets the user did not see refined.
