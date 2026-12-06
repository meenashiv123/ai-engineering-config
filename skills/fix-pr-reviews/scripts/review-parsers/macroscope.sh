#!/usr/bin/env bash
# scripts/lib/review-parsers/macroscope.sh
# Parser for Macroscope PR review comments.
#
# Macroscope's known patterns (refine as we see real comments):
#   - Often opens with a bold severity tag: **Critical:** / **High:** / etc.
#   - Sometimes uses traffic-light emoji: 🔴 / 🟠 / 🟡 / 🟢
#   - Sometimes has a "Severity: <level>" line.
#   - Body may include a "## Issue" / "## Suggestion" / "## Why this matters" structure.
#
# Reads body on stdin, echoes a single severity token.

set -uo pipefail
body=$(cat)
hay=$(printf '%s' "$body" | tr '[:upper:]' '[:lower:]' | tr '\n' ' ')

# Macroscope-specific markers first (most common patterns at the top).
case " $hay " in
  *"**critical"*|*"severity: critical"*|*"🔴 critical"*|*"## critical"*) echo "critical" ;;
  *"**high"*|*"severity: high"*|*"🟠 high"*|*"## high"*)                  echo "high"     ;;
  *"**medium"*|*"severity: medium"*|*"🟡 medium"*|*"## medium"*)          echo "medium"   ;;
  *"**low"*|*"severity: low"*|*"🟢 low"*|*"## low"*)                      echo "low"      ;;
  *"**info"*|*"severity: info"*|*"nitpick"*|*"## note"*|*"ℹ"*)            echo "info"     ;;
  # Fall back to keyword-anywhere
  *" critical "*) echo "critical" ;;
  *" high "*)     echo "high"     ;;
  *" medium "*)   echo "medium"   ;;
  *" low "*)      echo "low"      ;;
  *" info "*)     echo "info"     ;;
  *)              echo "medium"   ;;
esac
exit 0
