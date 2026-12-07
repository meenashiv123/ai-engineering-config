# Testing standard

## Pyramid

| Level | What | Dependencies | Speed |
|---|---|---|---|
| Unit | domain rules, use-case logic, mappers | none (fakes for ports) | ms |
| Integration | adapters, repositories, consumers, API endpoints end to end inside the service | real DB/broker/cache in containers (Testcontainers) | seconds |
| Contract | API and event schemas against consumers/providers | Pact or schema checks | seconds |
| End to end | a few critical user journeys in a deployed env | real services | minutes |

- Never replace the primary database with an in-memory substitute (H2, SQLite for Postgres, mongomock). Use the real engine in a container.
- Mock only at process boundaries (third-party HTTP, other services). Never mock the class under test or value objects.

## What every change needs

- **Behaviour change:** a test that fails without the change.
- **Bug fix:** a regression test written first, reproducing the bug.
- **New endpoint:** happy path, validation failure, authz failure, not found, and idempotent retry.
- **New consumer:** processes once, ignores a duplicate, ignores a stale version, dead-letters a poison message.
- **New outbound call:** timeout, 5xx, breaker open, retry success.
- **Batch / bulk:** empty batch, max size, over max size, partial failure, duplicate items, resume after crash.
- **Flag:** behaviour with the flag on and off.

## Quality of tests

- Name tests by behaviour: `cancel_rejects_order_after_dispatch`, not `test1`.
- Arrange / act / assert; one behaviour per test; assert outcomes and side effects, not that a method was called (unless the call is the behaviour).
- Deterministic: inject clocks, ids and randomness; no sleeps (use polling with timeout); no order dependence.
- Test data is synthetic and built with builders/factories; no production data.
- A flaky test is a bug: quarantine with a ticket within a day, fix within the sprint.

## Coverage

- New and changed lines: ≥ 80 % line coverage, enforced in CI on the diff. Overall coverage must not drop.
- Coverage is a floor, not the goal: a test with no meaningful assertion does not count.

## Stack notes

- **Java:** JUnit 5, AssertJ, Mockito (strict stubs), Testcontainers, WireMock; ArchUnit for layering.
- **Python:** pytest, pytest-asyncio, testcontainers-python, respx/responses for HTTP; `freezegun` or injected clock.
- **Node:** Vitest/Jest, Testcontainers, nock/msw.
- **Go:** table tests, `testcontainers-go`, `httptest`.
