# Resilience standard

Applies to every outbound call: HTTP, gRPC, database, cache, broker, cloud SDK, third-party API.

## Every call has all five

| Control | Default | Notes |
|---|---|---|
| **Timeout / deadline** | connect 1 s, request 2 s on the critical path; budget-derived elsewhere | Never infinite. The sum of nested timeouts must fit the caller's deadline; propagate deadlines (gRPC does it natively). |
| **Retry** | max 3 attempts, exponential backoff 100 ms -> 1 s, full jitter | Only for retryable errors (timeout, 503, connection reset), and only if the operation is idempotent. Never retry 4xx. Retry at one layer only. |
| **Circuit breaker** | open at 50 % failures over ≥ 20 calls; half-open after 30 s | One breaker per dependency. Breaker state is a metric and an alert. |
| **Bulkhead** | separate pool or concurrency limit per dependency and per workload | A slow dependency or a batch job must not exhaust the threads serving the critical path. |
| **Fallback** | explicit | Either a documented safe default or a fast domain error. Never stale or wrong data silently. |

All values are configuration, per dependency, not literals in code.

## Load and backpressure

- Rate-limit callers (per client or tenant) at the edge; return `429` with `Retry-After`.
- Bound every queue and worker pool. When full, reject or shed load; don't buffer without limit.
- Bulk work goes through a queue or a durable workflow with bounded concurrency and a rate limit toward the dependency.
- Protect the critical path first: interactive single requests get priority over batch and backfill.

## Consistency under failure

- Multi-step operations that span systems use an outbox (local transaction + relay) or a saga/workflow with compensation. Never assume "it won't fail between step 2 and 3".
- Record step status (`PENDING -> DONE | FAILED`) so a crash can resume or compensate.
- Make every step idempotent so a resume or redelivery is harmless.

## Degradation

- Decide per dependency what happens when it is down: fail the request, serve cached data with a staleness bound, or queue for later. Write it in the code and in the runbook.
- Feature flags double as kill switches for non-critical features.

## Testing resilience

- Tests cover: dependency timeout, dependency 5xx, breaker open, retry succeeding on the second attempt, duplicate delivery, and crash between steps.
- Use fault injection (Toxiproxy, WireMock delays, test doubles that throw) in integration tests.

## Stack notes

- **Java:** Resilience4j (TimeLimiter, Retry, CircuitBreaker, Bulkhead); virtual threads still need timeouts.
- **Python:** `tenacity` for retry; `httpx` with explicit `Timeout`; never call blocking I/O inside `async def`; use `anyio`/`asyncio.Semaphore` for bounded concurrency.
- **Node:** `AbortSignal.timeout()`; `p-limit` for concurrency; `opossum` for breakers.
- **Go:** `context.WithTimeout` on every call; `golang.org/x/sync/semaphore` or `errgroup.SetLimit` for fan-out.
