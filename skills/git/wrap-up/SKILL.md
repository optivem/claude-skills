---
name: wrap-up
description: Wrap up work safely - stop background tasks, commit and push everything, leave Resume notes on each touched ticket, update active plans, and say whether it is safe to /clear.
disable-model-invocation: true
---

Wind the session down so the user can `/clear`, close the session or switch computers without losing anything: everything committed and pushed, every touched issue on the right board status with a **Resume notes** comment, every active plan current, and the command to resume. Run only when the user typed `/optivem:wrap-up` (never on your own). Running it is the user's consent for the comments and board moves below; everything else follows the `implement` rules.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"` (the shell resolves the `..`; shell state does not persist between calls), then call `bash "$S/<name>.sh"`. Formerly `/optivem:commit --stop` (renamed in optivem/claude-skills#151). Settings per repo (README → Settings): `bash "$S/config.sh" --get <key> <clone dir>`. Board steps go through `bash "$S/board.sh" -C <clone dir> move <owner/repo#N> <role>`; exit **3**, **4** or **5** means skip board steps for that repo (say so once). Issue reads and writes use REST (`gh api repos/...`).

## 0. Safety check (read-only, changes nothing)

Before anything else (optivem/claude-skills#282), find the dirty repos (step 1) and run `bash "$S/pause-check.sh" --gate "<the repo's gate from its CLAUDE.md>" <clone dir>...`. It prints one line per finding and exits 1 when something blocks: a rebase, merge or cherry-pick in progress, a commit or sync holding the clone's lock, unpushed commits whose push would fail (the upstream moved and they conflict), a red gate. It adds one judgment the script can't make: a worker (or background task) still mid-ticket, i.e. one that has not returned its result for the current ticket, blocks too. Another session's uncommitted files do **not** block: step 4 leaves them out and lists them.

On any block, print **"Not safe to wrap up: <reasons>"**, each reason with what would make it safe (for a worker: "wait for the worker on <owner/repo>#N to finish its ticket", with roughly how long it has left, judged from its brief and progress), and stop: no task stopped, no commit, no comment, no board move. When nothing blocks, go on; the rest is unchanged.

## 1. Find the work in flight## 1. Find the work in flight

- **Background tasks** this session started: background shells, agents (e.g. `issue-worker`), workflows and monitors.
- **Issues** worked this session: claimed, edited, committed against or named in a running worker's brief.
- **Active plans**: `plans/*.md` this session executed or edited (the 🤖 pickup marker).
- **Dirty repos**: every repo from `bash "$S/workspace.sh"` with `git -C <path> status --porcelain` output or commits ahead of its upstream.

## 2. Stop the background tasks

`TaskStop` each running task, then wait until every one reports stopped or finished. Collect each stopped worker's last state (what it finished, what it was doing). A worker stopped mid-edit leaves dirty files: they go through step 4 like any other change.

## 3. Update the issues and plans (before committing, so the edits ride along)

- **Issue body**: tick the finished Steps checkboxes (`PATCH`, checkboxes only).
- **Plan file**: refresh its `## ▶ Next executable step (resume here)` block to the real next unit, delete the items that are done, and remove the pickup marker line.

## 4. Commit and push every dirty repo

Per repo, run its verification gate (its `CLAUDE.md`) on the changes, then commit as the default mode of this skill does (the `commitCommand` setting, or `bash "$S/commit.sh"`) with `--repo <name> --yes --paths "<files>"` and a message `<summary> (<owner/repo>#N)` (`WIP: …` for unfinished work). Only commit changes this session made; list any others and leave them alone.

- **Gate fails**: ask the user **once**, for all such repos together: *commit anyway* (recommended only if the change is self-contained and the failure is known) or *leave it uncommitted*. Never commit red work to trunk silently. Left uncommitted: record the files and the branch in the Resume notes, and the verdict becomes "Not safe to /clear".
- **PR strategy on `main`** (commit exit 7): switch to the issue's branch (`issue-<N>-<slug>` or `feature/<N>-<slug>`) and commit there; no PR is opened.
- **Conflict** (exit 6) or any other failure: report it; the commit stays local and the verdict is "Not safe to /clear".

Afterwards each repo must be clean and not ahead of its upstream.

## 5. Resume notes and board status

For each issue, post one comment (`gh api repos/<owner/repo>/issues/<N>/comments -F body=@<file>`):

```
**Resume notes** (<hostname>, <date -u +%Y-%m-%dT%H:%M:%SZ>)
- Done: <what is finished, with commit SHAs>
- Left: <what remains>
- Next step: <the single next concrete action: files, commands, the gate>
- Uncommitted: <files> on <branch> in <repo> on <hostname>   (only if any)
Resume with `/optivem:implement <owner/repo>#<N>`.
```

Then its board status: **partly done** stays `inProgress`; **nothing started** goes back to `ready` and is unassigned (`gh api -X DELETE repos/<owner/repo>/issues/<N>/assignees -f 'assignees[]=<login>'`); **done** (pushed, gate passed, every Done-when item verified) is closed per `implement` → Auto-close; one with an unverified item stays open, under Needs your attention with the gap. If a comment can't be posted, put the notes in the summary instead and give the "Not safe to /clear" verdict.

## 6. Summary

In the Report format ([shared-rules.md](../../issues/shared-rules.md)), **FYI**:

1. **Verdict**: **"Safe to /clear"**, or **"Not safe to /clear: <reason>"** (uncommitted or unpushed work, a failed comment, a task that would not stop).
2. **Needs your attention**: what the user must do before clearing (uncommitted files, a conflict), or *nothing*.
3. **FYI**: per issue: status, commits, the next step.
4. The resume command: `/optivem:implement <owner/repo>#<N> [...]`, issues only (an issue with a plan resumes through it).
