---
name: audit
description: Find Claude Code features the workflow doesn't use yet and token waste in skills, agents and CLAUDE.md files - both by default; --features or --tokens runs one.
argument-hint: "[--features | --tokens] [--repo <name>... | --workspace] [token audit: paths or globs] [--apply] [--dry-run] [\"<file> runs ~N× per ticket\"]"
disable-model-invocation: true
---

Audit how the workflow uses Claude Code, in two reviews (optivem/claude-skills#562). Start every bash command with `S="${CLAUDE_SKILL_DIR}/../../../scripts"`, then call `bash "$S/<name>.sh"`. Settings per repo (docs/settings.md): `bash "$S/config.sh" --get <key> <clone dir>`.

## Input

`$ARGUMENTS` (empty: none):

- **Nothing**: both reviews, the feature audit first, then the token audit.
- **`--features`**: only the feature audit: read [features.md](features.md) and follow it (its repos: the [Scope flags](../../issues/shared-rules.md), so the current repo by default (`--scope` for the scope.json repos), as features.md step 0 resolves them).
- **`--tokens`**: only the token audit: read [tokens.md](tokens.md) and follow it. Its own arguments (paths or globs, `--apply`, `--dry-run`, a load-frequency weight) go to it, and they imply `--tokens` when given without a flag.

## Steps

1. **Feature audit** (not with `--tokens`): [features.md](features.md): what Claude Code offers today against what is set up; the gaps the user accepts are filed, and the date goes on the newest `Implement run` tracking issue's `Last audit:` line, so `/optivem:implement` offers this audit again only a month later.
2. **Token audit** (not with `--features`): [tokens.md](tokens.md): token waste in skills, agents and `CLAUDE.md` files, with behaviour-preserving edits proposed (or applied with `--apply`).
3. **Report** in the Report format ([shared-rules.md](../../issues/shared-rules.md)): one Verdict for the whole run, then each review's **Needs your attention** and **FYI** under its own heading (*Features*, *Tokens*).

## Rules

- Read-only, apart from what each review's file allows: the feature audit files the accepted gaps and records its date; the token audit edits files only with `--apply`.
- Each review reads its file only when it runs, so `--features` never loads the token audit's text, nor the reverse.
