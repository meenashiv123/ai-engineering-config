---
name: incident-rca
description: Write a blameless, evidence-backed RCA: timeline, 5 whys, contributing factors, owned prevent/detect/mitigate actions. Use on "write the RCA", "postmortem", "root cause of the prod issue".
---

# incident-rca

Blameless, evidence-first RCA. Every claim cites a log line, metric, commit or a reproduction. Ends in action items with owners and dates, ranked by how much recurrence risk they remove.

## Steps

1. **Collect facts before theories.** Detection time, impact window, blast radius (users, requests, money), and how it was mitigated. Pull from logs, metrics, deploy history, `git log` on touched paths.
2. **Build the timeline** (UTC, one line per event): change deployed → first symptom → detection → escalation → mitigation → resolution. Note the gaps: time-to-detect and time-to-mitigate are findings in their own right.
3. **Reproduce if you can.** A minimal harness (docker-compose, script, failing test) beats any narrative. Record the exact command.
4. **5 whys to a systemic cause.** Stop at a process or design cause, not a person. "Engineer forgot X" → why was forgetting X possible?
5. **Contributing factors:** missing test, missing alert, noisy alert that trained people to ignore it, unclear ownership, unfinished migration, missing idempotency.
6. **Action items**: each has an owner, a date and a type: *prevent* (removes the cause), *detect* (alerts sooner), *mitigate* (shrinks blast radius). At least one *prevent*.
7. **Write it:**

```
# RCA: <title>  (Sev-N, <date>)
## Summary (3 lines: what, impact, cause)
## Impact
## Timeline (UTC)
## Root cause (with evidence links)
## Contributing factors
## What went well / what didn't
## Action items  | # | action | type | owner | due |
## Reproduction
```

## Anti-patterns

- ❌ Naming a person as the root cause.
- ❌ "Add more monitoring" without the exact alert, threshold and owner.
- ❌ Action items with no date. They never ship.
- ❌ Closing the RCA before the *prevent* item has a ticket.

## Validation

Every causal claim has evidence. Timeline shows detect and mitigate durations. At least one *prevent* action has an owner and a date.
