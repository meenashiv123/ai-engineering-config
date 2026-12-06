---
name: design-review
description: Review a design doc, RFC or ADR before build: failure modes, idempotency, data, rollout gates, measurability. Outputs a block / justify / approve verdict. Use on "review this design", "RFC feedback", "is this architecture sound".
---

# design-review

Reviews a design the way a tech lead would in a design review: find what will hurt in production, ask the author to justify what isn't justified, approve what is sound. Output is a decision, not a lecture.

## Steps

1. **Restate the problem in two lines.** What user or business outcome, and which metric proves it. If the doc doesn't say, that is finding #1.
2. **Check goals vs design.** For each stated goal, find the design element that delivers it. A goal with no mechanism, or a mechanism with no goal, is a finding.
3. **Check known issues are addressed first.** List the current-state bugs, tech debt and unfinished migrations mentioned anywhere. Does the design fix them, depend on them, or amplify them? Building on a known defect is a blocker.
4. **Walk the failure modes.** For each step in the flow:
   - What if this step fails? Times out? Succeeds but the response is lost?
   - What if the message is delivered twice? Out of order?
   - Is there a partial-failure state between two writes (DB write, then RPC, then publish)? Name the inconsistency window. Look for the dual-write problem; propose an outbox or a saga.
   - Where is the idempotency key, and who enforces it?
5. **Data and storage choices.** Is a datastore change justified by a measured problem? Migration plan (dual-write → backfill → verify → cutover → rollback)? Who consumes the old store (audit, analytics, compliance)?
6. **Scale and latency.** Does the design make the stated latency target reachable? Batch sizes, fan-out, sync vs async, timeouts, rate limits on downstreams.
7. **Rollout and rollback.** Flag strategy, cohort selection, **go/no-go metrics per stage**, the kill-switch, and how state written under the new path is handled on rollback.
8. **Observability.** Which dashboards, SLOs and alerts exist *before* the first percent of traffic.
9. **Write the review** in this shape:

```
## Verdict: Approve | Approve with changes | Needs another round
## Blockers (must change before build)
1. <finding> — failure scenario — proposed fix
## Justify (author must answer in the doc)
1. <question> — why it matters
## Approve as-is
- <what is sound and why>
## Suggested sequencing
<what to ship first, which flag stage gates on which metric>
```

## Anti-patterns

- ❌ Style nits in a design review. Save them for the PR.
- ❌ "Consider X" without a failure scenario. Every finding names what breaks.
- ❌ Rewriting the design yourself. Ask the question; let the author own the answer.
- ❌ Approving a rollout plan that is calendar-based rather than metric-gated.

## Validation

Each blocker has a concrete failure scenario and a fix. The verdict is one of the three values. Every stated goal maps to a mechanism or a finding.
