# Data and migrations standard

## Ownership

- Each service owns its data. Other services read it through APIs or events, never through its tables or collections.
- The source of truth for each entity is named in `docs/architecture.md`. Caches and read models are derived and rebuildable.

## Modelling

- Primary keys are opaque and non-sequential in public APIs (`ord_01HZX...`, UUIDv7/ULID).
- Every mutable row or document has `created_at`, `updated_at` (UTC) and a `version` for optimistic locking.
- Audit tables are append-only. Record who (actor id), what, when, and the correlation id.
- Enforce invariants in the database where possible: `NOT NULL`, foreign keys, unique constraints, check constraints.
- Idempotency keys and event ids live under a unique constraint; that constraint is the deduplication mechanism.

## Concurrency

- Concurrent updates use optimistic locking (`WHERE id = ? AND version = ?`; zero rows updated -> `409`/retry) or a scoped lock with a timeout.
- Never read-then-write without a lock or version check when two requests can race on the same entity.
- Keep transactions short. No remote calls inside a database transaction.

## Migrations: expand -> migrate -> contract

1. **Expand:** add new columns, tables or indexes (nullable or defaulted). Old and new code both work.
2. **Migrate:** backfill in batches (e.g. 1,000 rows, throttled, resumable, idempotent); dual-write if needed; verify counts.
3. **Contract:** remove old columns only after no deployed code reads them, in a later release.

- Every migration is versioned (Flyway, Liquibase, Alembic, goose, migrate), reviewed, and runs in CI against a real database.
- Create indexes concurrently / online on large tables. Estimate lock time before running.
- No destructive change (drop, rename, type narrowing) in the same release as the code change that needs it.
- A migration has a rollback note: how to undo it, or why it is forward-only and safe.

## Queries

- Index every filter, join and sort field; check the plan (`EXPLAIN`) for new queries on large tables.
- Select only needed columns or fields; no `SELECT *` in application code.
- Every query that can return many rows is bounded (pagination or limit).
- No query or remote call inside a loop; batch it (`WHERE id IN (...)`, bulk write).

## Retention and privacy

- Every table holding personal data has a retention rule and a deletion path. See [security-and-pii.md](security-and-pii.md).
- Prefer TTL or partitioning (by time) for high-volume append data over periodic big deletes.

## Choosing a datastore

- Changing or adding a datastore needs an ADR with the measured problem, the migration and dual-run plan, the rollback plan, and the impact on transactions (outbox), analytics consumers and on-call.

## Stack notes

- **Relational (PostgreSQL/MySQL):** outbox table in the same transaction; partition append-only tables by time; `statement_timeout` set.
- **Document (MongoDB):** index fields in equality -> sort -> range order; avoid unbounded arrays; use transactions only when a single-document write cannot hold the invariant.
- **Redis:** every key has a TTL and a namespace prefix; never the source of truth.
