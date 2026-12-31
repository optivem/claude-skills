# implement: pipelines (step 1)

**Nothing new is built on a red trunk** (optivem/claude-skills#784). implement fixes no pipeline itself: while a pipeline in scope is red it starts no ticket and hands back naming `/optivem:fix-pipelines`, which pairs with the user until trunk is green (a fresh session for it keeps this run's context out of that work). Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`.

## List

The run log's `pipelines` row is written by `prework.sh --start --run-log` ([tracking.md](tracking.md) → **Run log**): don't log this step yourself.

The start-up already ran `pipeline-bugs.sh --scope-default --red -C <clone>...` once for every clone and every scope.json repo (`prework.sh --start`, its line `"clone":"*"`; the same list `/optivem:fix-pipelines` reads, so the two agree on what is red, optivem/claude-skills#826): read its lines from the start-up file, never call it again. One issue-list call, one monitor-run call and one runs call per repo, no log download. Lines:

- `<owner/repo>#<N> Pipeline red: <workflow>`: an open pipeline Bug (filed by the repo's pipeline-bug caller, `.github/workflows/pipeline-bug.yml`).
- `red <owner/repo> untracked <workflow name><TAB><run url>`: a red pipeline no open Bug names, read as the dashboard reads it (`gh optivem actions status`, optivem/claude-skills#791).
- `monitor <owner/repo> failed|unreadable ...` (optivem/claude-skills#618): the caller itself is broken, so an empty list there proves nothing.
- `missing <owner/repo> no clone at <path>`: a scope.json repo with no clone (read by name on main): never counted as green.
- Exit 1: a repo could not be read: never counted as green.
- `info <owner/repo> actions-disabled: pipelines not checked` (optivem/claude-skills#890): GitHub Actions is off for that repo. Not red: it never stops the run; list it once under **FYI** (the setup gate prints the same line).
- `info <owner/repo> waiting-runs-unread: <why>`: only the runs waiting for an approval could not be read. Not red either: list it once under **FYI**.

A repo without the caller: step 0's `warn pipeline-bug` line says so, with `/optivem:setup` as the fix.

## Red trunk gate

In every mode that runs this step (no arguments, `--repo`, `--label`, `--workspace`, a scope.json scope, `--loop`), and always over every scope.json repo too, whatever the run's scope (the exception to the **Scope** default, optivem/claude-skills#826): **any** Bug, `red`, `monitor`, `missing` or unread-repo line means trunk is red. Then stop here, before the pre-work checks, the tracking issue and any lane, and hand back at once ([end-of-run.md](end-of-run.md) → **Hand back**, only the items that apply):

- Verdict: *Trunk red: N pipelines in M repos; no new work until they are green.*
- **Needs your attention**: one line per red pipeline (`<owner/repo>`: `<workflow>`, the Bug ref or *no Bug yet* with the run link), per `monitor` line (with `/optivem:setup`), per unread repo.
- **Next**: `/clear`, then `/optivem:fix-pipelines` (with this run's scope flags, e.g. `--repo <name>` or `--workspace`).
- A script-started run (`OPTIVEM_RUN=script`): the **Cycle line** `optivem-cycle: no-progress`, so `morning.sh` stops instead of looping on a red trunk.

With `--ignore-pipeline` (below), trunk red does not stop the run. No red line: say *"no red pipelines"* and go on with step 2. Only named refs skip this step and so both gates: naming a ticket is the user's explicit choice, while a label only filters the queue (optivem/claude-skills#994).

## Setup gate

In the same modes, next to the red trunk gate (optivem/claude-skills#881): once every clone in scope has finished its sync, run `bash "$S/setup-gate.sh" --runs-dir <start file>.runs <clone dir>...` once, for all of them but those whose sync failed (they are out of the run already). `<start file>` is the start-up result file: it reads the pipeline runs the start-up saved there, so each repo's runs are read once (optivem/claude-skills#903). It decides with the same rules as the dashboard's **Setup** row: a missing or stale pipeline-Bug watcher (a workflow it does not watch), a missing Sonar watcher, missing labels, or a watcher that is disabled, failed its last run or has been silent for 7 days. Such a repo files no Bug for a red pipeline, so the red trunk gate can't be trusted there. Exit 0 (`setup ok`): go on. **Any other exit stops the run**, before the pre-work checks, the tracking issue and any lane, and hands back like a red trunk (both gates failing: one hand-back with both):

- Verdict: *Setup needed: N of M repos; no new work until they are set up.*
- **Needs your attention**: each `setup` line (the repo and what is wrong), `watcher` line (a watcher that is there but disabled, failing or silent, with the fix the line names: `/optivem:setup` can't repair it), `unread` line (the read that failed: never counted as set up) and `missing` line (no clone); exit 1: its message.
- **Next**: `/clear`, then the command of its `fix:` line (`/optivem:setup --repo <repo>` for one repo, `/optivem:setup` for several); with no `fix:` line (only `watcher`, `unread` or `missing` lines), the fix each line names, then `/optivem:implement` again; after a trunk red too, `/optivem:fix-pipelines` comes second, because a broken watcher hides red pipelines.
- A script-started run: the **Cycle line** `optivem-cycle: no-progress`.

`--ignore-pipeline` does not skip this gate: it ignores red pipelines only.

## `--ignore-pipeline`

`/optivem:implement --ignore-pipeline` (alias `--ignore-red`, optivem/claude-skills#880, #889) is the user's explicit choice to build on a red trunk (*"I know pipelines are failing, go on anyway"*). Trunk red then does not stop the run: say *"trunk red, ignored (--ignore-pipeline): N pipelines in M repos"* and go on with step 2. Nothing red is hidden:

- **Needs your attention** in the hand-back still lists every red pipeline, `monitor` line and unread repo, as the gate's lines above, with **Next** naming `/optivem:fix-pipelines`.
- **Run ticket**: once step 3 has opened it, record the override under its `## Decisions`: `bash "$S/issue-body.sh" <run ref> --decision "- Red trunk ignored (--ignore-pipeline): <owner/repo>: <workflow> (<Bug ref or run link>); ... (<date>)"`, one entry listing every red line.
- **A script-started run** (`OPTIVEM_RUN=script`) never ignores red: the flag is dropped with a FYI line (*"--ignore-pipeline ignored: script-started run"*), and the gate stops the cycle as above.

## `--pipelines`

`/optivem:implement --pipelines [--repo <name>]...` is kept for existing callers (optivem/claude-skills#695): read [../fix-pipelines/SKILL.md](../fix-pipelines/SKILL.md) and follow it with the same scope; nothing else of implement runs.
