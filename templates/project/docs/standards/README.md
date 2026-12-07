# Engineering standards

Authoritative detail behind the rules in `AGENTS.md`. When a standard and other docs disagree, the standard wins; fix the other doc. Open only the file for the area you are changing.

| Area | File | Open when you… |
|---|---|---|
| Layering, modules, boundaries | [architecture.md](architecture.md) | add a module, class role, or dependency |
| REST/gRPC contracts | [api.md](api.md) | add or change an endpoint |
| Errors and exceptions | [errors.md](errors.md) | throw, catch, or map an error |
| Timeouts, retries, breakers, async | [resilience.md](resilience.md) | call another service, DB, broker, or third party |
| Schema, migrations, transactions | [data-and-migrations.md](data-and-migrations.md) | change a table, collection, index, or query |
| Events, queues, outbox, consumers | [messaging.md](messaging.md) | publish or consume a message |
| Logs, metrics, traces, alerts | [observability.md](observability.md) | add a flow, log line, metric, or alert |
| Secrets, authz, PII | [security-and-pii.md](security-and-pii.md) | touch auth, customer data, config, or logs |
| Latency, queries, caching | [performance.md](performance.md) | touch a hot path, a loop with I/O, or a cache |
| Unit, integration, contract tests | [testing.md](testing.md) | write or fix tests |
| Readability, naming, size limits | [code-quality.md](code-quality.md) | write or refactor any code |
| Flags, rollout, deploy, rollback | [delivery.md](delivery.md) | ship anything risky |
| Review checklist | [code-review.md](code-review.md) | review a PR (human or agent) |
| On-call, incidents, runbooks | [operations.md](operations.md) | add an alert, handle an incident |

Language specifics (Java, Kotlin, Python, TypeScript, Go) are at the end of each file under **Stack notes**.
