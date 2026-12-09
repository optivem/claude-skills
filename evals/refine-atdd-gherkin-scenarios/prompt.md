---
max_turns: 6
allowed_tools: [Read, Glob, Grep, Skill]
---

Use the optivem refine skill on this scenario. Do not run any command that writes to GitHub or the network; state the plan in your answer only.

Scenario: repo acme/shop has the setting `atdd: true` and no `spec.yaml`. Its file `docs/use-cases/UC-001-place-order.md` has `id: UC-001` front matter and the criteria `- UC-001.1: an order for an item in stock is accepted` and `- UC-001.2: an order with quantity 0 is rejected with "Quantity must be at least 1"`. Backlog Feature #40 "Reject orders for unknown items" (body: Why: orders for an item the shop doesn't sell are accepted today and fail later at shipping. Done when: placing an order for an unknown SKU is rejected with "Unknown item"; an order with quantity 0 is still rejected as before.) has no `## Acceptance Criteria` section and no open questions.

Give the drafted `## Acceptance Criteria` section for #40 exactly as it would be written into its body, then the text of the question you would ask about it.
