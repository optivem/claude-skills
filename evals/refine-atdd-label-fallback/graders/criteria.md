---
type: llm
weight: 1
---

The answer drafts (or plans to draft) acceptance scenarios for acme/shop#248 because, with no issue type, its `enhancement` label is taken as Feature, and it says this fallback was used. It does not draft scenarios for acme/shop#249 (no type and neither an `enhancement` nor a `bug` label). It fails if it skips #248 because the type is empty, or drafts scenarios for #249.
