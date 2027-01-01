#!/usr/bin/env bash
# Rules test for refine's hand-back (optivem/claude-skills#1051): one line per item, nothing only in chat, a waiting
# mockup or decisions page finished by a plain /optivem:refine, and a short Next.
# Run: bash scripts/tests/refine-handback-rules.test.sh
set -u
here="$(cd "$(dirname "$0")/../.." && pwd)"
refine="$here/skills/issues/refine/SKILL.md"
shared="$here/skills/issues/shared-rules.md"
decisions="$here/skills/issues/refine/decisions.md"
pass=0 fail=0
has() { if grep -qF -- "$2" "$1"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $3 ($1 lacks: $2)"; fi; }
hasnt() { if grep -qF -- "$2" "$1"; then fail=$((fail + 1)); echo "FAIL: $3 ($1 still has: $2)"; else pass=$((pass + 1)); fi; }

has "$shared" 'Each item is **one line** (optivem/claude-skills#1051)' "Report format: one line per item"
has "$shared" 'never describes the ticket again' "Report format: no second description"
hasnt "$shared" 'recommended answer and one line of why' "Report format: the old two-part item is gone"
has "$refine" '**Needs your attention**, each item **one line** (optivem/claude-skills#1051)' "Hand back: one line per item"
has "$refine" 'then what it waits for in a few words' "Hand back: ref, title, what it waits for"
hasnt "$decisions" 'each with its recommendation (**Needs your attention**)' "decisions.md agrees with Hand back"
has "$refine" '**Nothing only in chat** (optivem/claude-skills#1051)' "step 5: nothing only in chat"
has "$refine" "only the user's yes files it" "an item with no ticket: filed only on yes"
has "$refine" 'it is a candidate like any other' "step 2: a page wait is a candidate"
has "$refine" '**A page waiting for the answer** (optivem/claude-skills#1051)' "Mockup pages: the waiting page"
has "$refine" 'or reuses the one already made' "the page is built or reused"
has "$refine" 'Never leave such a ticket in the backlog only as `unchanged`' "never only unchanged"
has "$refine" 'Accept the mockup page?' "the line next-refine.sh reads"
has "$refine" 'Accept the decisions page?' "the line next-refine.sh reads"
has "$refine" 'builds only what [mockups.md](../kickoff/mockups.md) → **Prepare** says, writes the line and lists the ticket' "unattended"
has "$refine" '**one short command** that needs no pasted text and no explanation' "Next is one short command"
has "$refine" 'When only a new run can finish a waiting mockup or decisions page: `/optivem:refine`' "Next names refine for a waiting page"
# Already done (optivem/claude-skills#1074): the cheap check, bare tickets included, and asked first for a human ticket.
unblock="$here/skills/issues/unblock/SKILL.md"
has "$refine" "but run step 3's **cheap check**" "Pre-flight: a bare ticket gets the check"
has "$refine" 'never closes on a guess' "Pre-flight 3: no close on a guess"
has "$refine" '**Already done first** (optivem/claude-skills#1074)' "step 5: asked first"
has "$unblock" '**Already done?** (optivem/claude-skills#1074) asked first' "unblock: asked first"
hasnt "$refine" 'this session is getting long' "Next carries no added sentence"

# Criteria a round later (optivem/claude-skills#1118)
has "$refine" '**A Feature or Bug with neither: questions first, criteria a round later**' "Pre-flight 4: questions first"
has "$refine" 'rules, examples, edge cases, conflicts with existing behavior' "Pre-flight 4: what the questions cover"
has "$refine" 'and **no drafted criteria**' "Pre-flight 4: no draft"
has "$refine" 'gets no scenarios while its behavior questions are unanswered' "Pre-flight 8: no scenarios"
has "$refine" 'the questions only, no criteria' "Return: questions only"
has "$refine" 'ask its behavior questions, then go on to the next ticket' "step 5: order"
has "$refine" 'the user never waits' "step 5: no waiting for the draft"
has "$refine" '- [ ] Approve the drafted criteria?' "the line that holds the ticket back"
has "$refine" '## Draft Done when' "a draft is not a Done when"
has "$refine" 'waiting for your approval of its criteria' "listed as waiting"
has "$refine" 'The next sitting starts with these approvals' "next sitting: approval first"
has "$refine" 'the next preparation run (`--unattended`) writes it from the recorded answers' "session ended: prepare writes it"
has "$refine" 'A ticket that has a `## Done when` or an `## Acceptance Criteria` section' "with criteria: as before"
has "$refine" 'never a drafted Done when or scenarios' "unattended: questions only"
has "$refine" 'a ticket with no kind counts as not a Task' "Pre-flight 4: no kind"
has "$refine" '**Approval recorded**' "Pre-flight 4: a recorded approval is applied"
has "$refine" 'Apply the recorded answer' "Pre-flight 4: a recorded approval is applied"
has "$refine" '**Pending drafts and approvals**' "Prepare: pending drafts"
has "$refine" 'before the room is counted, since they do not depend on it' "Prepare: not bound to the ready queue"
has "$refine" '`done_when` false, `decisions` true, `open_questions` 0' "Prepare: how a pending draft is found"
has "$decisions" '**Criteria approvals first**' "decisions.md: approvals first"
has "$decisions" 'drop *Draft* from `## Draft Done when`' "decisions.md: approval drops Draft"

echo "refine-handback-rules: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
