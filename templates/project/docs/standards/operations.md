# Operations standard (on-call, incidents, runbooks)

## On-call readiness for any new flow

- Dashboard (RED + business metric + dependency health), SLO burn alerts, and a runbook entry exist before the flow leaves 0 % rollout.
- Runbooks live in `docs/runbooks/`, one file per alert named after it (e.g. `docs/runbooks/order-api-error-budget-burn.md`): what the alert means, how to confirm impact, the first three safe actions (flag off, scale, fail over), how to escalate, and links to dashboards and logs queries.

## Alerts

- Page only for user impact that needs action now (SLO fast burn, data at risk). Everything else is a ticket or a daytime notification.
- Every alert has an owner, a severity and a runbook. An alert acknowledged with no action twice is retuned or removed.
- Weekend and night pages are reviewed weekly; unacknowledged pages are an ownership problem to fix, not noise to ignore.

## Severity

| Sev | Meaning | Response |
|---|---|---|
| 1 | Critical journey down or data loss / exposure | page immediately, incident lead, status updates every 30 min |
| 2 | Major degradation or SLO fast burn | page, mitigate within hours |
| 3 | Partial impact, workaround exists | fix in working hours, tracked |
| 4 | No user impact | ticket |

## During an incident

1. **Mitigate first:** flag off, roll back, scale, fail over. Diagnose after users are safe.
2. One incident lead; one channel; timestamped notes as you go.
3. Communicate impact in user terms, what is being done, and when the next update is.
4. Don't run ad-hoc writes against production data without a second person and a written command.

## After an incident

- Postmortem within 5 working days for Sev 1–2 (use the `incident-rca` skill): timeline, impact, root cause (5 whys, contributing factors), what went well, and actions with owners and dates.
- Blameless: focus on the system and the missing safeguards, not the person.
- Every action is a ticket; prevention actions (tests, alerts, hooks, checks) are preferred over "be more careful".
- Track repeat incidents: the same root cause twice means the previous actions didn't work.

## Toil

- Track recurring manual work (reruns, data fixes, manual approvals). Anything done more than twice a month gets automated or eliminated.
- Keep operational load visible in sprint planning (interrupts, on-call) instead of hiding it inside feature estimates.
