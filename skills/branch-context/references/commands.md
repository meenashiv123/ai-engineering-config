# branch-context: full command reference

## Storage layout (`.claude/branch-context/<sanitized-branch>/`)

| File | Content |
|---|---|
| `summary.md` | rolling curated TL;DR (≤ 2k tokens); the first thing `load` shows |
| `decisions.md` | append-only, dated; survives compaction |
| `todos.md` | `- [ ]` / `- [x]` items |
| `files.txt` | files touched on the branch (deduped) |
| `prompts.jsonl` | last 200 turns; the oldest 50 fold into the summary on compact |
| `meta.yaml` | branch, started_at, last_updated, turn_count |

Env: `AGENT_CTX_ROOT` (storage root), `AGENT_CTX_MAX_PROMPTS` (default 200).

## Subcommands

| Command | Purpose |
|---|---|
| `load` | summary + decisions + todos + last 5 turns |
| `status` | one line: branch, status, turns |
| `save --turn --user-msg M --action A [--files F] [--decision D]` | record a turn; the first save seeds `summary.md` |
| `summary "<text>"` / `summary --append "<text>"` / `summary --auto` | replace, append, or derive from the last 5 commits + todos |
| `todo add\|done\|list` | manage todos |
| `decide "<text>"` | pin a decision |
| `files list` | files touched |
| `compact` | force-fold old turns into the summary |
| `list` | branches with stored memory |
| `prune` | drop memory for deleted branches |
| `show <branch>` | print another branch's memory |
| `path [branch]` | print the storage directory |

`branch-context-promote.sh <branch>` copies summary + decisions to `docs/local/branch-history/<branch>.md` (still gitignored). Sharing more widely is a human PR, never an automatic commit.

## Auto-save sources

- `.husky/post-commit`: every commit, any agent or human, recorded as `[sha] subject`. Opt out with `git config agent.branchContext.autosave false`.
- Claude `Stop` hook (`hooks/stop-checkpoint.sh`): turns that end without a commit.
- `.husky/post-checkout` prints `[branch-context] '<branch>': N turns` so the agent knows memory exists.
