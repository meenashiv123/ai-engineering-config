# API standard

## Envelope

Success (single object, list, or page):
```json
{ "data": { "id": "ord_123", "status": "CONFIRMED" }, "meta": { "correlationId": "c-7f3a" } }
{ "data": [ ... ], "meta": { "page": 2, "size": 50, "total": 1340, "nextCursor": "eyJpZCI6...", "correlationId": "c-7f3a" } }
```
Error (one shape, produced in one place: the global error handler):
```json
{ "error": { "code": "ORDER_NOT_ELIGIBLE", "message": "Order cannot be cancelled after dispatch.",
             "retryable": false, "details": [{ "field": "slot", "issue": "in_past" }] },
  "meta": { "correlationId": "c-7f3a" } }
```
- `code` is stable, upper snake case, and documented. Clients branch on `code`, never on `message`.
- `message` is safe for end users: no stack traces, SQL, hostnames, class names or internal ids.
- Never return persistence entities. Map to response DTOs; omit null fields.

## Status codes

| Situation | Code |
|---|---|
| Created / accepted for async processing | 201 / 202 + `Location` or status URL |
| Validation failed | 400 (or 422 for semantic validation) |
| Not authenticated / not allowed | 401 / 403 |
| Not found, or exists but caller may not know | 404 |
| Conflict: version mismatch, duplicate key with different payload | 409 |
| Rate limited | 429 + `Retry-After` |
| Dependency failed or timed out | 502 / 503 / 504, `retryable: true` |

## Input

- Validate at the boundary: types, formats, lengths, ranges, enums, and **maximum batch or page size**.
- Timestamps are ISO-8601 with an offset (`2026-05-22T10:00:00+05:30`), stored in UTC. Money is integer minor units plus currency.
- Reject unknown fields on write endpoints when the framework allows it.

## Idempotency

- Every non-GET endpoint that a client might retry accepts an `Idempotency-Key` header.
- Same key and same payload: return the stored first response. Same key and different payload: `409`.
- Keys are stored with the response for at least 24 hours, under a unique constraint.

## Bulk and long-running operations

- Over about 25 items or 2 seconds: return `202` with an operation id; expose `GET /operations/{id}` with progress and a per-item result (`ok`, `failed` with `code` and `retryable`). Optionally call a webhook on completion.
- Partial success is a normal outcome, not an error.

## Lists

- Every list is paginated (cursor-based for large or changing sets) with a maximum page size enforced by the server.
- Filtering and sorting only on indexed fields.

## Compatibility

- Additive changes only within a version: new optional fields, new endpoints, new enum values that clients tolerate.
- Removing or renaming a field, changing a type, or tightening validation is breaking: new version, deprecation header, and a migration window with usage metrics.
- The OpenAPI/proto spec is generated or checked in CI; it is the contract.

## Stack notes

- **Spring:** one `@RestControllerAdvice`; Bean Validation on DTOs; `ResponseEntity<ApiResponse<T>>`.
- **FastAPI:** Pydantic models with `extra="forbid"`; one exception handler set; `async def` only for non-blocking work.
- **gRPC:** use `google.rpc.Status` with error details; set deadlines on every call; never reuse field numbers.
