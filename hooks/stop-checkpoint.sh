#!/usr/bin/env bash
# Stop hook: checkpoint branch memory when a turn ends. Silent, never blocks.
ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
cd "$ROOT" 2>/dev/null || exit 0
CTX="${CLAUDE_PLUGIN_ROOT:-$ROOT/.claude}/skills/branch-context/scripts/branch-context.sh"
[[ -x "$CTX" ]] || exit 0
b="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo detached)"
"$CTX" save --turn --user-msg "[no-commit-turn] $b: session checkpoint" --action "assistant turn ended" >/dev/null 2>&1 || true
exit 0
