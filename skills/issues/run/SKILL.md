---
name: run
description: One session for the whole flow - triage the backlog, refine the top tickets with you, then implement them, without /clear between. Stage work stays out of this session. Takes --repo (repeatable), --workspace or nothing.
argument-hint: "[--repo <name>... | --workspace]"
---

Run triage, then refine, then implement in **one session**, so `/clear` is never needed between them. This skill only coordinates: each stage keeps its own rules, in its own skill, and none of them is restated here. The session talks to the user only where a person is needed (a stage's questions).

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"` (the shell resolves the `..`; shell state does not persist between calls), then call `bash "$S/<name>.sh"`. Reports and hand-backs follow the [shared rules](../shared-rules.md) (**Report format**, **Stage prefix and Next line**).

**Version first**: follow [version-first.md](../../maintenance/version/version-first.md); the new copy's file to follow is `<path>/skills/issues/run/SKILL.md`.

## Scope

The same as the stages: nothing (the current repo), `--repo <name>` or `--workspace`; pass it unchanged to every stage below. Until optivem/claude-skills#376, triage and refine take a single `--repo`, so a run takes one `--repo` (or none, or `--workspace`); several `--repo` arrive with #376.

## Run

1. **Triage**: follow `${CLAUDE_SKILL_DIR}/../triage/SKILL.md` (its **Run**), whose classify step already runs in a read-only subagent, so only its report and questions enter this session. Ask its questions as it says. The stage skills' own **Next** lines are not shown: this skill's hand-back gives the one **Next** line.
2. **Refine**: follow `${CLAUDE_SKILL_DIR}/../refine/SKILL.md` (its **Steps**) for the top backlog tickets triage ranked (its **Next up for refine**), with its pre-flight in a read-only subagent (its step 3), so only the report and the questions enter this session. Ask the questions **one by one**, as `/optivem:refine` does, then apply and move the ready tickets. Implement works the **whole** ready queue, which may also hold tickets readied earlier, not only those refined in this run.
3. **Implement**, only when the ready queue holds a ticket after refine (none: say so and stop here, with the hand-back), in a **fresh background session**, never in this one, so its work does not grow this session: start `bash "$S/morning.sh" -C <clone dir> <scope args>` with the Bash tool's `run_in_background: true` (it runs `/optivem:implement` in its own `claude -p` sessions, cycle after cycle until done, with turn and budget limits; the `maxCycles` setting caps the cycles). Remember its log path (`optivem: cycle N ... log: <path>`) and never read the log into this session. Its tracking issue is named by the `optivem-tracking:` line in the log (`grep` it, nothing else).
4. **Meanwhile**: do not wait idle. While the background command runs, repeat step 2 for the **next batch** of backlog tickets (the next `refineLimit` after the ones just refined; triage's **Next up for refine** gives them), asking the user its questions one by one. Tickets made ready join the running implement queue when its next cycle starts (each cycle re-reads the ready queue; `morning.sh` runs further cycles while work is left), otherwise the next run takes them. Stop refining when the backlog has no workable ticket left or the user says so.
5. **Status**: this session receives only **one line per ticket**: when the background command ends (or on the user's ask), read the tracking issue's checklist (`gh api repos/<owner>/<repo>/issues/<N> --jq .body | grep -E '^[[:space:]]*- \[[ x]\]'`) and print each ticket as `<ref> - done | parked | waiting`, then the final hand-back below. A failed or stopped run (a non-zero exit, `no-progress`) is a line in Needs your attention with its log path.
   **A ticket parked mid-run** needs the user, who may have walked away: whenever the status is read (between two refine questions as well, using the same one call), a ticket newly parked is reported **twice**: a chat line `Parked: <ref> - <reason>` at once, and one `PushNotification` with the same text (the tool unavailable: say so in the chat line, never skip it silently). Each parked ticket is reported once, and goes under Needs your attention in the hand-back.
6. **Hand back** in the Report format: the Verdict; **Needs your attention** (what each stage left for the user); **FYI** (one line per stage: what it did).
