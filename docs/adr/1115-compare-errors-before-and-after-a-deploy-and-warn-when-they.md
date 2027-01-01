# Compare errors before and after a deploy, and warn when they rise

Status: accepted (2027-01-01), optivem/claude-skills#1115

- **Boundaries**: the plugin does the comparing and the warning. Each product supplies one command that lists its errors (kind, count, last time); a new setting names that command. The plugin knows nothing about how a product stores errors.
- **When**: the deploy notes the errors before it starts and compares again as its last step, 15 minutes after it ends unless the product sets another time. It can also be run by hand.
- **Result**: new kinds and doubled kinds are listed as a warning; a list that can't be read is shown as unknown. It never undoes or blocks a deploy.
- **Dependencies**: no new outside service or package.
- **Test strategy**: script tests with made-up error lists: a new kind, a doubled kind, no rise, unreadable.
