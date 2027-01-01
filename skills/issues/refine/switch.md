# refine: switch (a high-risk Feature)

Read this file only for a Feature ticket whose risk level is high (SKILL.md → Pre-flight 13), in the pre-flight and again at step 6. Such a feature does not go live for everyone at once (optivem/claude-skills#1116, decided 2026-12-31).

## Who gets one

| Ticket | Risk level | Switch |
|---|---|---|
| Feature | high | yes |
| Feature | low or normal | none |
| Bug, Task, spike, decision, human | any, high too | none |

A Feature is what `prework.sh`'s `kind` says (with its label fallback, Pre-flight 8); the level is the ticket's `Risk:` line (Pre-flight 12), so the user's own line wins. A split parent gets none; the rule is read for each of its sub-issues.

Every other ticket gets no switch: no extra Done-when line and no extra ticket. A switch is extra code that must be removed later.

## What is added (a default, never asked)

Nothing here is a question: show it in the report beside the ticket. A ticket already waiting for an answer gets it too.

At step 6, in this order:

1. **Two tickets**, filed like sub-issues (`/optivem:create --defer-questions` in batch mode), in the feature's repo:
   - `Try and switch on: <feature title>`, `human`: a few users try the feature, then it is switched on for everyone. Blocked by the feature: `bash "$S/gh-optivem.sh" tickets link <try ticket> --blocked-by <feature>`.
   - `Remove the switch: <feature title>`, a Task. Done when: the switch and the old path are deleted, and the gate passes. Blocked by the feature and by the try ticket, so the switch is never removed before everyone has the feature: `bash "$S/gh-optivem.sh" tickets link <removal ticket> --blocked-by <feature>`, and the same with `--blocked-by <try ticket>`.
2. **The feature's Done when** gets this line, also one that already has lines (they stay as they are):

   `- [ ] Behind a switch: deployed hidden, tried by a few users, then switched on for everyone, and it can be switched off without a new deploy. The gate checks the switch (off: as before; on for a few users: new for them only; on: new for everyone); the try and switching on are <try ticket>, after the push, never a blocker to closing.`

3. **The build**: the ticket's Steps and `Touches:` line include the switch. Use the switch the repo already has; with none, the simplest setting read while it runs (a new dependency or service is the design gate's, Pre-flight 10).

A Done when that already has a `Behind a switch:` line is left as it is and nothing is filed.
