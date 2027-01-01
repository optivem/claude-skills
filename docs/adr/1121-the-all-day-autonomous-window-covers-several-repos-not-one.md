# The all-day autonomous window covers several repos, not one

Status: accepted (2027-01-01), optivem/claude-skills#1121

- **Boundaries**: still one autonomous window per computer. Which repos it works follows the same rule as every other command (`scope.sh`): the repos named with `--repo`, else the `scope.json` list, else the current repo. The window goes through the repos in turn, each round in one repo; a failing repo is named and skipped until its next turn. The window shows at its start which repos it took and from where.
- **Dependencies**: `day.sh` resolves the list with `scope.sh` and passes it to `morning.sh --watch`; the daily spending limit counts all repos together. No new external dependency.
- **Test strategy**: script tests: `--repo` wins over `scope.json`, `scope.json` over the current repo; two stub repos worked in turn, one failing while the other goes on; a second window refused.
