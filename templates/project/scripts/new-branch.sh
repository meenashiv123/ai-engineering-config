#!/usr/bin/env bash
# scripts/new-branch.sh - create a properly-named branch from JIRA + description.
# Usage:  scripts/new-branch.sh PROJ-123 fix-sonar-issues
# Or:     make new-branch JIRA=PROJ-123 DESC=fix-sonar-issues

set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"
# shellcheck source=lib/branch-name-regex.sh
source "$REPO_ROOT/scripts/lib/branch-name-regex.sh"

JIRA="${1:?'usage: new-branch.sh <JIRA-KEY> <short-desc>'}"
DESC="${2:?'usage: new-branch.sh <JIRA-KEY> <short-desc>'}"

# Normalize
JIRA_UC=$(echo "$JIRA" | tr 'a-z' 'A-Z')
DESC_NORM=$(echo "$DESC" | tr '[:upper:]_ ' '[:lower:]--' | tr -cd 'a-z0-9-' | sed 's/--*/-/g;s/^-//;s/-$//')
# Lowercase first, THEN strip non-allowed chars. Without the lowercase pass,
# `tr -cd 'a-z0-9._'` deletes uppercase letters outright, so e.g.
# "John.Doe@x.com" → "ohn.oe" instead of "john.doe".
AUTHOR=$(git config user.email 2>/dev/null | cut -d@ -f1 | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9._')
[[ -n "$AUTHOR" ]] || AUTHOR=$(whoami | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9._')

[[ "$JIRA_UC" =~ ^[A-Z]+-[0-9]+$ ]] \
  || { echo "✗ JIRA key '$JIRA' must look like 'PROJ-123' (uppercase letters, dash, digits)" >&2; exit 1; }

BRANCH="${AUTHOR}/${JIRA_UC}-${DESC_NORM}"

if ! is_valid_branch_name "$BRANCH"; then
  echo "✗ generated branch name '$BRANCH' violates policy:" >&2
  print_branch_policy >&2
  exit 1
fi

# Already on this branch? Already exists locally?
current=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
if [[ "$current" == "$BRANCH" ]]; then
  echo "✓ already on $BRANCH"
  exit 0
fi
if git show-ref --quiet "refs/heads/$BRANCH"; then
  git checkout "$BRANCH"
  echo "✓ switched to existing $BRANCH"
  exit 0
fi

# Refuse to branch from a dirty tree (tracked files only - untracked personal
# helpers shouldn't block a new branch, mirroring drift-check.sh).
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
  echo "✗ tracked files modified - commit/stash before branching" >&2
  exit 1
fi

# Pull latest base
base=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|origin/||')
[[ -n "$base" ]] || base="master"
git fetch origin "$base" --quiet 2>/dev/null || true
git checkout -B "$BRANCH" "origin/${base}"
echo "✓ created $BRANCH from origin/${base}"
