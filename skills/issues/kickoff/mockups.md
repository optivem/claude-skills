# Mockups

The rule for every UI design Claude makes for the user to approve before a UI is built (a page, a screen, a site, a report view), in any skill or session. Decided in optivem/claude-skills#465.

- **The word**: a **mockup** is a styled, clickable static HTML page with realistic sample data and no real logic. Not a wireframe (grey boxes) and not a prototype (partly working code): say "mockup".
- **Where it lives**: its source is committed in the repo that will build the UI, at `docs/mockups/<name>.html` (`<name>`: short, kebab-case, after the screen or view, e.g. `run-view.html`), with its stylesheet beside it when it has one. Never only in a scratchpad or a session.
- **How the user sees it**: publish it as an artifact from that file, so the user can review it on any device, and republish it from the file on every change (the file is the source, the artifact a view of it). A session that can't publish artifacts gives the file's path instead.
- **Approval**: the build waits for the user's explicit approval of the mockup; feedback changes the file, which is republished and asked again.
- **The build reuses it**: the UI that follows starts from the mockup's template and stylesheet rather than starting over, and replaces the sample data with the real data.

This is not kickoff's prototype: `gh optivem kickoff` names that step `prototype` and writes its throwaway pages to `docs/prototype/`, never to `docs/mockups/` (optivem/claude-skills#989). `/optivem:kickoff` only shows them the same way: from the committed files, published as artifacts.
