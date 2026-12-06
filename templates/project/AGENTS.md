# AGENTS.md: <service-name>

<!-- Canonical instructions for every agent (agents.md convention). Shims: CLAUDE.md (@AGENTS.md), .cursor/rules, .github/copilot-instructions.md, GEMINI.md.
     Loaded every session, so: ≤ 150 lines, facts only, link to docs/ for detail. Fill or delete each <placeholder>. -->

## Service
<2–3 sentences: capability, callers, what it owns and doesn't.> SLO: <success ≥ 99.5 %, p99 < N ms>.
- In: <APIs, events> · Out: <APIs, events, side effects>
- Stack: <lang/framework + versions> · <source-of-truth DB> · <broker, delivery = at-least-once> · <observability>

## Map
```
<module>/   # <one line>
```
Dependencies flow `<common> → <db> → <core> → <api>`; never import upward.

## Commands
| Goal | Command |
|---|---|
| Build / test / lint | `<make build>` · `<make test>` · `<make lint>` |
| One test | `<./mvnw -pl core test -Dtest=FooTest · pytest -k foo>` |
| Run locally | `<make run>` |

## Rules
- <Errors: wrap or rethrow; never swallow.>
- <Outbound calls: timeout + bounded retry + circuit breaker.>
- <Writes and consumers: idempotent on a named key; publish via outbox.>
- <API: standard envelope; never return raw entities.>
- <Tests: real dependencies (Testcontainers); no in-memory fakes for the primary DB.>
- <Logs: structured JSON, correlation id, no PII.>
- Never edit `<!-- AUTO:BEGIN -->` blocks by hand. No TODO without a ticket key. Never mix a refactor with a behaviour change.

## Git
Branch `<name>/<KEY>-<desc>` (`scripts/new-branch.sh KEY-1 desc`). Commit `[KEY-1]: summary`. Both enforced by `.husky/`. Never `--no-verify` or force-push.

## Skills (`.claude/skills/`, any agent may read them)
| Skill | Use for |
|---|---|
| branch-context | resume / recap branch memory |
| design-review · pr-review | reviewing RFCs and PRs |
| fix-pr-reviews | closing review comments end to end |
| incident-rca | postmortems |
| pii-audit | diffs touching customer data |
| write-unit-tests | coverage gaps |
| release-notes · skill-doctor | changelogs; adding or validating skills |

## Deeper docs
<docs/architecture.md> · <docs/adr/> · <docs/runbooks/>
