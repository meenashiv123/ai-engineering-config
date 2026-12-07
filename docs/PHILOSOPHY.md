# Why this config looks the way it does

Each choice in the repo comes from something that went wrong while running coding agents on production backend services. These are the principles behind it.

## 1. Advisory vs enforced: put each rule on the right layer

| Layer | Nature | What goes here | Example in this repo |
|---|---|---|---|
| `CLAUDE.md` / `AGENTS.md` | **Advisory.** The model usually follows it. | Context, conventions, judgement calls | "Explore before editing", "every behaviour change ships a test" |
| Skills (`SKILL.md`) | **On demand.** Loaded only when relevant. | Multi-step procedures | `design-review`, `fix-pr-reviews`, `incident-rca` |
| Claude Code hooks | **Deterministic.** Run every time, can block. | Things that must *never* happen | `guard-bash.sh` blocks force-push and `--no-verify`; `protect-files.sh` blocks reading `.env` |
| Git hooks (`.husky/`) | **Deterministic, agent-agnostic.** | Same guarantees for Cursor, Codex, humans | secret scan on commit, branch and commit-message policy |
| CI and branch protection | **Authoritative.** | The real gate; assumes every local layer was skipped | tests, coverage, PII scan on the PR diff |

Rule of thumb: if the agent gets it wrong twice, add a line to `CLAUDE.md`. If getting it wrong once is unacceptable, write a hook.

## 2. One source of truth for every agent

Teams mix Claude Code, Cursor, Copilot and Codex. Keeping four instruction files in sync fails within weeks. `AGENTS.md` is canonical, and every tool-specific file is a 3-line shim that imports or points to it.

## 3. Context is a budget

Every line in `CLAUDE.md` costs tokens in every session and competes for the model's attention. So:
- The user-level file holds only how I work. The project file holds only what is true for that repo.
- Procedures live in skills, which use progressive disclosure: only the `description` is always loaded.
- Index files (`AGENTS.md` task -> path table, `llms.txt`) mean an agent opens one file, not ten.
- Budgets are measured and enforced in CI. See [TOKENS.md](TOKENS.md).

## 4. Memory that survives sessions: `branch-context`

Agents lose state on `/clear`, compaction or a reboot. `skills/branch-context/scripts/branch-context.sh` keeps a per-branch summary, decisions, todos and the last turns under `.claude/branch-context/` (gitignored). It is written by the `post-commit` git hook (every agent, every human) and by the Claude `Stop` hook, and read back by the `SessionStart` hook. Result: a new session resumes in one tool call instead of ten.

## 5. Close the review loop

AI review bots produce dozens of comments, and the bottleneck moves from writing code to triaging review. `fix-pr-reviews` fetches unresolved bot comments, normalises severity across bots, lets a human pick, fixes them test-first, runs only the affected tests, pushes **one** commit after asking, and resolves each thread with "Fixed in <sha>".

## 6. Bypass is possible, audited and rare

Gates that can't be bypassed get disabled. Gates that are bypassed silently are worthless. `templates/project/scripts/lib/bypass.sh` needs an explicit opt-in, a reason of at least 12 characters, and appends every bypass to an audit log. The secret scan is never bypassable.

## 7. Measure whether it helps; don't assume

AI raises individual throughput, and the 2025 DORA research associates it with *higher delivery instability* unless teams keep small batches and fast feedback. So track, per team: PR cycle time, review wait time, change-failure rate, rework rate (PRs reopened or reverted within 7 days), and the share of review comments resolved by the fix loop. If throughput rises and change-failure rate rises with it, the config has made the team faster at shipping bugs.
