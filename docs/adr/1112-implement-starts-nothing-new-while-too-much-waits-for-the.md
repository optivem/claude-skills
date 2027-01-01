# Implement starts nothing new while too much waits for the user

Status: accepted (2027-01-01), optivem/claude-skills#1112

- **Boundaries**: one setting per repo, a number, `null` (no limit) by default. One script counts what waits: tickets In review (coded, waiting for a deploy or a test) plus tickets with an unanswered question for the user. Implement asks the script before it starts each new ticket; nothing else knows the rule.
- **Dependencies**: needs the status meanings of optivem/claude-skills#1103, so it is built after it. No new external dependency.
- **Test strategy**: script tests with stubbed lists: below, at and above the number, no number, a list that can't be read (said, never zero).
