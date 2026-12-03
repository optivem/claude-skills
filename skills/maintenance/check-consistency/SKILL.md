---
name: check-consistency
description: Check whether two files or folders that should match (e.g. latest vs legacy configs) are consistent, by listing every item in each side by side and flagging anything present in only one.
argument-hint: "<a> <b>"
---

Check whether `<a>` and `<b>` (files or folders, from `$ARGUMENTS`) are structurally consistent. Read-only: report, never edit. If either is missing, ask for it in one line.

**Consistent means structural parity:** every item (feature, stage, job, type, step, setting, key) in one has an equivalent in the other, unless a difference is documented as intentional (a comment, a README, the repo's `CLAUDE.md`).

## Steps

1. **Pick the unit of comparison** that fits the content: workflow jobs and steps, config keys, types and their members, document sections, files in a folder. For folders, match files by relative path first, then compare matched pairs.
2. **Enumerate each side concretely.** Read both in full and list every item, with its location (`file:line`). Never compare from a quick read or a sample.
3. **Pair them up** by name, or by role when names differ (e.g. `build-java` ↔ `build-dotnet`). Note pairs whose details differ (parameters, order, values).
4. **Never conclude "consistent" or "no changes needed" without the table below.** Gaps must be visible in it, not asserted.

## Report

```
| Item | <a> | <b> | Note |
|---|---|---|---|
| <item> | file:line | file:line | same / differs: <how> |
| <item> | file:line | — | only in <a> |

Only in <a>: …
Only in <b>: …
Differs: …
Documented as intentional: … (where it is documented)
Verdict: consistent | N gaps
```

End with the proposed fix for each gap (which side to change, and how), most important first. Changes need the user's approval and are made outside this skill.
