# Observability standard (logs, metrics, traces, alerts)

## Logs

- Structured JSON to stdout. Required fields: `timestamp`, `level`, `service`, `env`, `version`, `message`, `correlationId`, `traceId`.
- Add business context as fields, not inside the message: `orderId`, `tenantId`, `operation`, `outcome`, `errorCode`, `durationMs`.
- `correlationId` is taken from the inbound request (or created at the edge), stored in the logging context (MDC / contextvars / AsyncLocalStorage), and forwarded on every outbound HTTP header, gRPC metadata and message header. Async tasks and thread pools must copy it.
- **Levels:** `ERROR` needs a human (failed request, data at risk). `WARN` is unusual but handled (retry, fallback, validation reject spike). `INFO` is a business event once per operation (order created, batch completed). `DEBUG` is off in production by default.
- **Once per event:** log a logical event in one place, an exception once where it is handled. No "entering method" logs.
- **Never log:** secrets, tokens, passwords, full request or response bodies, or personal data (names, phone, email, address, government ids, card data). Use ids. See [security-and-pii.md](security-and-pii.md).

## Metrics

- **RED for every endpoint, consumer and job:** rate, errors (by `errorCode`), duration histogram (p50/p95/p99).
- **USE for resources:** pool utilisation, queue depth, consumer lag, breaker state.
- **Business metrics** for the outcome the service exists for (orders confirmed, payments captured, duplicates detected).
- Labels are low-cardinality: never ids, emails or raw paths as labels.
- Per-stage latency for multi-step flows (validate, decide, call dependency, persist, publish), so you know where time goes.

## Traces

- OpenTelemetry instrumentation for inbound and outbound HTTP/gRPC, DB and broker calls. Propagate `traceparent` across messages.
- Sample errors and slow requests at 100 %; sample the rest by rate.

## SLOs and alerts

- Each user-facing capability has an SLO: availability (e.g. 99.5 % success over 30 days) and latency (e.g. p99 < 800 ms).
- Alert on **error-budget burn rate** (fast: 2 % of budget in 1 h; slow: 5 % in 6 h), not on single threshold blips.
- Every alert: owner, severity, dashboard link, runbook link. An alert nobody acts on is deleted or fixed, not muted.
- Review alert noise monthly: anything that fired and needed no action gets retuned.

## Before rollout

A new flow does not leave 0 % until its dashboard shows RED metrics, its SLO burn alert exists, and its runbook entry is written. Rollout gates in [delivery.md](delivery.md) read these metrics.

## Stack notes

- **Java:** SLF4J + Logback JSON encoder; MDC filter; Micrometer + OpenTelemetry agent; wrap executors with context propagation.
- **Python:** `structlog` or `python-json-logger`; `contextvars` for correlation id; OpenTelemetry SDK; Prometheus client histograms.
- **Node:** `pino`; AsyncLocalStorage for context; OpenTelemetry auto-instrumentation.
- **Go:** `log/slog` JSON handler; context-carried ids; OpenTelemetry.
