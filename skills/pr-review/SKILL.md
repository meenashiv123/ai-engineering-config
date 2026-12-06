---
name: pr-review
description: Review a PR as a tech lead against its design and ticket: 🔴 block, 🟡 follow-up, 🟢 nit, with file:line and failure scenarios. Use on "review PR #N", "should I approve this", "what would you block on".
---

# pr-review

A tech-lead PR review: does this change do what the design and ticket promised, safely, and is it mergeable today? Every finding gets a label so the author knows what is blocking.

## Steps

1. **Load context.** `gh pr view <N>`, `gh pr diff <N>`, the linked ticket and design doc. Note what the PR *claims* (title, description, flag).
2. **Contract check.** Does the diff implement what the design says? Flag drift both ways: design items missing, unplanned behaviour added.
3. **Correctness pass**, for each changed function:
   - Inputs validated and bounded? (sizes, nulls, duplicates)
   - Every external call: error handled, timeout set, retry bounded? `TODO: handle errors` on a critical path is a blocker.
   - Side effects ordered safely? (write → call → publish; what if the middle step fails)
   - Idempotent under retry or duplicate delivery?
   - Concurrency: sync loop over N remote calls inside an async handler? Shared mutable state?
4. **Security and data.** Injection, authz on the new endpoint, PII in logs, secrets.
5. **Tests.** Do they assert behaviour or only shape (`len(results) == 1`)? Is the failure path tested? Is the flag-off path tested?
6. **Operability.** Logs, metrics, flag behaviour, rollback. Is the flag checked at the right layer?
7. **Hygiene.** Module-level singletons, undefined names, dead code, naming.
8. **Write the review:**

```
## Decision: Request changes | Approve with follow-ups | Approve
### 🔴 Blocking
- file:line — issue — failure scenario — suggested fix
### 🟡 Accept with follow-up ticket
- issue — why it can wait — ticket to create
### 🟢 Nits (optional)
### 👍 What's good
```

Tone: ask questions on intent ("what happens if…?"), be direct on defects. Praise specifics.

## Anti-patterns

- ❌ Approving because the tests are green. Tests that assert only shape prove nothing.
- ❌ 40 comments with no labels. The author can't tell blocker from preference.
- ❌ Blocking on style that a linter should own; add the lint rule instead.
- ❌ Reviewing the diff without the design. Half of real defects are contract drift.

## Validation

Every 🔴 has file:line and a failure scenario. The decision matches the findings (any 🔴 ⇒ Request changes).
