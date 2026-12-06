#!/usr/bin/env bash
# SessionStart hook. Stdout is added to the agent's context, so it is capped
# (~150 tokens). Full memory is one `branch-context.sh load` away.
set -uo pipefail
ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
cd "$ROOT" 2>/dev/null || exit 0
git rev-parse --git-dir >/dev/null 2>&1 || exit 0

# Plugin install → ${CLAUDE_PLUGIN_ROOT}/skills/…; project install → .claude/skills/…
CTX="${CLAUDE_PLUGIN_ROOT:-$ROOT/.claude}/skills/branch-context/scripts/branch-context.sh"
branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo detached)"
echo "[session] branch=$branch dirty=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')"

[[ -x "$CTX" ]] || exit 0
dir="$("$CTX" path 2>/dev/null || true)"
if [[ -n "$dir" && -s "$dir/summary.md" ]]; then
  echo "[branch-memory] $(grep -vE '^(#|_Last curated|[[:space:]]*$)' "$dir/summary.md" | head -c 600 | tr '\n' ' ')"
  [[ -s "$dir/todos.md" ]] && grep -E '^\s*- \[ \]' "$dir/todos.md" | head -3 | sed 's/^\s*/[todo] /'
  echo "[branch-memory] say \"resume\" for decisions + recent turns"
fi
exit 0
