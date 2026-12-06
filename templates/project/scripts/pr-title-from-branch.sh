#!/usr/bin/env bash
# scripts/pr-title-from-branch.sh
# Compute the canonical PR title for a branch.
#
# Format:  [LINEAR-<KEY>]: <Body>
#   <KEY>  — JIRA / Linear ticket key (uppercase), e.g. PROJ-123, PLAT-123, ABC-1234.
#   <Body> — branch name with `-` → space, first letter capitalised.
#
# Sources for <KEY>, in order:
#   1. The branch name itself (most common path).
#   2. Commit subjects on the branch since `origin/<base>` (fallback when
#      the branch name is bot-generated or oddly shaped).
#
# Usage:
#   pr-title-from-branch.sh                          # uses current branch + origin/master
#   pr-title-from-branch.sh <branch>                 # explicit branch name
#   pr-title-from-branch.sh <branch> <base-ref>      # both
#
# Exit codes:
#   0  printed a title to stdout
#   2  no ticket found anywhere — caller should warn or skip
#   3  branch is empty / on protected branch / unsuitable
#
# Used by:
#   .github/workflows/pr-auto-title.yml — retitles existing PR or opens draft
#   developers running `make pr-title` to preview locally

set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO_ROOT"

BRANCH="${1:-$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")}"
BASE="${2:-origin/master}"

# Refuse to run on protected branches — there's no PR title to compute there.
# Deploy targets (qa, stage, staging) are merge targets, not feature
# branches, and don't carry a single ticket — same as master/main/develop.
case "$BRANCH" in
  ""|HEAD|master|main|develop) exit 3 ;;
  qa|stage|staging)          exit 3 ;;
  release/*|hotfix/*|bot/*)    exit 3 ;;
esac

TICKET_RE='[A-Za-z][A-Za-z0-9]+-[0-9]+'

extract_first_ticket() {
  grep -oE "$TICKET_RE" 2>/dev/null | head -n1 | tr '[:lower:]' '[:upper:]' || true
}

# 1) Try the branch name.
ticket=$(printf '%s\n' "$BRANCH" | extract_first_ticket || true)

# 2) Fall back to commit subjects on this branch since base. We deliberately
#    do NOT fall back to "last N commits on HEAD" — that pulls in unrelated
#    tickets from master and makes the title for a fresh `some/random-branch`
#    inherit the most-recent merged ticket (#wrong).
#
#    Use ${BASE}..${BRANCH} (not HEAD) so when the script is invoked with an
#    explicit branch argument (e.g. from CI computing titles for branches
#    that aren't checked out), the log range is the *named* branch's history,
#    not whatever happens to be at HEAD.
if [[ -z "${ticket:-}" ]]; then
  if git rev-parse --verify --quiet "$BASE" >/dev/null 2>&1; then
    ticket=$(git log "${BASE}..${BRANCH}" --format='%s' 2>/dev/null \
             | extract_first_ticket || true)
  fi
fi

if [[ -z "${ticket:-}" ]]; then
  echo "pr-title-from-branch: no ticket key found in branch '$BRANCH' or recent commits" >&2
  exit 2
fi

PREFIX="[LINEAR-${ticket}]:"

# Body: full branch name → `-` to spaces → capitalise first letter.
body="${BRANCH//-/ }"
# Capitalise just the first character of the whole string. bash 4+ has ${var^},
# but macOS ships bash 3.2; do it portably with awk.
body=$(printf '%s' "$body" \
       | awk '{ if (length($0) > 0) print toupper(substr($0,1,1)) substr($0,2); else print "" }')

printf '%s %s\n' "$PREFIX" "$body"
