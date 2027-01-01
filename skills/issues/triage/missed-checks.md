# Missed checks

Each Bug's `## Diagnosis` has a line `Missed check: <check> - <why>` (`agents/implementer.md` → **Bug diagnosis**). Once a month triage counts those lines over the Bugs closed in the previous calendar month (UTC) and proposes one ticket to improve the check that missed most (optivem/claude-skills#1111).

**Count**: `bash "$S/triage-set.sh" missed -C <clone> --repo <owner/repo>...`, every repo in scope. The month has passed when the repo variable `OPTIVEM_MISSED_CHECKS` of `<clone>`'s repo (the last month counted) is older than the previous month; otherwise it prints `done=<month>` and lists nothing. It makes one list call per repo and prints `month=`, `bugs=`, `unknown=` (no line, or a name not on the list), `none=` (no check could have), `not_planned=` (closed unfixed, not counted), one `missed <count> <check>: <refs>` line per check and `weakest=<check>` (a tie names each). Use its lines; never read the Bugs' bodies for this. A `note=` line goes under FYI.

**Report**, under FYI, always with the unknown count: *Missed checks <month>: <check> N, …; none N; unknown N of <bugs> Bugs; N closed as not planned, not counted*.

**Propose** one ticket for `weakest=`, as one of the pass's Questions: a Task `Improve <check>: it missed <N> Bugs in <month>`, its body Why (the count, the refs, the unknown number), Done when (a testable change to that check that would have caught them) and `Source: optivem/claude-skills#1111`, in the repo with most of those refs. On a tie, recommend one and say why. An open ticket improving that check already: name it instead of a second. Yes: `bash "$S/issue.sh" create <repo> "<title>" <file>`, then set its type with `bash "$S/issue-type.sh" <ref> Task`. No `weakest=` line (no Bug with a named check): no question.

**Record** once the question is answered (yes or no), or there was none to ask: `bash "$S/triage-set.sh" missed -C <clone> --record <month>`. `--unattended`, or not answered: list the proposal under **Needs your attention** and do not record, so the next pass proposes it again.
