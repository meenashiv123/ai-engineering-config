# Delivery standard (flags, rollout, deploy, rollback)

## Pipeline

- Trunk-based: short-lived branches (≤ 2 days), small PRs (≤ ~400 changed lines), merged behind flags when incomplete.
- Every merge to the main branch is deployable. CI runs `make verify`, security scans, and builds one immutable artifact promoted through environments.
- Deploys are automated, repeatable and small. Track DORA: deploy frequency, lead time, change-failure rate, time to restore.

## Feature flags

- Risky changes (new flows, data paths, dependencies, behaviour visible to users) ship dark behind a flag.
- Evaluate flags per **stable unit** (user, tenant, account) so a percentage rollout is sticky and comparable.
- Flags have an owner and an expiry date; remove the flag and dead branch within 30 days of 100 %.
- Every flag doubles as a kill switch, tested in staging: turning it off restores old behaviour in seconds.

## Rollout: metric-gated, not calendar-gated

| Stage | Exposure | Gate to move on (all must hold for the soak period) |
|---|---|---|
| 0 | internal / test accounts | functional checks pass, dashboards live |
| 1 | 1–5 % | error rate and p99 within SLO; no new error codes; duplicates = 0 |
| 2 | 25 % | same, for ≥ 24 h including a peak period |
| 3 | 100 % | same; flag cleanup ticket created |

- Stages advance on metrics, not dates. Any gate breach -> turn the flag off, then investigate.
- Compare the flag cohort with control on the same dashboard.

## Rollback

- Every PR that changes data, contracts or flags states its rollback: flag off, redeploy previous artifact, or forward-fix (with reason).
- Data written under a new path must remain readable after rollback (expand -> migrate -> contract; see [data-and-migrations.md](data-and-migrations.md)).
- Database migrations are never rolled back by hand in production; they are reverted with a new forward migration.

## Change freezes and error budgets

- When a service has exhausted its error budget, feature rollouts pause and reliability work takes priority until the SLO recovers. Exceptions need a written sign-off with a date to return to reliability.

## Emergency bypass

- Hooks and checks are never skipped (`--no-verify`) in normal work.
- In a production emergency, `make bypass-enable DURATION=30 REASON="incident INC-42: hotfix"` enables a time-boxed bypass; every use is logged to an audit file and must be followed by a PR that passes all checks within one business day.
