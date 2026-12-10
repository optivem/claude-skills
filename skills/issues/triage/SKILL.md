---
name: triage
description: Sort the backlog - propose closing done, obsolete, duplicate issues (you approve each), set P0-P3, label decision/human tickets, review deferred ones. Run now and then or --unattended; /optivem:refine then readies the top ones. Takes --repo (several ok) or --workspace.
argument-hint: "[--repo <name>... | --workspace] [--include-deferred] [--unattended]"
disable-model-invocation: true
---

Sort the backlog: triage **every open issue** of a repo, whether or not it has a board: classify each as done, obsolete, duplicate/merge, or still-valid by comparing against current repo state, then close each **proven done** one (a commit naming it and every Done-when line shown met: implement's **Auto-close** bar) as a default, with the evidence in the closing comment, ask before closing each other done, obsolete or duplicate one (with the evidence and a recommended answer) and set priorities (a default). Triage closes no other ticket without the user's approval. Its own command: a full pass costs about 1k tokens per open issue and runs weekly (or unattended); a pass in between re-reads only what changed since the last pass, so it is cheap and fine to run before each `/optivem:refine`. Triage never moves a ticket to the ready queue: only `/optivem:refine` does, taking the top-priority backlog tickets this sets. The one exception is a stale in-progress ticket (Process step 14), which goes back where it came from.

Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`. Settings: `bash "$S/config.sh" --get <key> <target clone dir>` (empty for null; dots for nested keys). Questions follow `/optivem:refine`'s rules (`${CLAUDE_SKILL_DIR}/../refine/SKILL.md`: **Always surface a recommended answer**, **Ask one by one**); the report, defaults and plugin gaps follow the [shared rules](../shared-rules.md) (**Report format**, **Stage prefix and Next line**, **Defaults, not questions**, **Decision tickets**, **Human tickets**, **No watch tickets**, **Plugin gaps**).

**Version first**: follow [version-first.md](../../maintenance/version/version-first.md) (`bash "$S/version.sh" --check`; a stale plugin is named once at the top of the output and this skill goes on with the loaded copy).

## Run

**Pull first** (every mode, `--unattended` and workspace mode included; [shared-rules.md](../shared-rules.md) → **Pull first**): before step 1 and before any issue or code is read, bring every clone in scope up to date as that rule says (workspace mode: every repo of its list, one sync per clone), so a ticket fixed by another computer's push is seen as done.

1. **Classify** (Process and Output below). First size the work here: run Process step 1 (list issues and build the triage set), saving the raw list to a scratch file and printing only the triage set's numbers and its size. Then `bash "$S/config.sh" --get directBelow <clone>` (default 5). **Fewer tickets than that in the triage set** (a small set, e.g. 5 tickets cost ~68k in a subagent against ~1k each directly): do Process steps 2-13 and the Output **in this session**, reading the scratch file; no subagent. **At or above it**: classify in a read-only subagent, an `Agent` with `subagent_type: "general-purpose"` and `model: "sonnet"`, whose prompt carries a **lean brief**: this file's absolute path with only the sections Workspace mode, Repo board, Process (from step 2) and Output, the scratch file and the triage set, the absolute path of `$S`, the repos and clone paths, the tracking repo (`bash "$S/config.sh" --get homeRepo <clone>`; null: the repo being triaged; `"none"`: no triage set, every open issue), forbids any write to the repo or GitHub (no issue, label, board, file or git change; scratch files outside the clone are fine), tells it to **fetch once, parse locally** (see the rate-limit section) and asks it to return only the report and its questions (each ticket a question is about with its title and a one-line gist of its body, so this session writes the questions without re-reading issues), plus any plugin-gap drafts. Its evidence reads stay out of this session.
2. **Ask**, in **one sitting**: print the report, then ask its **Questions** and the plugin-gap proposals known by then (the subagent's drafts and this session's, with `improvementFiling: ask`; [shared rules](../shared-rules.md) → **Plugin gaps**) one by one, in the same dialog, each opening with *"Question N of M (x%)"* (no time left: one-shot classification), and the apply step printing *"Issue N of M (x%)"* per issue it changes. A plugin gap found after the last question is never a second dialog: it is filed (`improvementFiling: auto`) or listed under **Needs your attention** (`ask`). **`--unattended`** (nobody answers; see [unattended.md](../unattended.md)): ask nothing; apply only the defaults (the proven-done closes among them), write each question about one ticket onto that ticket as [unattended.md](../unattended.md) says (a proposed close: `- [ ] Close as <done|obsolete|duplicate of #M>? - Recommended: <answer>, because <evidence>`), and list the questions under **Needs your attention** with their recommended answers, each proposed close with its evidence and its ready-to-run close command (absolute script path, the comment text beside it).
   **Deferred review** (full passes only, last in the same sitting, after the classification questions; Process step 13): with `--include-deferred`, ask the deferred-review questions one by one; without it, ask once *"Go through the N deferred tickets now? (yes / no)"* (recommended: *yes* when one has not been reviewed before or has been deferred over 90 days, else *no*, with one sentence of why) and, on yes, ask them the same way. No deferred backlog ticket: no question. An incremental pass asks nothing about them. **`--unattended`** asks nothing, not even the yes/no: it lists each deferred backlog ticket under **Needs your attention** with its recommended answer (and writes nothing onto the ticket). Workspace mode: the yes/no is asked once for every repo, then the tickets repo by repo in `repoPriority` order (a scope.json scope: its file order).
3. **Apply** (below): the defaults and the approved rest. A close happens only on a clear yes. Then record the pass, also for `--unattended` (it applied the same defaults, and its open questions are in the hand-back): `bash "$S/triage-set.sh" record -C <clone> --full` after a full pass, `--pass` after an incremental one, then `bash "$S/fingerprints.sh" record --skill triage -C <clone> --list <scratch file>` to store the fingerprints the next pass compares against (two calls; a failure goes under **Needs your attention**: the next pass is then a full one).
4. **Hand back** in the Report format: the Verdict; **Needs your attention** (unanswered questions, proposed closes not asked in `--unattended` or denied, each with its ready-to-run command, the decision warning); **FYI** (the report's counts, the one *In flight, left to implement* line with refs and titles, the stale in-progress tickets returned, each approved close, priority change and label, the subagent's reported tokens against the budget (`bash "$S/token-budget.sh" triage <tokens> <tickets in the triage set> --subagent`, **Token budgets** in the shared rules: ~1k per ticket, +30k for a subagent, the `tokenBudgets` setting; over 2x is a plugin gap), or *done directly, no subagent*). **Next up for refine** (after Apply, so the new priorities count): the refs and titles of the tickets a plain `/optivem:refine` would take, from `bash "$S/next-refine.sh" -C <clone>`, the script refine's **Steps** step 2 calls too (workable only, split parents and blocked tickets dropped, priority then oldest, cut to `refineLimit`); never recompute it; a list longer than 10 shows the first 10 and *"and N more"*; empty: say so. Workspace mode: per repo, repos in `repoPriority` order (a scope.json scope: its file order). **Next**, from what the report found: workable backlog tickets: *"Next: `/optivem:refine` (or `--top <N>`) readies the top-priority ones"*; the ready queue already holds tickets: also *"`/optivem:implement` works the N ready ones"*; neither: say the board is clear.

## Workspace mode (`--workspace`, or several `--repo`)

Triage every repo in the workspace in one report. **`--repo <name>`** (repeatable, `--repo a --repo b`) is this same mode for just those repos: one report, one set of questions, the repos in `repoPriority` order (a scope.json scope: its file order); a single `--repo` triages that one repo.

1. List the repos: `bash "$S/workspace.sh" --code-workspace` (`<owner/repo> <path>` per line); with `--repo`, `bash "$S/workspace.sh" --repo <name> [--repo <name2>]` instead (it fails on a name it cannot find: stop and say so). For a default scope from scope.json use `bash "$S/workspace.sh" --scope` instead (already in file order); else order them by the `repoPriority` setting of the current repo (bare repo names; listed first in that order, then the rest alphabetically). This workspace mode is also the default scope when scope.json exists ([Scope flags](../shared-rules.md)).
2. For each repo, read its board as below; exit 3, 4 or 5 only drops that repo's drift check, with one line in the report. A repo with no open issues gets no section.
3. Run the Process below per repo, then print one report grouped by repo (`### <owner/repo>`, same sections per repo). Its questions are asked once for all repos; apply per repo in the same order.

## Repo board

The Status names come from `statuses.*` by role: **backlog** (where new issues land, e.g. Inbox; not refined yet) and **ready** (refined, can start: the user's ordered work list, top = next to do). Done is `statuses.done`.

All board steps go through `bash "$S/board.sh" -C <target clone dir> <command>` (written `bash "$BOARD"` below). Triage reads the board only for the priority drift check (step 8). In label mode (`statusSource`) it works on `status: <role>` labels over REST (an open issue with no `status:` label counts as backlog), ordered by priority label, then oldest. Exit **3** (opted out), **4** (no open board) or **5** (boards unreachable from this session): skip the drift check and say so once; classification, closes and priorities run as usual.

Read the ready queue, in board order (each line is `<item-id> <ref> <title>`, open issues only):

```bash
bash "$BOARD" -C <target clone dir> list ready     # the queue's current order
```

Issues in the queue (or in a later status) are classified too, but never moved; one found done, obsolete or a duplicate is proposed for closing like any other.

## Process

1. **List issues**: `bash "$S/priority.sh" -C <clone> open-list --body --out <scratch file>` (every page, PRs and `run` tickets dropped: a run ticket (label `run`, opened by implement, refine or unblock) is never triaged, classified, labelled or closed here; one JSON line per issue: number, title, body, labels, priority, created_at, updated_at, `outside`; an outside account's body is omitted). If there are more than ~60 issues, note the total. **Old run logs** (optivem/claude-skills#577): an open issue titled `Implement run <YYYY-MM-DD>` (or `Refine run` / `Unblock run`) without the `run` label is a run log from before that label, not work: never classified as a ticket, never in **Next up for refine** (`next-refine.sh` skips it). Read the refs on its checklist (`- [ ] owner/repo#N ...` / `- [x] ...`) and each one's state (`gh api repos/<owner>/<repo>/issues/<N> --jq .state`, one call per ref): when every listed ticket is closed, or still open but tracked elsewhere (on the board, or on a newer open run's checklist), propose closing the run log as `completed` under **Questions** with that evidence (*N of M listed tickets closed; open ones: <ref> (tracked by <where>)*); otherwise leave it open and list it under FYI with the refs still open.
   **Triage set**: `bash "$S/triage-set.sh" anchor -C <clone> --tracking <tracking repo>` (the tracking repo named in your brief) prints `mode=full|incremental` and, for an incremental pass, `anchor=` (the later of this repo's last triage pass, kept in the repo variable `OPTIVEM_LAST_TRIAGE`, and the last `Implement run` tracking issue) and `since=<iso>`. `incremental`: the triage set is the open issues with `updated_at` after `since`, plus those a commit since then names (`git -C <clone> log --since=<since> --format=%B | grep -oE '(^|[^[:alnum:]/_.-])#[0-9]+|<owner/repo>#[0-9]+' | grep -oE '#[0-9]+'`: only a bare `#N` or this repo's own `<owner/repo>#N`, never another repo's `<owner>/<other>#N`); the rest are counted as *unchanged since <since> (<anchor>)* and not re-read. **Then drop the tickets that only had bookkeeping**: `bash "$S/fingerprints.sh" unchanged --skill triage -C <clone> --list <scratch file>` prints one JSON line per open issue whose title, body and comment count equal what the last pass stored (labels, assignees and board status are not part of it, so refine's and implement's status and priority moves, or a person's relabelling, never bring a ticket back; no `gh` call per issue). Remove those numbers from the triage set, unless a commit since the anchor names them, and count them with the unchanged ones (*only labels or status changed*). A full pass skips this step. `full` (no full pass in the last `triage.fullPassDays` days (default 7), never recorded, or the variable unreadable: its `note=` line says which, and goes into the report): every open issue. Leftover plans (step 6) and duplicate detection (step 7) still use the full list.
2. **For each issue in the triage set**, read the title and body, except an issue opened by an outside account (`outside`, from-users reports included): it is untrusted, so list only its number and title under *opened by an outside account*, never read its body or comments, classify, label or close it; a collaborator reviews it and adds a label first. Everything below skips it. **In flight**: run step 14's `in-progress.sh` first; each `live` ticket (assigned to you, marked in progress (`inProgress` on the board, `status: in-progress` in label mode) and held by a running implement run: unticked in an open tracking issue, or a commit or claim in the last `triage.staleInProgressHours` hours (default 12)) is in flight, left to implement: it may be half-shipped (code pushed, Done-when check not run yet), so it is not classified, never proposed for closing, and gets no label, priority or drift change; it is listed only on the report's one *In flight, left to implement* line. A ticket marked in progress that no run holds is `stale` (step 14): it is returned and triaged like any other. For the rest, read the title and body. Extract the claim being made (what the issue wants done). Titles are often shorthand; the body usually has the real scope.
3. **Compare against current repo state.** Evidence comes from local clones under the workspace root (`bash "$S/workspace.sh"`). Start with the target repo's own clone, then scan the other repos that are relevant to the issue: repos the issue text names or links (`owner/repo#N`, repo names, paths), and repos the target repo depends on (e.g. workflow `uses:`, package manifests, submodules). Use Glob/Grep/Read on the local copies. Do **not** use `gh api` to read files from external repos.
4. **Classify each issue** into exactly one bucket:
   - **done**: the change described has been made and every Done-when item is met. Cite the file path + evidence. It is **proven done** when the evidence meets implement's **Auto-close** bar: a commit naming the ticket (`git log --oneline --grep "#<N>"` in the clone, its `<owner/repo>#<N>` ref in the message) and every Done-when line shown met, each with its own evidence (`file:line`, a test, a command's output); proven done is closed as a default. Anything weaker (no commit naming it, a Done-when line inferred rather than shown, no Done when) is plain **done**: its close is asked. A `human` or decision ticket, or one in flight, is never proven done. A parent whose only open sub-issues are `human` live-check tickets counts as done (see Auto-close in the implement skill).
   - **code done, live check left**: the code shipped (cite the evidence), but a Done-when item is still a live check only a person can do (a check by eye, a run in their account, a real device). Not done. The live check is split into its own `human` ticket (a default, Apply); closing the code ticket is asked.
   - **obsolete**: the premise no longer applies (feature removed, approach abandoned, superseded by a different decision). Explain why.
   - **duplicate/merge**: overlaps with another issue. Name the other issue number and what to merge into what.
   - **still-valid**: work remains. One-line reason.
   - **unclear**: body is too vague to judge, or you'd need to ask the user. List the question.
   - **watch**: kept open only to watch for a recurrence, its fix shipped or nothing left but to wait ([shared rules](../shared-rules.md) → **No watch tickets**): closed as not planned, a default, with the *refile if it recurs* comment. Never a `deferred`, `human` or decision ticket.
5. **Be conservative with "done" and "obsolete".** A missing keyword is not proof of absence: check multiple spellings, synonyms, and related paths before concluding. If in doubt, mark **unclear**, not done.
6. **Leftover plans.** In the target repo's clone, list `plans/<N>-*.md` files (skip names that don't start with a number) whose issue #N is not in the open-issue list from step 1 (so it is closed; no extra `gh` call). Plans of issues closed in this run count too.
7. **Duplicate detection.** After classifying individually, do one pass looking for overlaps across the full list, especially issues filed months apart that describe the same thing.
8. **Priority** (labels `P0` drop everything, `P1`, `P2`, `P3` someday; none counts as `P2`). The board's rank sets the order; the label is shown and informs it. `PRI="$S/priority.sh"`.
   - Set a priority for every issue you keep (still-valid or unclear; not a deferred backlog issue, step 13), keeping its current label unless it is clearly wrong (a default). If `bash "$PRI" -C <target clone dir> missing` lists labels, they are created at Apply (`bash "$PRI" -C <target clone dir> create`, a default).
   - **Drift**: a queue item ranked above one of higher priority (e.g. a `P3` above `P1`s). The user's rank wins: raise the item's label to match its rank (a default, listed with the old label), never move the item.
   - **Guards**: warn when more than `triage.maxP0` (default 2) `P0`s are open. For each `P3` untouched for `triage.staleP3Days` days (default 90; `updated_at`), propose closing it (not planned) or re-prioritising it.
9. **Decision label** (a default): every open issue without the `decision` label whose title starts with `Decide:`, or whose body asks for a decision, research or an evaluation rather than a change (the `create` test), gets it, so the label alone marks decision tickets, unless someone removed it before: a ticket whose events show an `unlabeled decision` (`bash "$S/issue.sh" was-unlabeled <repo>#<N> decision` prints `yes`; one call per ticket about to get it) never gets it back from triage, refine or implement: the removal is the user's decision. If the repo lacks the label (`priority.sh missing`), it is created at Apply with the others (a default).
10. **Human label** (a default): every open issue without `human` that only a person can do (a secret, an account, a purchase, a setting in a web UI, a check by eye; no code or repo change) gets it, so auto-close leaves it to the user and `/optivem:unblock` walks them through it. A missing label is created with the others.
11. **Stale blockers**: for each issue you keep open, read its blockers: native links, all kept issues of a repo in **one** call: `bash "$S/link.sh" blockers <repo>#<N> <repo>#<M> …` (one line per link: issue, blocker, `open`/`closed`, reason; never one call per issue) and `waits on #M` / `blocked by #M` lines in the body. A blocker that is **closed** is stale:
    - Its closing evidence (the closing comment via `bash "<plugin>/scripts/comments.sh" <ref>`, `state_reason`) names a **replacement** (`duplicate of`, `replaced by #R`, `superseded by #R`): re-point the dependency to #R (a default, Apply).
    - No replacement and `state_reason` is `completed`: the wait is over; remove the link (a default).
    - No replacement and any other reason (`not_planned`, or none): ask under Questions, with a recommendation (remove the link, or keep it and say why).

    A blocker that is still **open** is stale when the blocked ticket's own `## Decisions` say it no longer waits on it (optivem/claude-skills#613): run `bash "$S/prework.sh" -C <clone dir> <ref>...` once for the kept issues with an open blocker and read `stale_blockers` and `unclear_blockers` (`{blocker, line}` each):
    - In `stale_blockers` (a Decisions line says "no longer waits on", "not blocked by", "doesn't wait on" the blocker): remove the link, `bash "$S/link.sh" unblock <repo>#<N> <blocker>`, and comment on the ticket quoting that Decisions line (*"Removed the blocked-by link to <blocker>: its `## Decisions` say: > <line>"*) (a default, Apply).
    - In `unclear_blockers` (a Decisions line names the blocker but doesn't clearly say the ticket no longer waits on it): ask under Questions, with a recommendation; never remove it on your own reading.
    A blocker you cannot read (no access, outside account's issue) is reported, never guessed.
    A **prose release wait** (a body line like *waits on the X 1.1.10 release* with no `Not before: <version>` line and no blocked-by link; `bash "$S/prework.sh" -C <clone dir> <ref>...` prints it as `prose_wait`) is flagged under Needs your attention with its fix: a `Not before: <version>` line, or a blocked-by link to the ticket that tracks the release, because `implement` pre-flight reads only those (optivem/claude-skills#538).
12. **Deferred in the ready queue**: an open issue that carries `deferred` and sits in `statuses.ready` (board mode: `board.sh list ready --json`; label mode: `status: ready`) is asked about, one question per issue under Questions, never moved or unlabelled by default, because `/optivem:implement` takes ready tickets unattended. A ready ticket the user un-deferred (removed `deferred`) is not asked about: `/optivem:implement` never defers it again (its `prework.sh` `undeferred`), so it is no longer deferred in the ready queue. A `deferred` issue in the backlog is normal and not asked.
13. **Deferred in the backlog**: an open issue labelled `deferred` (the label's current name) that is not in the ready queue is deferred on purpose by the user (implement never sets `deferred`; a ticket it can't work is `stuck`, refine's question, not triage's). It is still classified, within the triage set only, so one found done, obsolete or a duplicate is proposed for closing like any other. Otherwise it stays out of the classification: no Still-valid bullet, no priority, label, drift or stale-blocker proposal, no unclear or stale-`P3` question, no Decision or Human label. The report carries one count line, `Deferred (not shown): N`. Once the user answers step 12 with *move back to backlog*, the issue is a deferred backlog issue. **Deferred review** (a full pass only; asked last, Run step 2): one question per deferred backlog ticket (every open one, not only the triage set; one found done, obsolete or a duplicate above is asked there instead): its ref, title and one-line gist, how long it has been deferred (since its last `deferred` label event: `gh api --paginate repos/<owner>/<repo>/issues/<N>/events --jq '.[] | select(.event == "labeled" and .label.name == "deferred") | .created_at' | tail -1`, one call per deferred ticket, only when the review runs; none found: *deferred since before <created_at>*), and the options **Keep deferred**, **Un-defer (back to the backlog as P<n>)** and **Close as not planned**, with a recommended answer and one sentence of why (e.g. close one deferred for months whose premise faded; un-defer one whose blocker or reason is gone; keep one still waiting on a clear later trigger).
14. **Stale in progress**: `bash "$S/in-progress.sh" -C <target clone dir> --tracking <tracking repo>` (read-only; board or label mode, exit 3, 4 or 5: skip and say so once with the drift check) prints one line per open ticket marked in progress. `stale <ref> <ready|backlog>`: no running implement run holds it (not unticked in an open `Implement run` tracking issue, its ref in no uncommitted diff, no commit naming it and no claim or update in the last `triage.staleInProgressHours` hours): it goes back to ready (its body has a Done when) or to the backlog (not refined), unassigned, a default listed under FYI. `shipped <ref> <sha>` lines (no run holds it, but a pushed commit names it: shipped, not verified) are never returned to ready, nor asked about as a close: they are listed under FYI as *shipped in <sha>, left for `/optivem:implement` to verify and close* (its pre-flight runs the Done-when check and closes them on green). `live` lines are in flight and `other` lines (assigned to someone else) are left alone. One call for the list, plus one body read per stale ticket.

## Output

A single markdown report with these sections:

```
## Summary
- Total open: N (every open issue, deferred backlog ones included)
- Deferred (not shown): N
- In flight, left to implement: N — #NN <title>, #MM <title> (not triaged, Process step 2; also under FYI)
- Done: N   Code done, live check left: N   Obsolete: N   Duplicate: N   Watch: N   Still-valid: N   Unclear: N (a deferred backlog issue counts in "Total open" and "Deferred (not shown)", and an in-flight one in "Total open" and "In flight", never in Still-valid or Unclear: no double count; one found done, obsolete or duplicate counts in that bucket, not in "Deferred (not shown)")

## Done, proven (closed by default: a commit naming it, every Done-when line met)
- #NN — <title> — <sha> — <each Done-when line: its evidence>

## Done (close: ask, with the evidence)
- #NN — <title> — <evidence: file:line or brief explanation>

## Code done, live check left (split by default: the live check becomes a `human` sub-issue; closing the code ticket is asked)
- #NN — <title> — <code evidence> — live check: <the person's check>

## Obsolete (close: ask, with the reason)
- #NN — <title> — <why no longer relevant>

## Duplicate / Merge (close: ask, with the overlap)
- #NN — <title> → merge into #MM — <title of #MM> — <what overlaps>

## Watch (closed by default as not planned: refile if it recurs)
- #NN — <title> — <what it waits for: a recurrence>

## Still-valid (keep open)
- #NN — <title> — P<n> (proposed | kept) — <one-line reason>

## Labelled decision (default)
- #NN — <title> — <Decide: title | asks for research / a decision>

## Labelled human (default)
- #NN — <title> — <the action only a person can do>

## Deferred in the ready queue (ask)
- #NN — <title> — labelled `deferred` but in `statuses.ready`: ask, recommended: move it back to backlog (`deferred` is an explicit choice and the board position is more often stale); or remove `deferred`. One sentence of why

## Deferred review (full pass: asked last, or listed under Needs your attention with --unattended)
- #NN — <title> — deferred <N> days (since <date>) — recommended: keep deferred | un-defer as P<n> | close as not planned — <one sentence of why>

## In progress, stale (returned by default)
- #NN — <title> — back to ready | backlog — <reason>

## Stale blockers (re-pointed or unlinked by default)
- #NN waits on #OLD (closed: <evidence>) → #NEW | link removed (completed) | ask: <question>
- #NN waits on #M (open; its Decisions: "<line>") → link removed | ask: <question>

## Unclear (need user input)
- #NN — <title> — <question>

## Leftover plans (issue closed, deleted by default)
- plans/NN-<slug>.md — #NN closed

## Priority
- Drift: #NN ranked above #MM (P1) — label raised P3 → P1 (default)
- Guards: N open P0s (more than `triage.maxP0`) | #NN P3, untouched since <date> — close or re-prioritise?

## From users (only when the repo is the `improvementRepo` setting: `bash "$S/improve.sh" -C <target clone dir> count`)
- from-users: N in the last 7 days, M open (<skill> N, …)

## Unchanged
- Unchanged since <date> (not re-triaged): N (of them M only had labels or status changed) — anchor: last triage pass | last implement run | full pass (<why>)
```

Keep each bullet to one line. Do not pad. Every bullet names its ticket with its title (`#NN — <title>`), never a grouped bare-number line such as *"#30, #275: labelled deferred"*: one bullet per ticket.

**Questions** (asked one by one in Run step 2, ordered by confidence, never one "accept all" for several tickets), each about a ticket with the answer **Defer permanently (close as not planned)** among its options (a ticket worth keeping on record but never worked is closed, not kept open under a label; reopening it brings it back), only what is the user's judgment: each proposed close (done without proof, obsolete, duplicate, and the code ticket of a live-check split: the evidence, a recommended answer, *Keep open* as the alternative; only a clear yes closes), each `deferred` issue found in the ready queue (move back to backlog, recommended, or remove `deferred`), close #… as not planned (a `P3` untouched for `triage.staleP3Days` days, an issue you think is not worth doing: each with a recommendation), each **unclear** issue's question, and last, on a full pass, the **Deferred review** (Process step 13: the yes/no unless `--include-deferred`, then one question per deferred backlog ticket: *Keep deferred*, *Un-defer (back to the backlog as P<n>)*, *Close as not planned*). Priorities, drift labels, leftover plan deletions and label creation are defaults, listed in the report, not asked. Likewise a reversible choice about something only the plugin's own skills or scripts consume (e.g. an internal script's output format) is a default under FYI, not a question; each question is written effect-first in plain user terms and gives the ticket's title and one-line gist right after its ref (see **Ask one by one** in refine's SKILL.md).

## Apply

**Defaults** (not asked, listed in the report): the proven-done closes, the watch closes, the live-check splits (creating the `human` child, not closing the code ticket), the `decision` and `human` labels, creating missing plugin labels, priority labels (drift included), re-pointing or removing stale blockers, returning stale in-progress tickets, and deleting leftover plans (listed under FYI). A decision ticket (label `decision` or a `Decide:` title) is never closed, commented or moved by triage: one found done, obsolete or a duplicate gets that finding in the report, for refine's decision queue (`/optivem:refine`). **Every other close is asked**: triage closes a ticket that is not proven done only after the user's yes to its question.

Apply the defaults and the approved rest (a proven-done close as a default, also in `--unattended`; any other close only with its yes, none in `--unattended`):

Close = write the comment to a file, then `bash "$S/close.sh" <repo>#<N> <comment-file> --reason <reason>` (comments, then closes; one call an allow rule covers). A denied close leaves the issue open: list it under **Needs your attention** with the ready-to-run command (absolute script path, the comment text beside it). Each close below is for an approved ticket only, except a proven-done one:

- **Done**: reason `completed`, comment `Done: <evidence>`; a proven-done close (a default) puts the whole proof in it: `Done in <sha>. <each Done-when line>: <its evidence>.`
- **Obsolete, not for now, or Defer permanently** (the user's answer): reason `not_planned`, comment `<why>` (one line; for a deferral: `Deferred permanently: <why>`).
- **Deferred review** (the user's answer per ticket): *Keep deferred*: nothing. *Un-defer*: `bash "$S/issue.sh" unlabel <repo>#<N> deferred`, then `bash "$PRI" -C <target clone dir> set <repo>#<N> P<n>` (the ticket stays in the backlog, for refine). *Close as not planned*: reason `not_planned`, comment `Deferred permanently: <why>`.
- **Watch** (a default): reason `not_planned`, comment `Closed: no watch tickets (optivem/claude-skills#629). Refile as a new Bug if it recurs, with its fresh evidence.`
- **Duplicate**: reason `not_planned`, comment `Duplicate of <owner/repo>#M`, after merging any missing detail into #M (done only once the close is approved).
- **Code done, live check left**: create the live check as its own ticket, `bash "$S/issue.sh" create <repo> "Check live: <what>" <file> human` (body: the check's steps and its Done when, `Split from <repo>#<N>`), link it, `bash "$S/link.sh" sub-issue <repo>#<N> <repo>#<child>`, then, once the user approved it, close the code ticket as **Done** with the comment `Code done: <evidence>. The live check continues in <repo>#<child>.` The child stays open and linked until the user confirms it (`/optivem:unblock`).
- **Stale blocker** (the one exception to "triage never edits issue text"): with a replacement #R, add the new link first (`bash "$S/link.sh" blocked-by <repo>#<N> <repo-of-R>#<R>`), then remove the old (`bash "$S/link.sh" unblock <repo>#<N> <blocker-ref>`); rewrite only the line of the body naming the old blocker (`waits on #OLD` becomes `waits on #R`; `bash "$S/issue.sh" set-body <repo>#<N> <file>`, the rest of the body unchanged) and comment `Blocker <old> was closed (<evidence>); now waits on <new>`. Without a replacement (closed as completed): `unblock` only, with the same comment. List each under FYI with the evidence. Keep the text and the link in agreement: if either call fails, report it under Needs your attention.
- **Decision** and **human**: `bash "$S/issue.sh" label <repo>#<N> <decision|human>` for each issue in the report's Labelled decision and Labelled human sections.
- **Priority**: create the missing labels (`bash "$PRI" -C <target clone dir> create`), then for each issue whose label changes, `bash "$PRI" -C <target clone dir> set <repo>#<N> P<n>` (it removes the old priority label).
- **Stale in progress**: `bash "$S/in-progress.sh" -C <target clone dir> --tracking <tracking repo> --apply` (unassigns you and moves each stale ticket to ready or backlog, never a `shipped` one; its `moved` lines go under FYI, a `failed` line under Needs your attention).
- **Delete plan**: for each leftover plan (of an issue closed before, or `plans/<N>-*.md` of an issue closed here), delete the file (and `plans/` if then empty) in the target clone and commit the deletions with explicit paths (via the `commitCommand` setting, or `scripts/commit.sh` when it is null) as `Remove plans of closed issues (<repo>#N, …)`.

Closed issues move to the done status through the board's "Item closed" workflow.

## Rules

- Never close a ticket without the user's approval, except a proven-done or a watch one (a default, also `--unattended`); `--unattended` closes nothing else.
- Never touch an in-flight ticket (Process step 2).
- Read-only until Apply. Then run only the approved closes and the default ones (with their closing comment), duplicate merges, live-check splits (the `human` child and its sub-issue link), stale-blocker re-points, plan deletions, label creation, `decision`, `human` and priority labels, the return of stale in-progress tickets, and the answered deferred review (removing `deferred` and setting a priority, or the close). Triage moves no other Status. Never add other comments, edit other bodies (except the one blocker line of a stale blocker) or change other labels.
- Never use `gh api` to read external repo file contents. Use local clones under the workspace root.
- Do not create plan files or intermediate docs. Return the report inline.

## GitHub rate-limit discipline (strict)

- **Fetch once, parse locally**: never call GitHub again for data already held; parse the scratch file of each list call (Process step 1). A parsing error (a bad `--jq`, malformed JSON) is fixed by re-parsing the saved file, never by repeating the call; the report states under FYI that a parse error happened and how it was recovered, never silently. Going over the budget below for any reason is a line in the report with its cause.
- **Read:** one batched list call per 100 issues (Process step 1), zero `gh` calls per issue (evidence comes from local clones), and at most ~8 extra `gh` calls per run, the `triage-set.sh` anchor and record calls (the variable and the previous tracking issue), board queries, the one `link.sh blockers` call (step 11), the `in-progress.sh` list (step 14, plus one body read per stale ticket), `priority.sh missing` and `improve.sh count` included; state the count in the report footer. The deferred review (a full pass, when it runs) adds one events call per deferred backlog ticket, counted apart. Never read issues one by one or file contents via `gh api`; if a repo isn't cloned, say so in the report (a question for the user).
- **Apply** is the only exception: two calls per close, three per live-check split plus its close, up to three per priority change, two per returned stale in-progress ticket, two per un-deferred ticket, no other Status moves.
