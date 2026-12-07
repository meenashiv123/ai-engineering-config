#!/usr/bin/env bash
# scripts/pr-reviews-wait.sh
# Wait for the reviewer bot to finish posting comments on a PR, then fetch.
#
# Why: bots take time. Microscope's scan finishes faster on small PRs, slower
# on large ones. We poll the comment count and wait until it's stable for two
# consecutive polls, with a min-wait sized by PR LOC and a hard timeout.
#
# Heuristic - current implementation, tight defaults so the script never blocks
# in an interactive session. Override via --timeout <sec>.
#   - LOC < 50          → min-wait 10s,  poll-interval 5s,  timeout  60s
#   - LOC 50..500       → min-wait 15s,  poll-interval 10s, timeout  90s
#   - LOC 500..2000     → min-wait 20s,  poll-interval 15s, timeout 120s
#   - LOC >= 2000       → min-wait 30s,  poll-interval 20s, timeout 180s
# Stability rule: comment count unchanged for 2 consecutive polls AND >= min-wait
# elapsed → done. For huge pushes that exceed the budget, kick this off in the
# background via `make pr-watch` rather than waiting in-line.
#
# Usage:
#   scripts/pr-reviews-wait.sh                       # current branch's PR
#   scripts/pr-reviews-wait.sh --pr 752
#   scripts/pr-reviews-wait.sh --bot macroscope --pr 752
#   scripts/pr-reviews-wait.sh --pr 752 --then fetch # auto-fetch when stable
#   scripts/pr-reviews-wait.sh --pr 752 --then fix   # auto-fetch + print "now run /fix-pr-reviews"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
set -uo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
CONFIG="${REPO_ROOT}/.agent/review-bots.yaml"; [[ -f "$CONFIG" ]] || CONFIG="${SCRIPT_DIR}/../config/review-bots.yaml"
cd "$REPO_ROOT"

PR=""
BOT_FILTER=""
THEN=""              # "" | fetch | fix
FORCE_BUDGET=""      # override timeout (s)
need_value() { [[ -n "${2:-}" ]] || { echo "✗ $1 requires a value" >&2; exit 2; }; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pr)      need_value "$1" "${2:-}"; PR="$2"; shift 2 ;;
    --bot)     need_value "$1" "${2:-}"; BOT_FILTER="$2"; shift 2 ;;
    --then)    need_value "$1" "${2:-}"; THEN="$2"; shift 2 ;;
    --timeout) need_value "$1" "${2:-}"; FORCE_BUDGET="$2"; shift 2 ;;
    -h|--help) sed -n '2,28p' "$0"; exit 0 ;;
    *)         echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

# ANSI
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_GREEN=$'\e[32m'; C_YELLOW=$'\e[33m'; C_CYAN=$'\e[36m'; C_DIM=$'\e[2m'; C_BOLD=$'\e[1m'; C_RESET=$'\e[0m'
else
  C_GREEN=''; C_YELLOW=''; C_CYAN=''; C_DIM=''; C_BOLD=''; C_RESET=''
fi

# Auth
gh auth status >/dev/null 2>&1 || { echo "✗ gh not authenticated. Run: gh auth login  (or ${SCRIPT_DIR}/gh-auth-browser.sh)" >&2; exit 1; }

# Auto-detect PR
if [[ -z "$PR" ]]; then
  PR=$(gh pr view --json number --jq '.number' 2>/dev/null || true)
fi
[[ -z "$PR" ]] && { echo "✗ no PR for current branch. Pass --pr <N>." >&2; exit 1; }

OWNER_REPO=$(gh repo view --json nameWithOwner --jq '.nameWithOwner')

# Match-substring for the configured bot's login.
# Mike Farah's Go-based yq (the brew default) does NOT accept --arg; only
# Python kislyuk/yq supports it. Use `env` + `strenv()` which both forks
# accept, and which properly sandboxes the value from yq query parsing
# regardless of quotes/backslashes in $BOT_FILTER.
get_bot_match() {
  local key="$1"
  KEY="$key" yq -r '.bots[] | select(.key == strenv(KEY) and .enabled == true) | .match' \
    "$CONFIG" 2>/dev/null | head -1
}

if [[ -n "$BOT_FILTER" ]]; then
  BOT_MATCH=$(get_bot_match "$BOT_FILTER")
  [[ -z "$BOT_MATCH" ]] && { echo "✗ bot '$BOT_FILTER' not enabled in $CONFIG" >&2; exit 1; }
fi

# ── Compute PR size ────────────────────────────────────────────────────────
SIZE_ERR=$(mktemp); trap 'rm -f "$SIZE_ERR"' EXIT
SIZE_OUT=$(gh api "repos/${OWNER_REPO}/pulls/${PR}" --jq '"\(.additions) \(.deletions)"' 2> "$SIZE_ERR") || {
  echo "${C_YELLOW}⚠ couldn't fetch PR size - defaulting to 'small' tier${C_RESET}" >&2
  sed 's/^/    /' "$SIZE_ERR" >&2
  SIZE_OUT="0 0"
}
read -r additions deletions <<< "$SIZE_OUT"
# Sanitize: jq null/empty/non-numeric → 0. Avoids `((null + null))` syntax errors.
[[ "${additions:-}" =~ ^[0-9]+$ ]] || additions=0
[[ "${deletions:-}" =~ ^[0-9]+$ ]] || deletions=0
LOC=$(( additions + deletions ))

# Tight defaults: this script's job is "give the bot a brief moment to finish",
# NOT "block the user for 30 minutes". For huge PRs, kick this off in the
# background (make pr-watch) instead of waiting in-line.
#
# Tier:                   tiny      small/med    big      huge
#                         <50 LOC   <500 LOC    <2000   >=2000
#  min-wait (sec)         10        15           20      30
#  poll-interval (sec)    5         10           15      20
#  budget (sec)           60        90          120     180
#
# Override via --timeout <sec> (caller).
if (( LOC < 50 )); then
  MIN_WAIT=10;  POLL=5;  BUDGET=60
elif (( LOC < 500 )); then
  MIN_WAIT=15;  POLL=10; BUDGET=90
elif (( LOC < 2000 )); then
  MIN_WAIT=20;  POLL=15; BUDGET=120
else
  MIN_WAIT=30;  POLL=20; BUDGET=180
fi
if [[ -n "$FORCE_BUDGET" ]]; then
  # Validate numeric BEFORE arithmetic - otherwise non-numeric values like
  # `--timeout 60s` or `abc` produce an obscure bash arithmetic-syntax error
  # at the `(( MIN_WAIT > BUDGET ))` line below.
  [[ "$FORCE_BUDGET" =~ ^[0-9]+$ ]] || { echo "✗ --timeout must be a positive integer (seconds), got: $FORCE_BUDGET" >&2; exit 2; }
  BUDGET="$FORCE_BUDGET"
fi
# Cap min-wait so it never exceeds budget (forced overrides win).
(( MIN_WAIT > BUDGET )) && MIN_WAIT=$(( BUDGET / 2 ))

echo "${C_BOLD}pr-reviews-wait - PR #${PR}${C_RESET}"
echo "  ${C_DIM}LOC: ${LOC}  →  min-wait ${MIN_WAIT}s, poll-interval ${POLL}s, budget ${BUDGET}s${C_RESET}"
[[ -n "$BOT_FILTER" ]] && echo "  ${C_DIM}filter: bot=${BOT_FILTER} (login~='${BOT_MATCH}')${C_RESET}"

# ── Count bot comments at a moment in time ────────────────────────────────
# Returns either a number (success) or "ERR" (transient API failure).
# The poll loop must NOT count "ERR" as 0 - that would treat two consecutive
# rate-limit blips as "stable at zero" and exit prematurely.
count_bot_comments() {
  local review_raw issue_raw review_count issue_count
  if [[ -n "$BOT_FILTER" ]]; then
    review_raw=$(gh api --paginate "repos/${OWNER_REPO}/pulls/${PR}/comments?per_page=100" 2>/dev/null) || { echo "ERR"; return; }
    issue_raw=$(gh api --paginate "repos/${OWNER_REPO}/issues/${PR}/comments?per_page=100" 2>/dev/null) || { echo "ERR"; return; }
    review_count=$(echo "$review_raw" | jq -s --arg m "$(echo "$BOT_MATCH" | tr '[:upper:]' '[:lower:]')" \
        '[.[][] | select((.user.login | ascii_downcase) | contains($m))] | length' 2>/dev/null) || { echo "ERR"; return; }
    issue_count=$(echo "$issue_raw" | jq -s --arg m "$(echo "$BOT_MATCH" | tr '[:upper:]' '[:lower:]')" \
        '[.[][] | select((.user.login | ascii_downcase) | contains($m))] | length' 2>/dev/null) || { echo "ERR"; return; }
  else
    local match_list
    # mikefarah/yq (the brew default) does NOT support jq's `ascii_downcase`
    # - the expression silently fails and `match_list` is empty, so the
    # script falls back to "macroscope" only and silently skips other
    # enabled bots like chatgpt-codex. Drop the yq-side downcase and let
    # `tr` handle case after the fact.
    match_list=$(yq -r '.bots[] | select(.enabled == true) | .match' \
                  "$CONFIG" 2>/dev/null \
                  | tr '[:upper:]' '[:lower:]' \
                  | paste -sd '|' -)
    [[ -z "$match_list" ]] && match_list="macroscope"
    review_raw=$(gh api --paginate "repos/${OWNER_REPO}/pulls/${PR}/comments?per_page=100" 2>/dev/null) || { echo "ERR"; return; }
    issue_raw=$(gh api --paginate "repos/${OWNER_REPO}/issues/${PR}/comments?per_page=100" 2>/dev/null) || { echo "ERR"; return; }
    review_count=$(echo "$review_raw" | jq -s --arg re "$match_list" \
        '[.[][] | select((.user.login | ascii_downcase) | test($re))] | length' 2>/dev/null) || { echo "ERR"; return; }
    issue_count=$(echo "$issue_raw" | jq -s --arg re "$match_list" \
        '[.[][] | select((.user.login | ascii_downcase) | test($re))] | length' 2>/dev/null) || { echo "ERR"; return; }
  fi
  # Belt-and-braces: if a count came back blank, treat as ERR rather than 0.
  [[ -n "$review_count" && -n "$issue_count" ]] || { echo "ERR"; return; }
  echo $(( review_count + issue_count ))
}

# ── Adaptive poll loop ─────────────────────────────────────────────────────
START_TS=$(date +%s)
LAST_COUNT=-1
STABLE_RUNS=0
ELAPSED=0

while true; do
  COUNT=$(count_bot_comments)
  ELAPSED=$(( $(date +%s) - START_TS ))

  # Distinguish transient API failure from a real "0 comments" reading.
  if [[ "$COUNT" == "ERR" ]]; then
    printf "  ${C_YELLOW}poll t=%4ss  ⚠ API error - not counting as stable${C_RESET}\n" "$ELAPSED"
    STABLE_RUNS=0
    # Fall through to budget check; sleep; retry.
  else
    printf "  ${C_CYAN}poll t=%4ss  comments=%-3s${C_RESET}\n" "$ELAPSED" "$COUNT"
    if (( COUNT == LAST_COUNT )); then
      STABLE_RUNS=$(( STABLE_RUNS + 1 ))
    else
      STABLE_RUNS=0
    fi
    LAST_COUNT="$COUNT"
  fi

  # Stable AND past min-wait → done
  if (( STABLE_RUNS >= 2 )) && (( ELAPSED >= MIN_WAIT )); then
    echo "${C_GREEN}✓ stable for 2 polls and past min-wait${C_RESET} - proceeding"
    break
  fi
  # Budget exhausted → done anyway
  if (( ELAPSED >= BUDGET )); then
    echo "${C_YELLOW}⚠ hit budget (${BUDGET}s) - proceeding with what's there${C_RESET}"
    break
  fi
  sleep "$POLL"
done

if [[ "$COUNT" == "ERR" ]]; then
  echo "${C_YELLOW}  could not query bot comments${C_RESET} on PR #${PR} (count_bot_comments returned ERR)."
elif (( COUNT == 0 )); then
  echo "${C_YELLOW}  no bot comments yet${C_RESET} on PR #${PR}. Either the bot hasn't run, or no findings."
fi

# ── Optional next step ─────────────────────────────────────────────────────
case "$THEN" in
  fetch|fix)
    echo
    fetch_args=(--pr "$PR")
    [[ -n "$BOT_FILTER" ]] && fetch_args+=(--bot "$BOT_FILTER")
    "${SCRIPT_DIR}/pr-reviews-fetch.sh" "${fetch_args[@]}"
    if [[ "$THEN" == "fix" ]]; then
      echo
      echo "${C_BOLD}▶ Now invoke the fix-pr-reviews skill in your agent:${C_RESET}"
      echo "    Claude Code:  ${C_BOLD}/fix-pr-reviews${C_RESET}"
      echo "    Other agents: 'use the fix-pr-reviews skill'"
    fi
    ;;
esac
