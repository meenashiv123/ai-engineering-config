# ai-engineering-config

[![validate](https://github.com/meenashiv123/ai-engineering-config/actions/workflows/validate.yml/badge.svg)](https://github.com/meenashiv123/ai-engineering-config/actions/workflows/validate.yml)

My AI-agent setup for backend engineering and engineering management, packaged as a **Claude Code plugin** (`ai-eng`) plus agent-agnostic templates:

- 9 token-budgeted skills: design review, PR review, incident RCA, branch memory, PR-review fix loop, PII audit, unit tests, release notes, skill doctor.
- Guardrail hooks that make the dangerous things impossible, not just discouraged.
- `AGENTS.md` / `CLAUDE.md` templates. One source of truth for Claude Code, Cursor, Codex and Copilot.

It grew out of running coding agents on production Java/Spring and PHP services. This is the generic version: no employer code, names or secrets.

> **Agents:** read [AGENTS.md](AGENTS.md) (task → file index) or [llms.txt](llms.txt). Don't scan the tree.

## Install

**Plugin (skills + Claude hooks), recommended.** In Claude Code:

```text
/plugin marketplace add meenashiv123/ai-engineering-config
/plugin install ai-eng@ai-engineering-config
```

Skills appear as `/ai-eng:design-review`, `/ai-eng:pr-review` and so on. Claude also picks them up automatically from their descriptions.

**User-level rules:**

```bash
git clone https://github.com/meenashiv123/ai-engineering-config.git && cd ai-engineering-config
./install.sh --user --dry-run   # preview, then drop --dry-run
```

**Per project** (adds agent-agnostic git hooks, so the guarantees also cover Cursor, Codex and humans):

```bash
./install.sh --project ~/code/my-service
```

Then fill the `<placeholders>` in the project's `AGENTS.md` (≤ 150 lines). Requirements: `bash`, `git`, `python3`, `jq`; `gh` for the PR loop. `gitleaks` is optional.

## Layout

```
.claude-plugin/        plugin.json · marketplace.json
skills/<name>/         SKILL.md (lean) · references/ (on demand) · scripts/ (run, never read) · config/
hooks/                 hooks.json + guard-bash · protect-files · session-start · stop-checkpoint
templates/user/        CLAUDE.md → ~/.claude/CLAUDE.md
templates/project/     AGENTS.md · CLAUDE.md shim · .claude/settings.json · .husky/ · scripts/ · agent.mk
tools/                 validate.sh (CI) · test-hooks.sh · token-budget.py
docs/                  PHILOSOPHY.md · HOOKS.md · TOKENS.md
AGENTS.md · llms.txt   indexes for agents
```

## Layers: put each rule where it belongs

| Layer | Strength | Holds |
|---|---|---|
| CLAUDE.md / AGENTS.md | advisory, paid every turn | facts and conventions only |
| Skills | loaded on use | procedures |
| Hooks (Claude + git) | deterministic | what must **never** happen |
| CI | authoritative | the real gate |

If the agent gets it wrong twice, add a line. If getting it wrong once is unacceptable, write a hook. Details: [docs/PHILOSOPHY.md](docs/PHILOSOPHY.md) · [docs/HOOKS.md](docs/HOOKS.md).

## Token cost

Every-turn cost is about **1,650 tokens** for all 9 skill descriptions plus the user and project instruction files. That's 54% lower than before the budget was enforced. Skill bodies load only when used, references only when opened, and scripts never. CI fails if the every-turn total exceeds 2,500. See [docs/TOKENS.md](docs/TOKENS.md).

## Skills

| Skill | Use |
|---|---|
| [design-review](skills/design-review/SKILL.md) | RFC/design → block / justify / approve, failure modes, metric-gated rollout |
| [pr-review](skills/pr-review/SKILL.md) | PR vs its design → 🔴 block · 🟡 follow-up · 🟢 nit |
| [incident-rca](skills/incident-rca/SKILL.md) | evidence-first postmortem with owned actions |
| [branch-context](skills/branch-context/SKILL.md) | per-branch memory that survives sessions |
| [fix-pr-reviews](skills/fix-pr-reviews/SKILL.md) | review comments → tests first → one commit → resolved threads |
| [pii-audit](skills/pii-audit/SKILL.md) | PII in logs, MDC, caches |
| [write-unit-tests](skills/write-unit-tests/SKILL.md) | tests only, never production code |
| [release-notes](skills/release-notes/SKILL.md) | changelog from commits (user-invoked) |
| [skill-doctor](skills/skill-doctor/SKILL.md) | validate and scaffold skills within budget |

## What I measure

Every change to this config should move a number: PR cycle time, review wait, change-failure rate, rework (reverted or reopened within 7 days), and the share of review comments closed by the fix loop. If throughput rises along with change-failure rate, roll the change back.

## Contributing

Run `tools/validate.sh` before committing (CI runs the same script). Rules: [AGENTS.md](AGENTS.md#rules-for-changing-this-repo). License: MIT.
