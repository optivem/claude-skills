# Add a mobile-review skill: mockups as one PNG per turn while the user is on the phone

Status: accepted (2026-12-31), optivem/claude-skills#1013

- **Boundaries**: a new skill holds the phone rules; a new script renders one mockup page to a phone-width PNG; refine and `mockups.md` point to the skill. "On" is remembered on this computer until "off", so a /clear keeps it.
- **Dependencies**: the installed Chrome or Edge in headless mode (new external dependency; a clear error when there is none), no package per repo.
- **Test strategy**: script tests with a stubbed browser (arguments, missing browser, failed render); one real render when a browser is present.
