# implement: pipelines (step 1)

Keep the pipelines green: red pipelines are worked before the queue. The read-only view of the same check is `/optivem:board`. Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`; settings: `bash "$S/config.sh" --get <key>`.

## Check

Run `bash "$S/actions-status.sh" [--repo <owner/repo|path>]` (`--workspace`: without `--repo`; a scope.json scope: once with `--repo` per repo of `workspace.sh --scope`, since the script has no `--scope`). With the `actionsStatusCommand` setting non-null it runs that command with a 60 s limit (single-repo mode: as `<command> --repo <repo>`, so it does not scan the workspace; the command must accept `--repo`, preflight warns when it does not) and keeps its output; on a timeout or a failure it prints one line on stderr (report it once under FYI) and gives `actions.sh`'s output instead. After a custom command's output, run the `actions.sh` form below with `--repo` once per failing repo for the runs and their tracking. With the setting null it is `actions.sh`:

`bash "$S/actions.sh" [--repo <owner/repo|path>]` (`--workspace`: without `--repo`; REST, the workspace is `workspace.sh`'s list). It prints per repo `pass`, `none` (no workflows) or `error`, per workflow whose newest run waits for an environment approval a `waiting` line (name, commit, run id, URL, environment, hours waited, `overdue` past 24 h; a run pending behind it is blocked by it and not listed; never reported as a failure from an older run), and per failing workflow (latest run on the default branch, or, when that is older than 14 days, the newest completed run on any ref but a pull request's; a failing run older than 14 days gets `stale <N>d`: the failure may be long gone) its name, commit, run id, URL and `tracked <#N,…> <tier>` or `untracked`: the open issues covering it, only the best non-empty tier: `run` (run id anywhere in the issue), else `title` (the workflow's file name or display name in the title), else `body-weak` (a mere mention in the body, e.g. of the workflow name: weak, check the issue is really about this failure), else `error` (a failing test or error line from `--log-failed` in the issue; also weak: check they are really about this workflow). Issue comments count, and for an orchestrator `run` also matches the inner runs it dispatched (an inner run id in the issue). When the repo's own issues do not cite the run id, one more search looks for it across the workspace's other repos (the repo's own people only): a hit there is `tracked <owner/repo#N> run`, the fix belongs to that ticket (e.g. the failing workflow builds code from a template repo), so the run joins it instead of filing a duplicate Bug. `untracked search-failed` or `untracked cross-repo-unchecked` means a search itself failed (rate limit, no access; the cause is on stderr): the failure may well be tracked, so it is not filed; list it under Needs your attention with the stderr cause, to re-check.

A `waiting` line past 24 h (`overdue`) goes under Needs your attention in the report (run link, environment, approval is the user's): it is not a red pipeline and nothing is filed.

The check can be slow in a busy workspace: `actions-status.sh` bounds a custom `actionsStatusCommand` at 60 s; run any other long `actions.sh` scan with a timeout (e.g. `timeout 120`) or in the background and carry on, never block the run on it.

For each failure, get the details with `bash "$S/repo.sh" run-log <owner>/<repo> <id>` (`--errors`: only the error lines) and keep the relevant lines.

## Tracked or not

Check each `tracked` hit (same workflow; same run id or error) and list each failure as "already tracked: `<owner/repo>#N`" or "untracked". A tracked failure is never filed again; its ticket joins the run's scope.

## File the untracked ones (a default, no question)

File each untracked failure straight away as a Bug with `/optivem:create --defer-questions <run URL>` (its Failures section: run link, failing job and step, error tail; it lands in the repo board's intake). List them in the step 4 printout under the defaults and in the hand-back.

## Into the run

Put the failure tickets (filed or tracked) at the head of the solve order, ahead of the queue (a default: keep pipelines green; a Bug this step files counts as refined). Each is root-caused before it is fixed (Work → Diagnose a Bug first). Send a **failure** notification per red pipeline.

Report which repos pass, which fail and which have no workflows, with the workflow name, the triggering commit and the error per failure.
