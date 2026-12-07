# implement: pipelines (step 1)

Keep the pipelines green: red pipelines are worked before the queue. The read-only view of the same check is `/optivem:status`. Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"` (the shell resolves the `..`; shell state does not persist between calls), then call `bash "$S/<name>.sh"`; settings: `bash "$S/config.sh" --get <key>`.

## Check

Run `bash "$S/actions-status.sh" [--repo <owner/repo|path>]` (`--workspace`: without `--repo`). With the `actionsStatusCommand` setting non-null it runs that command with a 60 s limit (single-repo mode: as `<command> --repo <repo>`, so it does not scan the workspace) and keeps its output; on a timeout or a failure it prints one line on stderr (report it once under FYI) and gives `actions.sh`'s output instead. After a custom command's output, run the `actions.sh` form below with `--repo` once per failing repo for the runs and their tracking. With the setting null it is `actions.sh`:

`bash "$S/actions.sh" [--repo <owner/repo|path>]` (`--workspace`: without `--repo`; REST, the workspace is `workspace.sh`'s list). It prints per repo `pass`, `none` (no workflows) or `error`, and per failing workflow (latest run on the default branch) its name, commit, run id, URL and `tracked <#N,…> <tier>` or `untracked`: the open issues covering it, only the best non-empty tier: `run` (run id anywhere in the issue), else `title` (the workflow's file name or display name in the title), else `body` (a mention in the body), else `error` (a failing test or error line from `--log-failed` in the issue; the weakest matches: check they are really about this workflow). Issue comments count, and for an orchestrator `run` also matches the inner runs it dispatched (an inner run id in the issue).

For each failure, get the details with `gh run view <id> -R <owner>/<repo> --log-failed` and keep the relevant lines.

## Tracked or not

Check each `tracked` hit (same workflow; same run id or error) and list each failure as "already tracked: `<owner/repo>#N`" or "untracked". A tracked failure is never filed again; its ticket joins the run's scope.

## File the untracked ones (a default, no question)

File each untracked failure straight away as a Bug with `/optivem:create --defer-questions <run URL>` (its Failures section: run link, failing job and step, error tail; it lands in the repo board's intake). List them in the step 4 printout under the defaults and in the hand-back.

## Into the run

Put the failure tickets (filed or tracked) at the head of the solve order, ahead of the queue (a default: keep pipelines green; a Bug this step files counts as refined). Each is root-caused before it is fixed (Work → Diagnose a Bug first). Send a **failure** notification per red pipeline.

Report which repos pass, which fail and which have no workflows, with the workflow name, the triggering commit and the error per failure.
