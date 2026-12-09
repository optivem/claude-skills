# Tracking issue and notifications

<!-- Part of implement: read only at the step that needs it (step 3); SKILL.md points here (optivem/claude-skills#554). -->

## Tracking issue

One issue per run, titled `Implement run <YYYY-MM-DD>`: the body's first line is `Last audit: <YYYY-MM-DD | never> (/optivem:audit, which looks for Claude Code features the workflow doesn't use yet; offered monthly)` (the explanation answers what the line means; `issue.sh last-audit` reads only the `Last audit: <date | never>` prefix, optivem/claude-skills#519), carried over from the previous tracking issues (the newest one that has the line; none: `never`): `bash "$S/issue.sh" last-audit <tracking repo>`.

`/optivem:audit` (its feature audit) updates it to the audit's date in the newest tracking issue. Then the body is a checklist of the tickets in solve order (`- [ ] owner/repo#N title`), ticked with `bash "$S/issue.sh" set-body <owner/repo>#<N> <file>` (changing only the checkboxes and the table) as each ticket finishes; below the checklist it holds the current progress table, rewritten each time a ticket finishes, so the run can be followed from a phone. Its creation is a default. **Where**: the `strategyRepo` setting; when it is null, the run's repo (`--workspace`: the first repo by `repoPriority`, else alphabetical (a scope.json scope: the first repo of its list); step 0's `tracking` line names it); `"none"`: no tracking issue. If that repo can't take issues (no access, issues turned off), the run has no tracking issue: say so once in the summary.


## Notifications

Use the `PushNotification` tool at these milestones: **ticket done**, **failure** (a blocked ticket or a red pipeline), **all done**. Keep each to one line with the issue ref. If the tool is not available in the session, skip silently; the tracking issue carries the progress.

**A background run** (a script started it, `OPTIVEM_RUN=script`, e.g. `/optivem:flow` starting implement in the background; optivem/claude-skills#405): routine progress lives in the **tracking issue body** only, its first line `N of M (x%) done, <tokens>, ~<time left> left` rewritten at each ticket's end (**Progress table**), so the user follows it on GitHub or a phone and no session is woken for it. Nothing is printed or pushed per ticket or per cycle: no *ticket done* push. A push (one line, the ref and the reason) goes out only when **a ticket is deferred** (at that ticket's end, not at the end of the run) or **the run stops** (all done, a failure that ends it, or a **Keep looping** stop); the session that started the run reports those two events in chat too.
