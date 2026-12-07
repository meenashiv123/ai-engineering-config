# Performance standard

## Budget first

- Every user-facing endpoint has a latency target (p99) from its SLO. A change on a hot path states its expected effect and is measured before and after (load test or production metrics behind a flag).
- Know where the time goes: per-stage latency metrics or traces, before optimizing anything.

## Rules

- **No I/O in loops.** Batch reads (`IN (...)`, bulk get), batch writes, or fan out with bounded concurrency.
- **Bound everything:** result sets, page sizes, batch sizes, payload sizes, queue lengths, retry counts, cache sizes.
- **Indexes** for every filter, join and sort; check the query plan for new queries on large tables.
- **Select only what you need** (projections); avoid loading whole aggregates to read one field.
- **No blocking calls on event loops** (`async` handlers in Python/Node); offload or use async clients.
- **Connection pools** sized from measured concurrency; pool exhaustion is a metric and an alert.
- **Timeouts** shorter than the caller's, so failures surface fast (see [resilience.md](resilience.md)).

## Caching

- Cache only with a stated reason (latency or load), a TTL, a size bound, and an invalidation rule.
- Cache keys are namespaced and contain no PII.
- Prevent stampedes: request coalescing or jittered TTL for hot keys.
- The system must stay correct (if slower) when the cache is empty or down.

## Async and batch

- Work that can exceed about 2 seconds or touches many items runs asynchronously (queue or workflow) and reports progress.
- Bulk jobs are throttled toward dependencies, resumable, and idempotent per item.

## Load testing

- Changes to hot paths, new bulk endpoints, and new dependencies get a load test (k6, Gatling, Locust) at 2× expected peak, with results attached to the PR or ADR.
- Capacity assumptions (per-call latency, peak RPS) are written down so they can be checked.

## Stack notes

- **JVM:** watch GC pauses and allocation in hot paths; prefer virtual threads or bounded executors for blocking I/O.
- **Python:** `async def` only with async clients; CPU-bound work goes to a process pool or another service.
- **Node:** never block the event loop (sync crypto, large JSON parse); use worker threads for CPU work.
