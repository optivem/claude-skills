# One risk level per ticket decides the review and whether a person looks

Status: accepted (2027-01-01), optivem/claude-skills#1113

- **Boundaries**: one script works out the level (low, normal, high) from the ticket's files and kind of change; refine writes it on the ticket as one line the user can correct; implement only reads that line. The `largeChange` setting and the hard-to-undo areas become inputs of this script and are no longer separate rules.
- **Level decides**: low: no separate review; normal: one review by a fresh agent, as today; high: that review, and the user looks before the push. A missing or unclear level counts as normal. A large change is at least normal; a hard-to-undo area is high.
- **Dependencies**: refine and implement use the script; no new external dependency.
- **Test strategy**: script tests per level, a missing level, a user's correction that wins; a rule test that no second review rule is left in the skill text.
