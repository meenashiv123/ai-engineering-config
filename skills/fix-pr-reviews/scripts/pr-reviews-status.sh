#!/usr/bin/env bash
# scripts/pr-reviews-status.sh
# Print a one-line per-comment table from .agent/pr-reviews/<pr>.json.
# Useful for sanity-checking the fetcher output before running the fix loop.
#
# Usage:
#   scripts/pr-reviews-status.sh                  # current branch's PR
#   scripts/pr-reviews-status.sh --pr 752
#   scripts/pr-reviews-status.sh --severity critical,high
#   scripts/pr-reviews-status.sh --json           # raw manifest

set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

OUT_DIR="${REPO_ROOT}/.agent/pr-reviews"

PR=""
SEV_FILTER=""
JSON_OUT=0
need_value() { [[ -n "${2:-}" ]] || { echo "✗ $1 requires a value" >&2; exit 2; }; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pr)       need_value "$1" "${2:-}"; PR="$2"; shift 2 ;;
    --severity) need_value "$1" "${2:-}"; SEV_FILTER="$2"; shift 2 ;;
    --json)     JSON_OUT=1; shift ;;
    -h|--help)  sed -n '2,12p' "$0"; exit 0 ;;
    *)          echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$PR" ]]; then
  PR=$(gh pr view --json number --jq '.number' 2>/dev/null || true)
fi
[[ -z "$PR" ]] && { echo "[pr-reviews-status] no PR. Pass --pr <N>." >&2; exit 1; }

MANIFEST="${OUT_DIR}/${PR}.json"
if [[ ! -f "$MANIFEST" ]]; then
  echo "[pr-reviews-status] no manifest at ${MANIFEST}" >&2
  echo "  Run: scripts/pr-reviews-fetch.sh --pr ${PR}" >&2
  exit 1
fi

if (( JSON_OUT == 1 )); then
  cat "$MANIFEST"; exit 0
fi

# ANSI
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RED=$'\e[31m'; C_YEL=$'\e[33m'; C_BLU=$'\e[34m'; C_DIM=$'\e[2m'; C_BOLD=$'\e[1m'; C_RESET=$'\e[0m'
else
  C_RED=''; C_YEL=''; C_BLU=''; C_DIM=''; C_BOLD=''; C_RESET=''
fi

python3 - "$MANIFEST" "$SEV_FILTER" "$C_RED" "$C_YEL" "$C_BLU" "$C_DIM" "$C_BOLD" "$C_RESET" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
sev_filter = set(s.strip() for s in sys.argv[2].split(",") if s.strip())
RED, YEL, BLU, DIM, BOLD, RESET = sys.argv[3:9]

def color(sev):
    return {
      "critical": RED, "blocker": RED, "high": RED,
      "major": YEL, "medium": YEL,
      "low": BLU, "minor": BLU, "info": DIM,
    }.get(sev, "")

print(f"{BOLD}PR #{m['pr_number']}{RESET}  branch={m['branch']}  "
      f"unresolved={len(m['comments'])}  fetched={m['fetched_at']}")
print(f"{DIM}severity counts:{RESET} " + ", ".join(f"{color(k)}{k}={v}{RESET}" for k,v in m['summary'].items()))
print()

for c in m["comments"]:
    if sev_filter and c["severity"] not in sev_filter: continue
    sev = f"{color(c['severity'])}{c['severity']:<8}{RESET}"
    loc = f"{c['file']}:{c['line']}" if c["file"] else "(top-level)"
    print(f"  {sev}  {DIM}[{c['bot']}]{RESET}  {loc}")
    print(f"    {c['title'][:100]}")
    print(f"    {DIM}{c['url']}{RESET}")
    print()
PY
