#!/usr/bin/env bash
# scripts/lib/review-parsers/default.sh
# Generic fallback parser. Looks for severity keywords anywhere in the body.
# Reads comment body on stdin. Echoes a single severity token on stdout.
#
# Contract (every parser file):
#   stdin  = full comment body (markdown)
#   argv   = (optional) reviewer-bot key — for parsers that vary per bot
#   stdout = a single line:  <severity>
#   exit 0 always

set -uo pipefail
body=$(cat)

# Lowercase + collapse to a single line for keyword matching
hay=$(printf '%s' "$body" | tr '[:upper:]' '[:lower:]' | tr '\n' ' ')

# Order matters — first match wins. High → low.
case " $hay " in
  *"severity: critical"*|*"🔴 critical"*|*"[critical]"*|*" critical "*) echo "critical" ;;
  *"severity: blocker"*|*"[blocker]"*|*" blocker "*)                    echo "blocker"  ;;
  *"severity: high"*|*"🟠 high"*|*"[high]"*|*" high "*)                  echo "high"     ;;
  *"severity: major"*|*"[major]"*|*" major "*)                           echo "major"    ;;
  *"severity: medium"*|*"🟡 medium"*|*"[medium]"*|*" medium "*)          echo "medium"   ;;
  *"severity: low"*|*"🟢 low"*|*"[low]"*|*" low "*)                      echo "low"      ;;
  *"severity: minor"*|*"[minor]"*|*" minor "*)                           echo "minor"    ;;
  *"severity: info"*|*"ℹ"*|*"[info]"*|*"nitpick"*|*" note "*)            echo "info"     ;;
  *)                                                                     echo "medium"   ;;  # unknown → medium
esac
exit 0
