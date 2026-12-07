---
name: pii-audit
description: Scan a diff or repo for PII leaking into logs, MDC, caches or toString, and fix it. Use before a PR touching customer data, or on "PII audit", "is this safe to log", "check for PII leaks".
allowed-tools: Bash("${CLAUDE_SKILL_DIR}/scripts/pii-scan.sh" *)
---

# pii-audit

## Run

```bash
"${CLAUDE_SKILL_DIR}/scripts/pii-scan.sh" --staged     # or --vs-base (PR scope) · --all (whole repo)
```

The scan is heuristic, so confirm each hit by reading the line in context.

## Check for

1. Log calls carrying email, phone, DOB, address, national IDs, tokens or OTPs.
2. Entity `toString()` in log arguments (Lombok and dataclass reprs dump every field).
3. Raw request or response body logging on endpoints that carry PII.
4. PII written into MDC or tracing baggage.
5. Cache keys or values holding PII with no masking or TTL.

## Fix

- Log an id or hash instead of the value. If the value is truly needed, mask it with a shared helper (propose one if none exists).
- Log selected safe fields, never the whole entity.
- A real false positive gets `// pii-scan: allow - <reason>` on that line. Never suppress the scan globally.
- Encryption at rest for sensitive fields follows the repo's existing pattern. If there is none, propose an ADR; don't add ad-hoc crypto.

Never log: passwords, JWTs or session tokens, OTPs, full national IDs, full DOB, full address, auth headers, cookies.

Done when the scan exits 0 and every allow-comment has a reason.
