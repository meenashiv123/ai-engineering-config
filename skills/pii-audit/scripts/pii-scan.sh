#!/usr/bin/env bash
# scripts/pii-scan.sh - fail if a diff introduces obvious unmasked PII patterns.
#
# Usage: pii-scan.sh [--staged|--all|--vs-base]
#   --staged   diff vs index (devs running `make pii-scan` locally)
#   --all      diff HEAD~1..HEAD (last commit)
#   --vs-base  diff vs ${AGENT_QUALITY_BASE_REF:-origin/master} (PR-scope, used by CI)
#
# The PR-blocking gate lives at .github/workflows/pr-pii-scan.yml - it calls
# this script with --vs-base. The pre-commit hook NO LONGER invokes it (PII
# false-positives would block every commit while iterating; the PR-check
# is the source of truth). Local `make pii-scan` remains opt-in for devs.

set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

MODE="${1:---staged}"
case "$MODE" in
  --staged)  DIFF=$(git diff --cached --unified=0) ;;
  --all)     DIFF=$(git diff HEAD~1 HEAD --unified=0) ;;
  --vs-base)
    BASE_REF="${AGENT_QUALITY_BASE_REF:-origin/master}"
    git fetch --no-tags --depth=1 origin "${BASE_REF#origin/}" >/dev/null 2>&1 || true
    DIFF=$(git diff "$BASE_REF"...HEAD --unified=0)
    ;;
  *) echo "usage: $0 [--staged|--all|--vs-base]" >&2; exit 2 ;;
esac

# Patterns that suggest PII written to logs without masking.
# Each entry is "<ERE>|<negative-filter-regex-or-empty>". The negative filter is
# the portable substitute for a Perl lookahead - `grep -E` (POSIX ERE) doesn't
# support `(?!...)` and BSD grep on macOS aborts with "repetition-operator
# operand invalid" when it sees one. We match the candidate line first, then
# drop anything that ALSO matches the negative filter.
PATTERNS=(
  'log\.(info|debug|warn|error)\(.*(email|phone|mobile|aadhaar|pan|dob|address)|'
  'System\.out\.println\(.*(email|phone|mobile|aadhaar|pan|dob)|'
  'private[[:space:]]+String[[:space:]]+(email|phone|mobile|aadhaar|pan|dob)([^A-Za-z]|$)|@PII'
  'log\.(info|debug)\(.*\.toString\(\)|'
)

violations=0
for entry in "${PATTERNS[@]}"; do
  pat="${entry%|*}"
  neg="${entry##*|}"
  # Drop lines carrying the documented allow-comment marker so contributors
  # can suppress a confirmed false positive without changing the scan rules.
  # Filter out diff-header lines (`+++ b/path/to/file`) before pattern
  # matching - otherwise a path containing a PII keyword (e.g.
  # `+++ b/src/email/Handler.java`) is flagged as a leak.
  hits=$(echo "$DIFF" | grep -nE "^\+" | grep -v "^[0-9]*:+++" | grep -iE "$pat" | grep -viE 'pii-scan:[[:space:]]*allow' || true)
  if [[ -n "$neg" ]]; then
    hits=$(echo "$hits" | grep -v "$neg" || true)
  fi
  if [[ -n "$hits" ]]; then
    echo "✗ PII pattern matched: /$pat/" >&2
    echo "$hits" | sed 's/^/    /' >&2
    violations=$((violations+1))
  fi
done

if (( violations > 0 )); then
  echo "" >&2
  echo "pii-scan: $violations potential leak(s)." >&2
  echo "If this is a false positive, add an allow-comment: \"// pii-scan: allow - <reason>\" on the line." >&2
  exit 1
fi
echo "pii-scan: clean."
