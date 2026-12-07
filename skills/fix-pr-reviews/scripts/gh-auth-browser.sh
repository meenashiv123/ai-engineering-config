#!/usr/bin/env bash
# scripts/gh-auth-browser.sh
# In-session browser-based gh auth using GitHub's device-code OAuth flow.
#
# Why a separate helper: `gh auth login -w` is interactive and assumes a TTY.
# This script drives the device-code flow ourselves so it works from ANY shell
# (CI, agent session, plain pipe), then hands the resulting token to `gh auth
# login --with-token` so future calls all "just work".
#
# Flow:
#   1. POST /login/device/code with the public gh CLI client_id
#   2. Print the user_code + verification_uri to the terminal (BIG)
#   3. Poll /login/oauth/access_token every <interval> until user authorizes
#   4. Pipe the resulting token to `gh auth login --with-token`
#   5. Verify with `gh api user`
#
# Usage:
#   scripts/gh-auth-browser.sh                # default scopes (repo, read:org, gist, workflow)
#   scripts/gh-auth-browser.sh --no-poll      # just print code+URL, exit
#   scripts/gh-auth-browser.sh --scopes repo,read:org,gist
#
# Note on the client_id: 178c6fc778ccc68e1d6a is the public GitHub CLI client.
# It's the same one `gh auth login` uses; we're not bypassing any security model,
# we're just driving the same OAuth dance from a non-TTY shell.

set -uo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO_ROOT"

# ANSI
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RED=$'\e[31m'; C_GREEN=$'\e[32m'; C_YELLOW=$'\e[33m'
  C_CYAN=$'\e[36m'; C_DIM=$'\e[2m'; C_BOLD=$'\e[1m'; C_RESET=$'\e[0m'
else
  C_RED=''; C_GREEN=''; C_YELLOW=''; C_CYAN=''; C_DIM=''; C_BOLD=''; C_RESET=''
fi

CLIENT_ID="${GH_OAUTH_CLIENT_ID:-178c6fc778ccc68e1d6a}"
SCOPES="repo,read:org,read:user,gist,workflow"
NO_POLL=0
FORCE_NEW=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --scopes)    SCOPES="$2"; shift 2 ;;
    --no-poll)   NO_POLL=1; shift ;;
    --force-new) FORCE_NEW=1; shift ;;     # discard any pending code, request a fresh one
    -h|--help)   sed -n '2,28p' "$0"; exit 0 ;;
    *)           echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

PENDING_FILE=".agent/.gh-auth-pending"

for tool in curl jq python3; do
  command -v "$tool" >/dev/null 2>&1 || { echo "✗ missing tool: $tool" >&2; exit 1; }
done
command -v gh >/dev/null 2>&1 || { echo "✗ missing tool: gh - brew install gh" >&2; exit 1; }

# Already authenticated?
if gh auth status -h github.com >/dev/null 2>&1; then
  user=$(gh api user --jq .login 2>/dev/null || echo "?")
  echo "${C_GREEN}✓ already authenticated as ${C_BOLD}${user}${C_RESET}"
  echo "${C_DIM}  (run with --force to re-auth - or gh auth login)${C_RESET}"
  exit 0
fi

# ── 1. Reuse an in-progress device code if one is still alive ──────────────
# Repeated invocations (agent re-running, or user not noticing) used to call
# GitHub's /login/device/code endpoint each time, which invalidates any
# previous code and confuses a user mid-way through entering it. Instead, we
# stash the active device code in $PENDING_FILE; subsequent runs reuse it
# until it expires. Pass --force-new to bypass and request a fresh code.

DEVICE_CODE=""; USER_CODE=""; VERIFY_URL=""; EXPIRES_IN=""; INTERVAL=""
if (( FORCE_NEW == 0 )) && [[ -f "$PENDING_FILE" ]]; then
  # Read the pending state. Format is `key=value`, one per line.
  pending_device_code=""; pending_user_code=""; pending_verify_url=""
  pending_expires_in=""; pending_interval=""; pending_started_epoch=""
  pending_scopes=""
  while IFS='=' read -r k v; do
    case "$k" in
      device_code)      pending_device_code="$v" ;;
      user_code)        pending_user_code="$v" ;;
      verification_uri) pending_verify_url="$v" ;;
      expires_in)       pending_expires_in="$v" ;;
      interval)         pending_interval="$v" ;;
      started_epoch)    pending_started_epoch="$v" ;;
      scopes)           pending_scopes="$v" ;;
    esac
  done < "$PENDING_FILE"

  if [[ -n "$pending_device_code" && -n "$pending_started_epoch" && -n "$pending_expires_in" ]]; then
    now=$(date +%s)
    elapsed=$(( now - pending_started_epoch ))
    remaining=$(( pending_expires_in - elapsed ))

    if (( remaining < 30 )); then
      echo "${C_YELLOW}▶ previous device code expired (or about to) - requesting a fresh one${C_RESET}"
      rm -f "$PENDING_FILE"
    elif [[ "$pending_scopes" != "$SCOPES" ]]; then
      echo "${C_YELLOW}▶ scopes changed since last attempt - requesting a fresh code${C_RESET}"
      rm -f "$PENDING_FILE"
    else
      echo "${C_GREEN}▶ resuming in-progress device-code authentication${C_RESET}"
      echo "  ${C_DIM}(${remaining}s left; use --force-new to start fresh instead)${C_RESET}"
      DEVICE_CODE="$pending_device_code"
      USER_CODE="$pending_user_code"
      VERIFY_URL="$pending_verify_url"
      EXPIRES_IN="$remaining"
      INTERVAL="${pending_interval:-5}"
    fi
  fi
fi

# ── Request a fresh device code only if we don't already have a live one ──
if [[ -z "$DEVICE_CODE" ]]; then
  echo "${C_CYAN}▶ requesting device code from GitHub…${C_RESET}"
  RESP=$(curl -sS -X POST https://github.com/login/device/code \
     -H "Accept: application/json" \
     -H "User-Agent: agent-gh-auth-browser/1.0" \
     -d "client_id=${CLIENT_ID}&scope=${SCOPES}")

  DEVICE_CODE=$(echo "$RESP" | jq -r '.device_code // empty')
  USER_CODE=$(echo "$RESP" | jq -r '.user_code // empty')
  VERIFY_URL=$(echo "$RESP" | jq -r '.verification_uri // empty')
  EXPIRES_IN=$(echo "$RESP" | jq -r '.expires_in // 600')
  INTERVAL=$(echo "$RESP" | jq -r '.interval // 5')

  if [[ -z "$DEVICE_CODE" || -z "$USER_CODE" ]]; then
    echo "${C_RED}✗ failed to start device-code flow${C_RESET}" >&2
    echo "$RESP" >&2
    exit 1
  fi

  # Persist so the next invocation reuses it instead of requesting another code
  # (which would invalidate this one and break a user mid-flow).
  mkdir -p .agent
  {
    printf 'device_code=%s\n'      "$DEVICE_CODE"
    printf 'user_code=%s\n'         "$USER_CODE"
    printf 'verification_uri=%s\n'  "$VERIFY_URL"
    printf 'expires_in=%s\n'        "$EXPIRES_IN"
    printf 'interval=%s\n'          "$INTERVAL"
    printf 'started_epoch=%s\n'     "$(date +%s)"
    printf 'started_at=%s\n'        "$(date -u +%FT%TZ)"
    printf 'scopes=%s\n'            "$SCOPES"
  } > "$PENDING_FILE"
  chmod 600 "$PENDING_FILE" 2>/dev/null || true
fi

cat <<EOF

${C_BOLD}╔═══════════════════════════════════════════════════════════════╗${C_RESET}
${C_BOLD}║  GitHub device-code authentication                              ║${C_RESET}
${C_BOLD}╠═══════════════════════════════════════════════════════════════╣${C_RESET}
${C_BOLD}║${C_RESET}                                                                 ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}  ${C_DIM}1.${C_RESET} Open this URL in any browser:                            ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}     ${C_CYAN}${C_BOLD}${VERIFY_URL}${C_RESET}                       ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}                                                                 ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}  ${C_DIM}2.${C_RESET} Enter this code:                                          ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}                                                                 ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}        ${C_BOLD}${C_GREEN}┌─────────────────┐${C_RESET}                                  ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}        ${C_BOLD}${C_GREEN}│  ${USER_CODE}      │${C_RESET}                                  ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}        ${C_BOLD}${C_GREEN}└─────────────────┘${C_RESET}                                  ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}                                                                 ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}  ${C_DIM}3.${C_RESET} Sign in (if needed) and approve the requested scopes:    ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}        ${C_DIM}${SCOPES}${C_RESET}                       ${C_BOLD}║${C_RESET}
${C_BOLD}║${C_RESET}                                                                 ${C_BOLD}║${C_RESET}
${C_BOLD}╚═══════════════════════════════════════════════════════════════╝${C_RESET}

  ${C_DIM}Code expires in $((EXPIRES_IN / 60)) minutes. This window can stay open.${C_RESET}
EOF

if (( NO_POLL == 1 )); then
  cat <<EOF

  ${C_YELLOW}--no-poll set: not waiting.${C_RESET} After authorizing in your browser, run:
    ${C_BOLD}make gh-auth-status${C_RESET}
    ${C_BOLD}gh auth status${C_RESET}

EOF
  exit 0
fi

# ── 3. Poll for the token ───────────────────────────────────────────────────
echo
echo "${C_CYAN}▶ polling for authorization (every ${INTERVAL}s)…${C_RESET}"
START=$(date +%s)
TOKEN=""
while true; do
  ELAPSED=$(( $(date +%s) - START ))
  if (( ELAPSED >= EXPIRES_IN )); then
    echo "${C_RED}✗ device code expired before authorization${C_RESET}" >&2
    rm -f "$PENDING_FILE"
    exit 1
  fi
  sleep "$INTERVAL"

  POLL=$(curl -sS -X POST https://github.com/login/oauth/access_token \
    -H "Accept: application/json" \
    -H "User-Agent: agent-gh-auth-browser/1.0" \
    -d "client_id=${CLIENT_ID}&device_code=${DEVICE_CODE}&grant_type=urn:ietf:params:oauth:grant-type:device_code")

  ERR=$(echo "$POLL"  | jq -r '.error // empty')
  TOKEN=$(echo "$POLL" | jq -r '.access_token // empty')

  case "$ERR" in
    "authorization_pending") printf '  %s\n' "${C_DIM}t=${ELAPSED}s - pending (open the URL + enter the code)…${C_RESET}" ;;
    "slow_down")             INTERVAL=$(( INTERVAL + 5 )); echo "  ${C_YELLOW}slow-down hint - bumping poll interval to ${INTERVAL}s${C_RESET}" ;;
    "expired_token"|"access_denied")
       echo "${C_RED}✗ ${ERR}${C_RESET}" >&2
       rm -f "$PENDING_FILE"
       exit 1 ;;
    "")
       [[ -n "$TOKEN" ]] && break
       ;;
    *) echo "${C_YELLOW}  unexpected: ${ERR}${C_RESET}" ;;
  esac
done

echo "${C_GREEN}✓ token received${C_RESET}"
rm -f "$PENDING_FILE"

# ── 4. Hand the token to gh ─────────────────────────────────────────────────
if printf '%s' "$TOKEN" | gh auth login -h github.com --with-token 2>/dev/null; then
  user=$(gh api user --jq .login 2>/dev/null || echo "?")
  echo "${C_GREEN}${C_BOLD}✓ authenticated as ${user}${C_RESET}"

  # Update status file
  python3 - "${REPO_ROOT}/.agent/.gh-auth-status.json" "$user" <<'PY' 2>/dev/null || true
import json, sys, datetime
out, user = sys.argv[1:3]
with open(out, 'w') as f:
    json.dump({
      "schema": 1,
      "outcome": "ok",
      "source": "device-code",
      "user": user,
      "checked_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }, f, indent=2)
PY
  echo "${C_DIM}status: .agent/.gh-auth-status.json${C_RESET}"
  echo
  echo "${C_DIM}Want it to refresh automatically every 4 hours?${C_RESET}"
  echo "  ${C_BOLD}make gh-auth-cron-install${C_RESET}"
  exit 0
fi

echo "${C_RED}✗ gh refused the token${C_RESET}" >&2
exit 1
