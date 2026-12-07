#!/usr/bin/env bash
# scripts/lib/bypass.sh - controlled bypass for hooks + CI gates.
#
# Three layers, increasingly hard to use:
#   1. LOCAL  - set AGENT_BYPASS=<gate> AGENT_BYPASS_REASON="…" before the command.
#               Logged to .husky/.bypass-audit.log. CI still re-checks.
#   2. CI     - apply a `bypass:<gate>` label on the PR. The label may only
#               be applied by a GitHub user with admin/maintainer permission.
#               Logged via a sticky PR comment + workflow ::warning::.
#   3. ADMIN  - repo-admin can apply `bypass:admin` (escape valve). Strongest
#               audit trail; sticky comment + Slack webhook (optional).
#
# Functions:
#   bypass_check <gate>           → "0" if bypass authorized, "1" otherwise.
#                                   When 0, also prints the audit message to stderr.
#   bypass_audit_local <gate>     → write to .husky/.bypass-audit.log
#   bypass_audit_ci <gate> <actor> → emit ::warning:: + return 0 (sticky comment posted by workflow)
#   require_bypass_reason         → exits 1 if AGENT_BYPASS_REASON missing/empty
#
# Allowed gates (by name):
#   quality-gate, branch-policy, commit-msg, doc-drift, static-on-diff, admin (ALL)
#   PII has no bypass key - the scan runs only in CI (pr-pii-scan.yml).
#   Silence false positives inline with `// pii-scan: allow - <reason>`
#   on the offending line.

[[ -n "${AGENT_BYPASS_LIB_LOADED:-}" ]] && return 0
AGENT_BYPASS_LIB_LOADED=1

REPO_ROOT="${REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
AUDIT_LOG="${REPO_ROOT}/.husky/.bypass-audit.log"

require_bypass_reason() {
  if [[ -z "${AGENT_BYPASS_REASON:-}" ]] || (( ${#AGENT_BYPASS_REASON} < 12 )); then
    # Intentionally terse - bypass syntax is documented only in
    # docs/HOOKS.md (ai-engineering-config) (read-once, audited path).
    echo "✗ bypass denied (insufficient reason)" >&2
    return 1
  fi
}

bypass_audit_local() {
  local gate="$1"
  local sha; sha=$(git rev-parse HEAD 2>/dev/null || echo "?")
  local user; user=$(git config user.email 2>/dev/null || whoami)
  local ts;   ts=$(date -u +"%FT%TZ")
  mkdir -p "$(dirname "$AUDIT_LOG")"
  printf '%s\t%s\t%s\t%s\t%s\n' "$ts" "$user" "$gate" "$sha" "${AGENT_BYPASS_REASON:-(none)}" \
    >> "$AUDIT_LOG"
  echo "  ⚠ bypass logged to ${AUDIT_LOG#$REPO_ROOT/}" >&2
}

# Local bypass is OFF BY DEFAULT.
#
# To allow bypass at all, ONE of the following must be true:
#   (a) AGENT_BYPASS_ENABLED=1 environment variable is set in the SAME command, OR
#   (b) a time-boxed flag file ".husky/.bypass-enabled" exists and has not expired.
#       Create with:  make bypass-enable DURATION=30 REASON='...'
#       Cancel with:  make bypass-disable
#
# Plus the per-invocation gates already required:
#   - AGENT_BYPASS=<gate> selecting which gate(s)
#   - AGENT_BYPASS_REASON="..." giving a reason ≥ 12 chars
#
# Returns 0 (allow), 1 (deny / no bypass requested), 2 (bypass requested but DISABLED).
bypass_check_local() {
  local gate="$1"
  [[ -z "${AGENT_BYPASS:-}" ]] && return 1

  # AGENT_BYPASS may be: "all" | "<gate>" | "<g1>,<g2>,..."
  local matches=0
  if [[ ",${AGENT_BYPASS}," == *",all,"* ]] \
     || [[ ",${AGENT_BYPASS}," == *",${gate},"* ]]; then
    matches=1
  fi
  (( matches )) || return 1

  # ── Bypass is OFF by default. Require explicit opt-in. ──
  local opt_in=0

  # (a) per-invocation env-var
  [[ "${AGENT_BYPASS_ENABLED:-0}" == "1" ]] && opt_in=1

  # (b) time-boxed flag file
  local flag="${REPO_ROOT}/.husky/.bypass-enabled"
  if [[ -f "$flag" ]]; then
    # Format:
    #   expires_at=2026-04-26T20:00:00Z
    #   reason=...
    local exp; exp=$(awk -F= '/^expires_at=/{print $2; exit}' "$flag")
    if [[ -n "$exp" ]]; then
      local now; now=$(date -u +"%FT%TZ")
      if [[ "$now" < "$exp" ]]; then
        opt_in=1
      else
        echo "  ⚠ bypass flag at $flag has EXPIRED ($exp). Removing." >&2
        rm -f "$flag"
      fi
    fi
  fi

  if (( ! opt_in )); then
    # Silent denial. Process exits via the calling hook's normal failure path.
    # Bypass syntax is not advertised here by design - see docs/HOOKS.md (ai-engineering-config).
    return 2
  fi

  require_bypass_reason || return 1
  return 0
}

# Emit a banner explaining the bypass to the user and audit log.
bypass_announce_local() {
  local gate="$1"
  local user; user=$(git config user.email 2>/dev/null || whoami)
  cat >&2 <<EOF

╭──────────────────────────────────────────────────────────────╮
│  ⚠  BYPASS ACTIVE - gate: ${gate}
│     reason: ${AGENT_BYPASS_REASON}
│     user:   ${user}
│  CI WILL RE-RUN THE SAME GATE. Bypass is local-only;
│  the PR may still be blocked. Reason is logged for audit.
╰──────────────────────────────────────────────────────────────╯

EOF
}

# CI bypass - also OFF BY DEFAULT.
#
# Three conditions must ALL be satisfied for a CI bypass to take effect:
#   1. The repo has a committed .bypass-policy.yaml with `enabled: true`
#      AND the requested gate is listed under `allowed_gates:` (or `admin` is allowed and label is bypass:admin).
#   2. The PR has the matching `bypass:<gate>` (or `bypass:admin`) label.
#   3. The actor (the user who triggered the workflow) has admin/maintain/write permission.
#
# Returns 0 (allow), 1 (deny).
bypass_check_ci() {
  local gate="$1"
  [[ "${GITHUB_EVENT_NAME:-}" == "pull_request" ]] || return 1

  # Condition 1: repo policy file
  local policy=".bypass-policy.yaml"
  if [[ ! -f "$policy" ]]; then
    return 1   # silent - bypass simply doesn't exist
  fi
  local enabled allowed_gates
  enabled=$(awk -F: '/^[[:space:]]*enabled:/{gsub(/[[:space:]]/,"",$2); print $2; exit}' "$policy")
  if [[ "$enabled" != "true" ]]; then
    return 1
  fi
  # Strip whitespace and YAML list-item dash markers, but PRESERVE hyphens
  # inside gate names like `quality-gate`, `commit-msg`, `doc-drift`. Earlier
  # this used `tr -d '[:space:]-'` which collapsed `quality-gate` to
  # `qualitygate`, so the comparison below could never match a hyphenated gate
  # and CI bypass silently failed for every documented gate. Use sed to drop
  # only the leading `- ` of YAML list items, then strip whitespace separately.
  #
  # `tr -d '[:space:]'` would collapse newline-separated YAML list items
  # ("- quality-gate\n- commit-msg") into a single "quality-gatecommit-msg"
  # token that never matches anything. Drop only horizontal whitespace so
  # the per-item newlines fed into the `while read` loop below survive.
  #
  allowed_gates=$(awk '/^[[:space:]]*allowed_gates:/{flag=1;next} /^[a-zA-Z]/{flag=0} flag{print}' "$policy" \
                   | sed -E 's/^[[:space:]]*-[[:space:]]+//' \
                   | tr -d ' \t' \
                   | tr ',' '\n')
  local gate_allowed=0
  while IFS= read -r g; do
    [[ -z "$g" ]] && continue
    [[ "$g" == "$gate" || "$g" == "admin" ]] && gate_allowed=1
  done <<< "$allowed_gates"
  (( gate_allowed )) || return 1

  # Condition 2: gh CLI + label present
  if ! command -v gh >/dev/null 2>&1; then
    echo "::warning::bypass-check-ci: gh CLI missing - bypass not honored" >&2
    return 1
  fi
  local labels matched_label="" has_label=0
  # ${GITHUB_REF#refs/pull/} on a `refs/pull/123/merge` ref produces
  # `123/merge`, not `123` - `gh pr view 123/merge` then fails silently and
  # bypass labels are lost. Strip the trailing `/merge` (or `/head`) suffix.
  #
  local _pr="${PR_NUMBER:-${GITHUB_REF#refs/pull/}}"
  _pr="${_pr%%/*}"
  labels=$(gh pr view "$_pr" --json labels -q '.labels[].name' 2>/dev/null || true)
  for want in "bypass:${gate}" "bypass:admin"; do
    echo "$labels" | grep -qx "$want" && { has_label=1; matched_label="$want"; break; }
  done
  (( has_label )) || return 1

  # Condition 3: actor has admin/maintain/write permission
  local perm
  perm=$(gh api "/repos/${GITHUB_REPOSITORY}/collaborators/${GITHUB_ACTOR}/permission" \
         -q '.permission' 2>/dev/null || echo "none")
  case "$perm" in
    admin|maintain|write) ;;
    *)
      echo "::error::bypass-check-ci: label '${matched_label}' present but ${GITHUB_ACTOR} lacks admin/maintain/write (perm=${perm}) - denied" >&2
      return 1
      ;;
  esac

  echo "::warning::bypass-check-ci: ${gate} bypass authorized via label '${matched_label}' by ${GITHUB_ACTOR} (perm=${perm})" >&2
  mkdir -p .quality-gate
  {
    echo "## ⚠ Quality gate bypass ACTIVE"
    echo ""
    echo "- Gate: \`${gate}\`"
    echo "- Label: \`${matched_label}\`"
    echo "- Authorized by: @${GITHUB_ACTOR} (\`${perm}\`)"
    echo "- Policy: this gate is in \`.bypass-policy.yaml\` → \`allowed_gates\`"
    echo "- Run: ${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID:-?}"
    echo ""
    echo "**Reviewers:** Confirm the bypass is appropriate. Document the reason in the PR description."
  } > .quality-gate/bypass-comment.md
  return 0
}
