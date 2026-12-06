#!/usr/bin/env bash
# scripts/lib/review-parsers/chatgpt-codex.sh
# Parser for chatgpt-codex-connector PR review comments.
#
# Codex's convention is P0..P3 priority badges:
#   ![P0 Badge](https://img.shields.io/badge/P0-red?style=flat)       → critical
#   ![P1 Badge](https://img.shields.io/badge/P1-orange?style=flat)    → high
#   ![P2 Badge](https://img.shields.io/badge/P2-yellow?style=flat)    → medium
#   ![P3 Badge](https://img.shields.io/badge/P3-...)                  → low
# Plus narrative severity words anywhere ("Resolve", "Critical bug", "must fix").
#
# Reads body on stdin, echoes a single severity token.

set -uo pipefail
body=$(cat)
hay=$(printf '%s' "$body" | tr '[:upper:]' '[:lower:]' | tr '\n' ' ')

# Codex's P-badge convention (their primary signal).
# Note: `*"-red?"*` would treat `?` as a single-char glob wildcard, so any
# "-red" + 1 char (e.g. "-redux", "-redo") would falsely match. Use a regex
# match instead — bash regex `?` is literal here.
if [[ "$hay" =~ -red\? ]]; then echo "critical"; exit 0; fi
case " $hay " in
  *"p0 badge"*|*"![p0"*) echo "critical"; exit 0 ;;
  *"p1 badge"*|*"![p1"*) echo "high";     exit 0 ;;
  *"p2 badge"*|*"![p2"*) echo "medium";   exit 0 ;;
  *"p3 badge"*|*"![p3"*) echo "low";      exit 0 ;;
esac

# Narrative fallbacks. Use regex word-boundaries AND reject negated forms
# ("non-critical", "not critical", "non critical") so they don't escalate.
neg_critical=0
[[ "$hay" =~ non[-[:space:]]+critical ]] && neg_critical=1
[[ "$hay" =~ not[[:space:]]+critical ]] && neg_critical=1

if (( neg_critical == 0 )) && \
   { [[ "$hay" =~ (^|[^a-z-])critical([^a-z-]|$) ]] || [[ "$hay" =~ must[[:space:]]+fix ]]; }; then
  echo "critical"
elif [[ "$hay" =~ high[[:space:]]+priority ]] || [[ "$hay" =~ (^|[^a-z-])high([^a-z-]|$) ]]; then
  echo "high"
elif [[ "$hay" =~ medium[[:space:]]+priority ]] || [[ "$hay" =~ (^|[^a-z-])medium([^a-z-]|$) ]]; then
  echo "medium"
elif [[ "$hay" =~ low[[:space:]]+priority ]] || [[ "$hay" =~ (^|[^a-z-])nitpick([^a-z-]|$) ]]; then
  echo "low"
elif [[ "$hay" =~ (^|[^a-z-])info([^a-z-]|$) ]] || [[ "$hay" =~ (^|[^a-z-])note([^a-z-]|$) ]]; then
  echo "info"
else
  echo "medium"
fi
exit 0
