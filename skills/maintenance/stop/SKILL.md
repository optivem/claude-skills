---
name: stop
description: Stop this computer's all-day windows - the autonomous window takes no new work and ends once the round it is in has finished.
disable-model-invocation: true
---

Stop the all-day loops of this computer (optivem/claude-skills#1161). Run `S="${CLAUDE_SKILL_DIR}/../../../scripts"; bash "$S/day.sh" stop` once and reply in at most three lines, in plain words: whether a window was running, that a round already going finishes first, and `/optivem:start` to start again. An error: its message word for word.
