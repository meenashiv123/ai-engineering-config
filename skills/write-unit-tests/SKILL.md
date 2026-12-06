---
name: write-unit-tests
description: Write unit tests for a class or uncovered lines, editing test files only, never production code. Use on "write tests for X", "fix coverage", "uncovered lines in <file>".
---

# write-unit-tests

**Tests only.** Never edit production code. If the code is hard to test (static state, hidden dependencies, a wall clock), stop and offer three options: refactor in a separate PR, skip with a ticket, or a workaround.

## Steps

1. Read the target and the **nearest existing test in the same package**. That test is the style guide; match its framework, naming and fixtures.
2. Plan the cases per public method: happy path, each branch and error, boundaries (null, empty, max, duplicate).
3. Mock ports and clients only. Never mock value objects, records or entities.
4. Extend the existing test file if there is one; otherwise mirror the source path.
5. Run only the new or changed test classes, then the repo's coverage command if it has one.

| Stack | Run one test |
|---|---|
| JUnit 5 + Mockito + AssertJ | `./mvnw -pl <module> test -Dtest=FooTest` |
| pytest | `pytest path/test_foo.py -k name` |
| Go | `go test ./pkg/foo -run TestName` |
| Jest/Vitest | `npx vitest run foo.test.ts` |

## Bar

- Assert behaviour, not shape. `verify(save)` or `len(x) == 1` alone proves nothing.
- Name tests `action_scenario_expected`, one behaviour per test.
- Inject a clock; never sleep (use an await helper).
- Cover the failure path and the idempotent or duplicate path for anything retryable.

Commit: `[KEY]: Add unit tests for <Class>`.
