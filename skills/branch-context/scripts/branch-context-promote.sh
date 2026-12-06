#!/usr/bin/env bash
# scripts/branch-context-promote.sh — copy a branch's curated summary + decisions
# into docs/local/branch-history/<branch>.md so it survives prune.
# (docs/local/ is gitignored. To go fully team-visible, the user opens a PR.)
#
# Usage: branch-context-promote.sh <branch-name>

set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

BRANCH="${1:?'usage: branch-context-promote.sh <branch>'}"
SANITIZED=$(echo "$BRANCH" | sed 's|[^A-Za-z0-9._-]|_|g')
SRC_DIR=".claude/branch-context/$SANITIZED"

[[ -d "$SRC_DIR" ]] || { echo "✗ no context for $BRANCH at $SRC_DIR" >&2; exit 1; }

# Validate every required file is present BEFORE we open the destination for
# write. Otherwise a missing source file would leave a half-written DEST that
# looks complete to a casual reader.
for f in meta.yaml summary.md decisions.md todos.md files.txt; do
  [[ -f "$SRC_DIR/$f" ]] || { echo "✗ missing required file: $SRC_DIR/$f" >&2; exit 1; }
done

DEST_DIR="docs/local/branch-history"
mkdir -p "$DEST_DIR"
DEST="$DEST_DIR/$SANITIZED.md"

# Build into a temp file then atomically move on success.
TMP=$(mktemp "${DEST}.XXXXXX")
trap 'rm -f "$TMP"' EXIT

{
  echo "# Branch history: $BRANCH"
  echo
  echo "_Promoted from \`$SRC_DIR\` on $(date -u +"%Y-%m-%dT%H:%M:%SZ")_"
  echo
  echo "## Meta"
  echo
  echo '```yaml'
  cat "$SRC_DIR/meta.yaml"
  echo '```'
  echo
  echo "## Summary"
  echo
  cat "$SRC_DIR/summary.md"
  echo
  echo "## Decisions"
  echo
  cat "$SRC_DIR/decisions.md"
  echo
  echo "## Open todos"
  echo
  cat "$SRC_DIR/todos.md"
  echo
  echo "## Files touched"
  echo
  echo '```'
  cat "$SRC_DIR/files.txt"
  echo '```'
} > "$TMP"

mv "$TMP" "$DEST"
trap - EXIT

echo "✓ promoted to $DEST"
echo "  (docs/local/ is gitignored. To share with the team, open a PR copying"
echo "   the relevant findings into docs/adr/ or a domain doc — never auto-commit.)"
