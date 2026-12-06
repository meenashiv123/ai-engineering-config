@AGENTS.md

# Claude-only notes
- Hooks in `.claude/settings.json` are enforced: `guard-bash.sh` blocks destructive git and shell commands, `protect-files.sh` blocks reading secrets, `session-start.sh` injects branch memory.
- Personal overrides go in `CLAUDE.local.md` and `.claude/settings.local.json` (gitignored).
