# Token usage: show it per kind, and offer an investigation ticket when it is too high

Status: accepted (2026-12-22), optivem/claude-skills#924

- **Boundaries**: `scripts/token-budget.sh` owns the per-kind split (workers, reviews, pre-work), the shares and the over-budget / high-review-share verdict; the hand-back and `/optivem:progress` only print what it returns.
- **Contract**: one new setting for the review-share limit (default 30%), in `config/schema.json`, `config/defaults.json` and `docs/settings.md`.
- **Dependencies**: reads the run log's recorded figures only; a step with no figure is counted and named, never averaged over. No external dependency. The investigation ticket is created only on the user's yes.
- **Test strategy**: script tests on fixture run logs (within budget, over budget, high review share, missing figures); the skill text is not tested.
