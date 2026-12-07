# Token budget

Every line an agent loads costs tokens on each request and competes for its attention. This config is built around Claude Code's load tiers:

| Tier | What | When it costs |
|---|---|---|
| **every turn** | skill `name` + `description` · user `CLAUDE.md` · project `AGENTS.md` + `CLAUDE.md` | every request, every session |
| **on invoke** | `SKILL.md` body | once the skill is used (kept until compaction) |
| **on demand** | `skills/*/references/*.md` | only if the model opens the link |
| **zero** | `scripts/`, `hooks/` | executed, never read; only their stdout counts |

## Rules that keep it cheap

1. **Descriptions ≤ 300 chars**: what it does and when to use it, plus 2–3 trigger phrases. No trigger-phrase dumps (the old branch-context description was 1,708 chars on *every* turn).
2. **Bodies ≤ 120 lines**, steps only. Anything the model already knows (what a unit test is) is cut. Detail goes to `references/`, one level deep.
3. **`disable-model-invocation: true`** for skills only a human triggers (`release-notes`). Their description leaves context entirely.
4. **Scripts are run, not read.** Bodies say `"${CLAUDE_SKILL_DIR}/scripts/x.sh"`, and `allowed-tools` pre-approves read-only scripts, so no prompt round-trips.
5. **No duplication:** skills don't restate `AGENTS.md`; `CLAUDE.md` is `@AGENTS.md` plus Claude-only lines; no slash commands that mirror skills; no "When to invoke" section repeating the description.
6. **Hook output is capped:** SessionStart injects about 150 tokens (branch, dirty count, summary, top 3 todos), not the whole memory.
7. **Enforced in CI:** `skill-doctor.sh` warns on oversize skills; `tools/token-budget.py` fails the build if any layer passes its cap (descriptions 600, user CLAUDE.md 900, project AGENTS.md + CLAUDE.md 2,800, total 4,000).
8. **Rules in AGENTS.md, detail in standards:** the project AGENTS.md is one line per rule (~2,300 tokens); the 14 files in `docs/standards/` (~11k tokens together) are opened one at a time, only for the area being changed.

## Before -> after this restructure

| Measure | Before | After |
|---|--:|--:|
| All skill bodies if every skill were invoked | ~12,670 | ~3,800 (**−70 %**) |
| A `_template` placeholder loaded as a real skill | yes | no (moved to `references/`) |

## Current measurements (`tools/token-budget.py --md`, about 4 chars per token)

| Skill | every-turn | on-invoke | on-demand refs | note |
|---|--:|--:|--:|---|
| `branch-context` | 60 | 336 | 480 |  |
| `design-review` | 60 | 685 | 0 |  |
| `fix-pr-reviews` | 58 | 538 | 4614 |  |
| `incident-rca` | 50 | 482 | 0 |  |
| `pii-audit` | 49 | 298 | 0 |  |
| `pr-review` | 51 | 554 | 0 |  |
| `release-notes` | 0 | 200 | 0 | user-only |
| `skill-doctor` | 47 | 365 | 146 |  |
| `write-unit-tests` | 46 | 340 | 0 |  |
| **skills total** | **421** | 3798 | 5240 | |

| Always-loaded file | tokens |
|---|--:|
| `templates/user/CLAUDE.md` | 766 |
| `templates/project/AGENTS.md` | 2341 |
| `templates/project/CLAUDE.md` | 184 |
| **every-turn total** | **3712** |
