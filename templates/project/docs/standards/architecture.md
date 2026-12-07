# Architecture standard

## Layers and dependency direction

```
api (controllers, consumers, schedulers)  ->  application (use cases, transactions)  ->  domain (entities, rules, ports)
                                                                                         ↑
                                     infrastructure (DB, broker, HTTP clients) implements domain ports
```

- Dependencies point inward. Domain code imports nothing from api or infrastructure, and nothing framework-specific where avoidable.
- **api layer:** parse, validate, authorize, call one use case, map the result. No business rules, no repository calls.
- **application layer:** one class or function per use case; owns the transaction boundary and orchestration.
- **domain layer:** invariants, state transitions, value objects. Pure and unit-testable without containers.
- **infrastructure layer:** adapters behind interfaces (ports). Translates driver and protocol errors into domain errors.
- Consumers and scheduled jobs are entry points like controllers: thin, and they call the same use cases.

## Modules

- Split by business capability (orders, billing), not by technical type (all controllers, all repositories).
- A module exposes a small public API; everything else is internal. No reaching into another module's tables.
- Shared libraries hold contracts and utilities only, never business rules.
- Cross-module calls go through the public API or events, never through shared mutable state.

## Reuse the single path

- Bulk, batch and async variants reuse the same use case as the single-item path. A batch is a loop or a fan-out over `handleOne`, never a second copy of the logic.
- Validation, eligibility and authorization rules live once, in the domain or application layer, and every entry point goes through them.

## Decisions

- A new datastore, broker, framework, or cross-team dependency needs an ADR in `docs/adr/NNNN-title.md`: context, options, decision, consequences, and how it will be rolled back.
- An ADR must name the measured problem it solves. "Scales better" without numbers is not a reason.

## Stack notes

- **Java/Kotlin (Spring):** constructor injection only; `@Transactional` on application services, never on controllers; enforce layering with ArchUnit tests.
- **Python:** package per capability; dependency injection through constructors or a container; no work at import time; enforce boundaries with import-linter.
- **TypeScript/Node:** feature folders; ports as interfaces; enforce boundaries with dependency-cruiser or ESLint boundaries.
- **Go:** `internal/` for non-public packages; interfaces defined by the consumer; no package-level mutable state.
