# Glossary per repo: skills use the agreed words and propose a line on each correction

Status: accepted (2026-12-31), optivem/claude-skills#1015

- **Boundaries**: one new repo setting naming the glossary file (default `docs/glossary.md`); the shared rules own when it is read and when a line is proposed, the skills only point to them; setup offers a starter file.
- **Dependencies**: none new; refine, implement (and its worker) and the mockup rules depend on the shared rule. A missing file changes nothing.
- **Test strategy**: rule tests that each of those skills names the rule; the settings schema and default are checked by the existing config tests. No script reads the glossary.
