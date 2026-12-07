@AGENTS.md

## Claude Code specifics

- Hooks in `.claude/settings.json` run on every session. `guard-bash.sh` blocks force-push, hard reset, `--no-verify` and similar; `protect-files.sh` blocks reading `.env` files and keys; `session-start.sh` loads branch memory. If a hook blocks you, don't work around it. Tell me why you needed it.
- Use plan mode for anything that hits section 1's "plan when it matters" rule.
- Send wide searches (where is X used, how does Y work across modules) to a subagent and bring back only the answer.
- On long tasks, save progress with the `branch-context` skill before the context gets compacted.
- Your personal overrides go in `CLAUDE.local.md` and `.claude/settings.local.json`. Both are gitignored.
