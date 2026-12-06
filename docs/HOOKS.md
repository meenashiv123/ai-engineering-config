# Hooks and gates

Claude hooks police the agent. Git hooks police every committer, agent or human. CI re-runs everything, because any local layer can be skipped.

## Claude Code hooks (`hooks/`; plugin: `hooks/hooks.json`, project install: `.claude/settings.json`)

| Event | Script | Effect | Blocks |
|---|---|---|---|
| SessionStart | `session-start.sh` | injects branch, dirty count, memory summary, top 3 todos (~150 tokens) | no |
| PreToolUse · Bash | `guard-bash.sh` | blocks force-push (lease allowed), push to main/master, `reset --hard`, `clean -f`, `--no-verify`, `rm -r` outside the tree, `curl \| sh`, `env`/`printenv` dumps, `cat` of `.env`/keys | **exit 2** |
| PreToolUse · Read\|Edit\|Write | `protect-files.sh` | blocks reading `.env`, keys, tfstate; hand-editing lockfiles, `.git/`, or full rewrites of `AUTO:BEGIN` files | **exit 2** |
| Stop | `stop-checkpoint.sh` | saves a branch-memory checkpoint | no |

Exit 2 blocks the call, and stderr is sent back to the model as the reason, so it picks a safer path. The scripts find branch memory under `${CLAUDE_PLUGIN_ROOT}` (plugin) or `.claude/` (project install). Tests: `tools/test-hooks.sh`.

## Git hooks (`templates/project/.husky/`, enabled by `git config core.hooksPath .husky`)

| Hook | Checks | Bypass gate |
|---|---|---|
| pre-commit | secret scan on the staged diff (gitleaks if installed, regex fallback); optional `scripts/sync-docs.sh`, `scripts/static-on-diff.sh` | secrets: **never** |
| commit-msg | `[KEY-1]: summary`, 10–72 chars | `commit-msg` |
| pre-push | branch name contains a ticket key; optional drift check | `branch-policy`, `doc-drift` |
| post-commit | saves `[sha] subject` to branch memory | never fails |
| post-checkout | prints `[branch-context] '<branch>': N turns` | never fails |

Personal additions go in `.husky/local/<hook>-extra.sh` (gitignored).

## Bypass policy

Off by default. A bypass needs all three of:
1. opt-in: `AGENT_BYPASS_ENABLED=1` on the same command, or `scripts/bypass-enable.sh 30 "<reason>"` (≤ 240 min)
2. `AGENT_BYPASS=<gate>[,<gate>]`
3. `AGENT_BYPASS_REASON="…"` of at least 12 characters

Every bypass is appended to `.husky/.bypass-audit.log`. The secret scan can't be bypassed. If a gate is wrong, fix it in a PR.
