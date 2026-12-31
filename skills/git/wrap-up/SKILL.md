---
name: wrap-up
description: Wrap up work safely before you stop - stop background tasks, commit and push everything, leave Resume notes on each touched ticket, and say whether it is safe to /clear.
disable-model-invocation: true
---

Wind the session down so the user can `/clear`, close the session or switch computers without losing anything: everything committed and pushed, every touched issue on the right board status with a **Resume notes** comment and its finished steps ticked, and the command to resume. Run only when the user typed `/optivem:wrap-up` (never on your own). Running it is the user's consent for the comments and board moves below; everything else follows the `implement` rules.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`. Formerly `/optivem:commit --stop`. Settings per repo (docs/settings.md): `bash "$S/config.sh" --get <key> <clone dir>`. Board steps go through `bash "$S/gh-optivem.sh" tickets -C <clone dir> move <owner/repo#N> <role>`; exit **5** means skip board steps for that repo (say so once). Issue reads and writes use REST (`gh api repos/...`).

## 0. Drain, then the safety check

**Drain a running implement run** (an `/optivem:implement` run in this session with a worker still mid-ticket), instead of blocking on it: start no new lane, worker or ticket; tell each running worker (`SendMessage`) to finish and commit its current ticket only and skip the rest of its lane; wait for their results through their completion notifications (no polling loop). A worker with no result after 30 minutes is stopped as in step 2 (its dirty files go through step 4, its ticket gets Resume notes). Then verify and close what they finished (`implement` → **Gate** and **Auto-close**, pushing first as its **Lanes** says), and return every ticket not started to ready, unassigned (`bash "$S/issue.sh" unclaim <owner/repo>#<N> --run <run id>`). Then go on below; the resume command (step 6) names the tickets not started.

**Safety check** (read-only, changes nothing): find the dirty repos (step 1) and run `bash "$S/wrap-up-check.sh" --gate "<the repo's gate from its CLAUDE.md>" <clone dir>...`. It prints one line per finding and exits 1 when something blocks: a rebase, merge or cherry-pick in progress, a commit or sync holding the clone's lock, unpushed commits whose push would fail (the upstream moved and they conflict), a red gate. It adds one judgment the script can't make: a background task still mid-ticket outside an implement run (which the drain finished), i.e. one that has not returned its result for the current ticket, blocks too. Another session's uncommitted files do **not** block: step 4 leaves them out and lists them.

On any block, print **"Not safe to wrap up: <reasons>"**, each reason with what would make it safe (for a worker: "wait for the worker on <owner/repo>#N to finish its ticket", with roughly how long it has left, judged from its brief and progress), and stop: no task stopped, no commit, no comment, no board move. When nothing blocks, go on; the rest is unchanged.

## 1. Find the work in flight

- **Background tasks** this session started: background shells, agents (e.g. `implementer`), workflows and monitors.
- **Issues** worked this session: claimed, edited, committed against or named in a running worker's brief.
- **Dirty repos**: every repo in scope (**Scope first** ([shared-rules.md](../../issues/shared-rules.md) → **Scope**: resolve with `scope.sh --missing`, clone the missing repos (step 2), report the source, *N of M repos* and missing clones): the current repo (or the repos of its own scope.json when it has one), or with `--scope` the scope.json repos when that file exists (optivem/claude-skills#526, #810, #833); no pull step, step 4 syncs) with `git -C <path> status --porcelain` output or commits ahead of its upstream. Print one line naming each dirty repo of `bash "$S/workspace.sh"` outside the scope: *not committed (outside scope): <repos>*; they are left alone.

## 2. Stop the background tasks

`TaskStop` each running task, then wait until every one reports stopped or finished. Collect each stopped worker's last state (what it finished, what it was doing). A worker stopped mid-edit leaves dirty files: they go through step 4 like any other change.

## 3. Tick the finished steps

Tick each finished step of the ticket's `## Steps` checklist (`bash "$S/issue-body.sh" <owner/repo>#<N> --tick "<step text>"`).

## 4. Commit and push every dirty repo

Per repo, run its verification gate (its `CLAUDE.md`) on the changes, then commit with the command `bash "$S/gh-optivem.sh" commit-cmd <clone>` prints (the `commitCommand` setting, or `gh optivem commit`), run as printed with `--paths "<files>"` behind it and a message `<summary> (<owner/repo>#N)` (`WIP: …` for unfinished work). Only commit changes this session made; list any others and leave them alone.

- **Gate fails**: ask the user **once**, for all such repos together: *commit anyway* (recommended only if the change is self-contained and the failure is known) or *leave it uncommitted*. Never commit red work to trunk silently. Left uncommitted: record the files and the branch in the Resume notes, and the verdict becomes "Not safe to /clear".
- **PR strategy on `main`** (commit exit 7): switch to the issue's branch (`issue-<N>-<slug>` or `feature/<N>-<slug>`) and commit there; no PR is opened.
- **Conflict** (exit 6): resolve it as [Conflicts](../../issues/shared-rules.md) says, then go on. One that must be asked about, or any other failure: report it; the commit stays local and the verdict is "Not safe to /clear".

Afterwards each repo must be clean and not ahead of its upstream.

## 5. Resume notes and board status

For each issue, post one comment (`bash "$S/issue.sh" comment <owner/repo>#<N> <file>`):

```
**Resume notes** (<hostname>, <date -u +%Y-%m-%dT%H:%M:%SZ>)
- Done: <what is finished, with commit SHAs>
- Left: <what remains>
- Next step: <the single next concrete action: files, commands, the gate>
- Uncommitted: <files> on <branch> in <repo> on <hostname>   (only if any)
Resume with `/optivem:implement <owner/repo>#<N>`.
```

Then its board status: **partly done** stays `inProgress`; **nothing started** goes back to `ready` and is unassigned (`bash "$S/issue.sh" unclaim <owner/repo>#<N> --run <run id>`); **done** (pushed, gate passed, every Done-when item verified) is closed per `implement` → Auto-close; one with an unverified item stays open, under Needs your attention with the gap. If a comment can't be posted, put the notes in the summary instead and give the "Not safe to /clear" verdict.

## 6. Summary

In the Report format ([shared-rules.md](../../issues/shared-rules.md)), **FYI**:

1. **Verdict**: **"Safe to /clear"**, or **"Not safe to /clear: <reason>"** (uncommitted or unpushed work, a failed comment, a task that would not stop).
2. **Needs your attention**: what the user must do before clearing (uncommitted files, a conflict), or *nothing*.
3. **FYI**: per issue: status, commits, the next step.
4. The resume command: `/optivem:implement <owner/repo>#<N> [...]`, issues only (after a drain: the tickets not started, and the tracking issue ref).
