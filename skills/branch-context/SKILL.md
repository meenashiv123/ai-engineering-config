---
name: branch-context
description: Per-branch persistent agent memory (summary, decisions, todos, recent turns). Use FIRST, before git status/log, when the user says resume, recap, "where did we leave off", "what am I working on", or after switching branches.
allowed-tools: Bash("${CLAUDE_SKILL_DIR}/scripts/branch-context.sh" *)
---

# branch-context

Memory lives in `.claude/branch-context/<branch>/` (gitignored). It is saved automatically by the git `post-commit` hook and the Claude `Stop` hook. Run the script; don't read it.

`CTX="${CLAUDE_SKILL_DIR}/scripts/branch-context.sh"` (project install: `.claude/skills/branch-context/scripts/branch-context.sh`)

## Load (first tool call)

```bash
"$CTX" load
```

Reply in this shape: **Branch `<name>`**, N turns, last update · one-line summary · open todos · last 3 decisions. If it prints "no prior context", say so and ask what the user is working on.

## Save (after a meaningful turn only: an instruction, an edit, a decision)

```bash
"$CTX" save --turn --user-msg "<≤200 chars>" --action "<one sentence>" [--files "a,b"] [--decision "…"]
"$CTX" summary "<curated TL;DR, ≤ 2k tokens>"      # after a milestone or scope change
"$CTX" todo add "<text>" | todo done "<prefix>"
"$CTX" decide "<append-only decision>"
```

## Rules

- Skill first, git later. Memory holds what `git status` can't: decisions, todos, intent.
- Never store secrets, tokens or PII. Never commit the memory directory or edit `prompts.jsonl` by hand.
- Don't save trivial turns (single reads, status checks).

Every subcommand (compact, list, prune, promote, show, path) and the storage layout: [references/commands.md](references/commands.md).
