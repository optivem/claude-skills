# One command per computer opens its all-day triage, refine and implement windows

Status: accepted (2027-01-01), optivem/claude-skills#1083

- **Boundaries**: one start command and one stop command per computer. The start command opens two windows and remembers the choice on that computer: the **autonomous window**, a program (the all-day mode of `morning.sh`, extended from implement to triage and prepare) that runs the chosen jobs side by side with a fresh Claude per job, and the **human window** for ideas and answers. Without Windows Terminal it says so and prints the two commands to start by hand.
- **Dependencies**: `morning.sh`, `gate.sh` (the check that uses no AI tokens), the rounds of #1085 and the ideas mode of #1090. No new external dependency.
- **Test strategy**: script tests with a stubbed `claude` and window opener: start, remembered choice, missing window program, second autonomous window refused, stop after the round, a failing job.
