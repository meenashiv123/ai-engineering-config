# Messaging standard (events, commands, queues)

## Delivery model

- Assume **at-least-once** delivery and **no global ordering**. Exactly-once is not a property you get from a broker; you build it from idempotent producers and consumers.

## Publishing: the outbox

1. In the same database transaction as the state change, insert the event into an `outbox` table.
2. A relay (poller or CDC) publishes outbox rows and marks them sent; it retries until the broker acknowledges.
3. Never publish directly after commit (lost on crash) or before commit (phantom event on rollback).

## Event contract

```json
{ "eventId": "evt_01HZX...", "type": "order.cancelled", "version": 2,
  "occurredAt": "2026-05-22T10:00:00Z", "correlationId": "c-7f3a",
  "aggregateId": "ord_123", "aggregateVersion": 7,
  "data": { "orderId": "ord_123", "reason": "CUSTOMER_REQUEST" } }
```
- `eventId` is unique: consumers dedupe on it.
- `aggregateVersion` lets consumers ignore stale or out-of-order events.
- Partition or routing key = aggregate id, so events for one entity stay in order.
- Events carry ids and facts, not PII; consumers fetch details they are authorized to see.
- Schemas are versioned and registered (JSON Schema, Avro, Protobuf). Changes are additive; breaking changes get a new type or version and a dual-publish window.
- Name events in past tense for facts (`order.cancelled`) and imperative for commands (`cancel-order`).

## Consuming

- **Idempotent:** record processed `eventId` under a unique constraint in the same transaction as the side effect.
- **Ordered where it matters:** compare `aggregateVersion` with the stored version; drop or park older ones.
- **Retry:** transient failures retry with backoff (bounded, e.g. 5 attempts); then dead-letter with error code, attempts and correlation id.
- **DLQ:** monitored, alerting on growth, with a documented replay command. A DLQ nobody watches is data loss.
- **Poison messages** never block a partition: skip to DLQ after max attempts.
- Consumers are thin entry points that call the same use cases as the API.

## Fan-out and notifications

- Bulk operations must not produce a burst of user-facing notifications: aggregate (digest) or throttle per recipient.
- Track consumer lag per group as a metric with an alert on sustained growth.

## Stack notes

- **Kafka:** `acks=all`, idempotent producer on; key by aggregate id; commit offsets after the side effect; consumer `max.poll.interval` above worst-case processing time.
- **RabbitMQ:** publisher confirms; quorum queues; manual ack after the side effect; dead-letter exchange per queue; prefetch bounded.
- **SQS/SNS:** visibility timeout above processing time; redrive policy to a DLQ; FIFO + message group id when order matters.
