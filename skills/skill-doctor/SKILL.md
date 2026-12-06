---
name: skill-doctor
description: Validate skills (frontmatter, limits, token budget, executable scripts) and scaffold new ones from the template. Use on "add a skill", "create a skill for X", "validate skills".
allowed-tools: Bash("${CLAUDE_SKILL_DIR}/scripts/skill-doctor.sh" *)
---

# skill-doctor

## Validate

```bash
"${CLAUDE_SKILL_DIR}/scripts/skill-doctor.sh" [skills-dir]     # default: .claude/skills, else skills/
```

- **Errors:** missing frontmatter, a bad name, description over 1,024 characters, body over 500 lines, non-executable scripts, references nested more than one level.
- **Warnings (token budget):** description over 300 characters (paid every turn), body over 120 lines (paid on every load), a reference over 100 lines without `## Contents`.

## Add a skill

1. Copy [references/template.md](references/template.md) to `<skills-dir>/<name>/SKILL.md`. The folder name equals `name`, which is `[a-z0-9-]` and may not contain "claude".
2. **Description:** one line stating *what* it does and *when* to use it, with 2–3 trigger phrases, ≤ 300 characters. This is the only part loaded every turn.
3. **Body:** only what the model doesn't already know, in imperative steps, ≤ 120 lines. Move detail to `references/<topic>.md`, one level deep, linked from the body.
4. **Scripts:** put them in `scripts/` and call them as `"${CLAUDE_SKILL_DIR}/scripts/x.sh"`. Say *run*, not *read*. Add `allowed-tools` for read-only scripts so they don't prompt.
5. A skill only the user should trigger (side effects, rare) gets `disable-model-invocation: true`.
6. Run the validator, then add a row to the index in `AGENTS.md`.

Don't restate `AGENTS.md`/`CLAUDE.md` content in a skill, and don't put knowledge where a procedure belongs.
