# ai-engineering-config

[![validate](https://github.com/meenashiv123/ai-engineering-config/actions/workflows/validate.yml/badge.svg)](https://github.com/meenashiv123/ai-engineering-config/actions/workflows/validate.yml)

This is the setup I use to run coding agents (mostly Claude Code, plus Cursor and Codex) on production backend services. It started inside a multi-module Java service and a legacy PHP system that a small team ships to every week. This repo is the cleaned-up, company-neutral version: no employer code, names or secrets.

What you get:

- **An AGENTS.md that holds real production rules**, not a fill-in-the-blanks template: idempotency, outbox, timeouts and retries, error shapes, logging without personal data, expand-and-contract migrations, flags and staged rollout, and a definition of done. A script fills in the service-specific part (stack, modules, commands) from the repo itself.
- **14 engineering standards** under `docs/standards/` that agents open only when they touch that area, so the always-loaded part stays small.
- **9 skills** for the work I actually repeat: design review, PR review, closing review comments, incident write-ups, branch memory, PII checks, unit tests, release notes, and a checker for skills themselves.
- **Hooks** that stop the things that must never happen (force-push, hard reset, skipping hooks, reading `.env` files), for Claude through Claude hooks and for everyone else through git hooks.

If you're an agent, start at [AGENTS.md](AGENTS.md) or [llms.txt](llms.txt). Don't scan the tree.

## Install

### As a Claude Code plugin (skills and Claude hooks)

```text
/plugin marketplace add meenashiv123/ai-engineering-config
/plugin install ai-eng@ai-engineering-config
```

Skills show up as `/ai-eng:design-review`, `/ai-eng:pr-review` and so on. Claude also picks them up on its own when your request matches.

### Personal rules for every session

```bash
git clone https://github.com/meenashiv123/ai-engineering-config.git
cd ai-engineering-config
./install.sh --user --dry-run   # look first, then run it without --dry-run
```

This copies [templates/user/CLAUDE.md](templates/user/CLAUDE.md) to `~/.claude/CLAUDE.md`. An existing file is backed up first.

### Into a service repo

```bash
./install.sh --project ~/code/order-service
```

It copies `AGENTS.md`, the `CLAUDE.md`, `GEMINI.md` and Copilot pointers, `docs/standards/`, `.claude/` (settings, hooks, skills), `.husky/` git hooks and `scripts/`, then turns the git hooks on and generates the service card in `AGENTS.md`.

After that, two things are left for you to do:

1. Add `include agent.mk` to your Makefile, and make sure it has `verify`, `test`, `lint` and `fmt` targets (AGENTS.md refers to them).
2. Describe the service in `README.md` and `docs/architecture.md`: what it does, who calls it, what data it owns, and its SLOs. Agents read those before changing business logic.

You'll need `bash`, `git`, `python3` and `jq`, plus `gh` for the review-comment loop. `gitleaks` is optional but recommended.

## How it's laid out

```
.claude-plugin/           plugin and marketplace manifests
skills/<name>/            SKILL.md (short), references/ (opened when needed), scripts/ (run, never read)
hooks/                    Claude hooks: guard-bash, protect-files, session-start, stop-checkpoint
templates/user/           CLAUDE.md for ~/.claude
templates/project/        what install.sh puts in a service repo:
  AGENTS.md               production rules plus the generated service card
  CLAUDE.md, GEMINI.md, .github/copilot-instructions.md   pointers to AGENTS.md
  docs/standards/         architecture, api, errors, resilience, data, messaging, observability,
                          security, performance, testing, code quality, delivery, review, operations
  scripts/agent-sync.py   regenerates the service card (CI runs it with --check)
  .claude/  .husky/  agent.mk
tools/                    validate.sh (what CI runs), test-hooks.sh, token-budget.py
docs/                     PHILOSOPHY.md, HOOKS.md, TOKENS.md
```

## Where each rule lives

Not every rule belongs in the same place. The question I ask is how bad it is if the agent ignores it.

| Layer | How strong | What goes there |
|---|---|---|
| AGENTS.md / CLAUDE.md | advice, read every session | short rules and facts about the repo |
| docs/standards/ | advice, read when relevant | the detail and the reasoning |
| Skills | loaded when used | step-by-step procedures |
| Hooks (Claude and git) | enforced | things that must never happen |
| CI | the real gate | everything above that can be checked |

If an agent gets something wrong twice, it gets a line in AGENTS.md. If getting it wrong even once is unacceptable, it gets a hook or a CI check. More on this in [docs/PHILOSOPHY.md](docs/PHILOSOPHY.md) and [docs/HOOKS.md](docs/HOOKS.md).

## Token cost

Everything that loads on every turn (skill descriptions, your personal CLAUDE.md, and a project's AGENTS.md and CLAUDE.md) comes to about 3,700 tokens. Each layer has its own budget, and CI fails if any of them grows past it. Skill bodies load only when used, the standards only when an agent opens one, and scripts never. Numbers per file are in [docs/TOKENS.md](docs/TOKENS.md).

## Skills

| Skill | What it does |
|---|---|
| [design-review](skills/design-review/SKILL.md) | Reads a design doc and says what to block, what to question and what to approve, with failure scenarios and a rollout plan |
| [pr-review](skills/pr-review/SKILL.md) | Reviews a PR against its design: block / follow-up / nit, each with `file:line` |
| [fix-pr-reviews](skills/fix-pr-reviews/SKILL.md) | Fetches open review comments, fixes them test-first, makes one commit and resolves the threads |
| [incident-rca](skills/incident-rca/SKILL.md) | Postmortem built from evidence, with owned actions |
| [branch-context](skills/branch-context/SKILL.md) | Per-branch notes that survive between sessions |
| [pii-audit](skills/pii-audit/SKILL.md) | Finds personal data in logs, MDC and caches |
| [write-unit-tests](skills/write-unit-tests/SKILL.md) | Writes tests only, never touches production code |
| [release-notes](skills/release-notes/SKILL.md) | Changelog from commits (run by hand only) |
| [skill-doctor](skills/skill-doctor/SKILL.md) | Checks skills are well-formed and within budget |

## How I know it's helping

I watch a few numbers before and after changing this setup: PR cycle time, time waiting for review, change-failure rate, rework (anything reverted or reopened within a week), and how many review comments the fix loop closes without help. If throughput goes up but so does the change-failure rate, the change gets rolled back.

## Contributing

Run `tools/validate.sh` before you commit. CI runs the same script, and it fails on placeholders left in templates, oversized skills, token budget overruns, broken hooks and anything that looks like a secret. The rules for changing this repo are at the bottom of [AGENTS.md](AGENTS.md). MIT licensed.
