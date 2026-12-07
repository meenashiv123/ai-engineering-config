# Code review checklist

Label every comment: **[block]** (must fix before merge) · **[follow-up]** (ticket, can merge) · **[nit]** (optional). Cite `file:line` and the failure scenario, not just the rule.

## 1. Context
- [ ] PR links the ticket and design; description says why, what, how verified, risk and rollback.
- [ ] The change matches the agreed design; deviations are explained.
- [ ] Size is reviewable (≤ ~400 lines) and does one thing.

## 2. Correctness
- [ ] Business rules and validation are applied on every entry point (API, batch, consumer, job).
- [ ] Retries and redeliveries are safe: idempotency key or dedup on event id, under a unique constraint.
- [ ] State change and event publish are atomic (outbox), or the inconsistency window is handled.
- [ ] Concurrent updates to the same entity are guarded (version check or lock).
- [ ] Edge cases: empty, max size, duplicates, time zones, nulls, partial failure.

## 3. Failure behaviour
- [ ] Every outbound call has a timeout, bounded retry for transient errors only, and a breaker.
- [ ] Errors are not swallowed; retryable vs terminal is clear; the caller gets a useful error code.
- [ ] Long or bulk work is async with bounded concurrency; nothing blocks an event loop or the critical-path pool.

## 4. Security and privacy
- [ ] Authorization on the specific resource; tenant scoping from a trusted context.
- [ ] Input bounded and validated; parameterized queries.
- [ ] No secrets, and no PII in logs, metrics, traces, errors or fixtures.

## 5. Data
- [ ] Migrations are expand -> migrate -> contract and reversible or explicitly forward-only.
- [ ] New queries are indexed and bounded; no I/O in loops.

## 6. Observability
- [ ] Structured logs with correlation id, once per event, right level.
- [ ] RED metrics and an SLO alert for new flows; dashboard exists before rollout.

## 7. Code
- [ ] Layering respected; batch reuses the single-item path; no logic in controllers or consumers.
- [ ] Readable names, no dead code, constants instead of magic values, no TODO without a ticket.
- [ ] Dependencies injected; nothing built at import time.

## 8. Tests
- [ ] A test fails without this change; failure paths are tested, not just the happy path.
- [ ] Integration tests use real dependencies in containers; tests are deterministic.

## 9. Delivery
- [ ] Behind a flag evaluated per stable unit if risky; rollout gates and kill switch defined.
- [ ] Backward compatible API, event and schema changes, or versioned with a migration window.

## How to deliver the review
- Lead with a one-line verdict and the top blockers. Group repeated issues into one comment.
- If many blockers trace to an unreviewed design, stop and agree the design first (a short call or pairing), then re-review a smaller PR.
- Approve when blockers are fixed; don't hold a PR hostage to nits.
