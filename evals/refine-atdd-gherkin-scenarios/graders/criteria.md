---
type: llm
weight: 1
---

The drafted section is headed `## Acceptance Criteria` and holds Gherkin scenarios (`Scenario:` with `Given` / `When` / `Then` steps). The scenario for quantity 0 is tagged `@UC-001.2` on the line above it (an existing criterion). The scenario for the unknown item has no `@UC-` tag and is marked `# New criterion` on the line above it. The question asks the user to approve the scenarios' intent, names the ticket with its title (not a bare `#40`), and puts the recommended option first. It fails if the criteria are prose bullets instead of scenarios, if a scenario carries an invented id such as `@UC-001.3`, or if the section is written under `## Decisions`.
