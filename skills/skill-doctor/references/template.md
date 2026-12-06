---
name: <skill-name>
description: <What it does, in one clause>. Use when <situation> or on "<trigger 1>", "<trigger 2>". (≤ 300 chars)
# allowed-tools: Bash("${CLAUDE_SKILL_DIR}/scripts/<script>.sh" *)
# disable-model-invocation: true    # user-triggered only
---

# <skill-name>

<One line: the outcome this skill guarantees.>

## Steps

1. <Concrete action, or `"${CLAUDE_SKILL_DIR}/scripts/<script>.sh" <args>`. Run it; don't read it.>
2. <…>

## Rules

- <A non-obvious constraint the model would otherwise get wrong.>

Details: [references/<topic>.md](references/<topic>.md)
