#!/usr/bin/env bash
# scripts/bypass-enable.sh — turn ON local bypass for a fixed time window.
# Writes .husky/.bypass-enabled (gitignored) with an expires_at timestamp.
# bypass.sh checks this file (or AGENT_BYPASS_ENABLED env var) before honoring
# any AGENT_BYPASS=... attempt.
#
# Usage: bypass-enable.sh <minutes> <reason>

set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

DURATION="${1:?usage: $0 <minutes> <reason>}"
REASON="${2:?usage: $0 <minutes> <reason>}"

if (( DURATION < 1 )); then
  # Reject 0 / negative so we don't compute an `expires` timestamp in the
  # past, write the file, declare success, then have bypass.sh immediately
  # delete it. Confusing for the operator.
  echo "✗ DURATION must be ≥ 1 minute. Got: $DURATION." >&2
  exit 1
fi
if (( DURATION > 240 )); then
  echo "✗ DURATION capped at 240 minutes (4h). Re-enable later if you need longer." >&2
  exit 1
fi
if (( ${#REASON} < 12 )); then
  echo "✗ REASON must be ≥ 12 chars. Got: '$REASON'" >&2
  exit 1
fi

mkdir -p .husky

# Compute expiry — use date -v (BSD/macOS) or date -d (GNU).
# Per `man date` on macOS/BSD: the `-v` adjustment letters are y/m/w/d/H/M/S
# where `M` = minutes and `m` = months (yes — opposite of intuition for non-BSD
# users). Verified empirically on macOS: `date -v+1M` advances by one minute.
# Don't "fix" this to lowercase: that would make the bypass last `DURATION`
# months instead of minutes.
if date -v+1M +%FT%TZ >/dev/null 2>&1; then
  expires=$(date -u -v+"${DURATION}"M +"%FT%TZ")   # macOS / BSD
else
  expires=$(date -u -d "+${DURATION} minutes" +"%FT%TZ")  # Linux / GNU
fi

user=$(git config user.email 2>/dev/null || whoami)

cat > .husky/.bypass-enabled <<EOF
expires_at=${expires}
enabled_at=$(date -u +"%FT%TZ")
enabled_by=${user}
duration_minutes=${DURATION}
reason=${REASON}
EOF

cat <<EOF
✓ Local bypass ENABLED until ${expires} (${DURATION} min)
  Reason: ${REASON}

  See docs/HOOKS.md (ai-engineering-config) for invocation syntax and audit details.
EOF
