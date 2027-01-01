# A repo's smoke test must pass before every deploy

Status: accepted (2027-01-01), optivem/claude-skills#1114

- **Boundaries**: one setting per repo names the smoke test's command, `null` by default. One script runs it and answers green, red or not run. The plugin's deploy rule calls the script first and deploys only on green. The flows themselves live in the product's repo, never in the plugin.
- **Dependencies**: the plugin depends only on the command's exit code; no test framework is added.
- **Test strategy**: script tests with a stub command: green, red, stopped halfway, none named.
