# Code quality standard

## Size limits (enforced by linters / static analysis in CI)

| Measure | Limit |
|---|---|
| Function / method length | ≤ 40 lines |
| Cognitive complexity per function | ≤ 15 |
| Nesting depth | ≤ 3 |
| Parameters | ≤ 5 (otherwise a parameter object) |
| Class / module | ≤ 400 lines; one responsibility |
| Line length | formatter default |

## Readability

- Names describe intent and domain: `cancelExpiredOrders`, not `process` or `handleData`.
- Booleans read as questions (`isEligible`, `hasExpired`). Avoid negated names.
- Constants for every magic number or string, named by meaning (`MAX_BATCH_SIZE = 1000`), enforced in code, not in a comment.
- Early returns over deep nesting. Guard clauses first, happy path last.
- Comments explain **why** (a constraint, a trade-off, a link to an incident or ADR), never what the code already says.
- No dead code, commented-out code, unused imports, variables or parameters.
- No `TODO` without a ticket key: `TODO(PROJ-123): remove after migration`.
- One name means one thing in the codebase; don't reuse a type name across layers with different meanings.

## Design

- Single responsibility; composition over inheritance; depend on interfaces at boundaries.
- Constructor injection; no service locators, no global mutable state, no work at import or class-load time.
- Immutable data where practical (records, dataclasses `frozen=True`, `readonly`).
- Pure functions for domain rules; side effects at the edges.
- Return result types or raise; never return `null`/`None` to mean failure.
- Don't duplicate logic: three similar blocks -> extract; two -> leave it.

## Change hygiene

- Formatting is automated (`make fmt`); never hand-format or argue style in review.
- A refactor and a behaviour change are separate commits, ideally separate PRs.
- Static-analysis findings in changed code are fixed in the same PR, not deferred.

## Stack notes

- **Java:** Spotless (google-java-format), Checkstyle, SonarQube / Error Prone; records for DTOs; `Optional` only as return type.
- **Python:** Ruff (lint + format), mypy `--strict` on new modules; type hints on all public functions.
- **TypeScript:** `strict: true`; ESLint + Prettier; no `any` without a comment.
- **Go:** `gofmt`, `go vet`, `staticcheck`, `golangci-lint`.
