# Error-handling standard

## Rules

1. **Never swallow.** An empty catch, or a catch that only logs and continues, is a bug unless a comment explains why continuing is correct.
2. **Wrap with context or rethrow.** Add what you were doing (`"loading order ord_123"`), keep the cause.
3. **Translate at the boundary.** Adapters turn driver, HTTP and broker errors into domain errors (`DependencyUnavailable`, `NotFound`, `Conflict`). Domain code never sees SQL or HTTP exceptions.
4. **Log once,** where the error is handled (usually the global handler or the consumer's error path), with the cause and stack trace. Lower layers add context and rethrow; they don't log the same error again.
5. **Classify** every error as retryable (timeouts, 503, connection reset, deadlock) or terminal (validation, not found, forbidden, business rule). Retry logic and clients depend on it.
6. **Fail fast on bad input,** fail safe on dependencies: validation errors return immediately; dependency errors trip the breaker and surface a clear domain error.

## Hierarchy

```
DomainError (code, retryable)
├── ValidationError        400   terminal
├── NotFoundError          404   terminal
├── ConflictError          409   terminal   (version mismatch, idempotency payload mismatch)
├── ForbiddenError         403   terminal
├── BusinessRuleError      422   terminal   (e.g. NOT_ELIGIBLE)
└── DependencyError        503   retryable  (timeout, unavailable, breaker open)
```
The global handler maps this hierarchy to the API error shape in [api.md](api.md). Unknown exceptions map to 500 with a generic message and are logged at ERROR.

## Messaging and jobs

- Consumers: retryable error -> retry with backoff (bounded); terminal error or retries exhausted -> dead-letter queue with the error code and correlation id. Never block a partition forever on one poison message.
- Batch jobs record a per-item outcome; one failing item must not abort the rest.

## Don't

- Don't use exceptions for normal control flow.
- Don't return `null` or a magic value to mean "failed"; return a result type or raise.
- Don't expose stack traces, SQL, file paths or internal messages to callers.
- Don't catch broad base exceptions (`Exception`, `Throwable`, bare `except:`) except in the top-level handler.

## Stack notes

- **Java:** unchecked domain exceptions; `Optional` for "may be absent", never `null` returns.
- **Python:** custom exception classes per category; `raise ... from err` to keep the cause.
- **Go:** wrap with `fmt.Errorf("loading order %s: %w", id, err)`; check with `errors.Is` / `errors.As`.
- **TypeScript:** typed error classes with `code`; never throw strings; handle every rejected promise.
