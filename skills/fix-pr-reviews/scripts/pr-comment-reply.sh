#!/usr/bin/env bash
# scripts/pr-comment-reply.sh
# Post a "Fixed in <sha>" reply to a PR review-comment thread, AND optionally
# resolve the thread.
#
# Usage:
#   scripts/pr-comment-reply.sh --comment-id 12345678 --message "Fixed in <sha>: <one-liner>"
#   scripts/pr-comment-reply.sh --comment-id 12345678 --message "..." --resolve
#
# Why this exists: the GitHub REST API endpoint for replying to a review
# comment is `POST /repos/.../pulls/<n>/comments/<id>/replies`, and resolving
# requires the GraphQL `resolveReviewThread` mutation against the thread node id.
# We hide both behind one helper.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

COMMENT_ID=""
MESSAGE=""
RESOLVE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --comment-id) COMMENT_ID="$2"; shift 2 ;;
    --message)    MESSAGE="$2"; shift 2 ;;
    --resolve)    RESOLVE=1; shift ;;
    -h|--help)    sed -n '2,18p' "$0"; exit 0 ;;
    *)            echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

[[ -z "$COMMENT_ID" || -z "$MESSAGE" ]] && {
  echo "usage: $0 --comment-id <id> --message <text> [--resolve]" >&2
  exit 2
}

gh auth status >/dev/null 2>&1 || { echo "✗ gh not authed. Run: gh auth login  (or ${SCRIPT_DIR}/gh-auth-browser.sh)" >&2; exit 1; }
OWNER_REPO=$(gh repo view --json nameWithOwner --jq '.nameWithOwner')

# 1. Validate comment-id is numeric (avoids gh-api confusion with weird input)
[[ "$COMMENT_ID" =~ ^[0-9]+$ ]] || {
  echo "✗ --comment-id must be numeric (got: $COMMENT_ID)" >&2
  exit 2
}

# Single trap covering every temp file created below - installed once so the
# second installation doesn't shadow the first if an early exit happens between
# the two. All vars expanded with `:-` so the trap is safe before they're set.
COMMENT_ERR=$(mktemp)
RESP_ERR=$(mktemp)
THREADS_TMP=""
trap 'rm -f "${COMMENT_ERR:-}" "${RESP_ERR:-}" "${THREADS_TMP:-}"' EXIT

# 2. Find the PR number that owns this comment
COMMENT=$(gh api "repos/${OWNER_REPO}/pulls/comments/${COMMENT_ID}" 2> "$COMMENT_ERR") || {
  echo "✗ comment #${COMMENT_ID} not found:" >&2
  sed 's/^/    /' "$COMMENT_ERR" >&2
  exit 1
}
PR_URL=$(echo "$COMMENT" | jq -r '.pull_request_url // empty')
PR_NUMBER=$(basename "$PR_URL")
[[ "$PR_NUMBER" =~ ^[0-9]+$ ]] || {
  echo "✗ couldn't determine PR number for comment #${COMMENT_ID} (response: '${PR_URL:-empty}')" >&2
  exit 1
}

# 3. Reply. Capture stdout and stderr separately so we don't mingle gh's diagnostic
# text into RESP and then mis-parse it as JSON.
RESP=$(gh api -X POST \
  "repos/${OWNER_REPO}/pulls/${PR_NUMBER}/comments/${COMMENT_ID}/replies" \
  -f body="$MESSAGE" 2> "$RESP_ERR")
REPLY_ID=$(echo "$RESP" | jq -r '.id // empty' 2>/dev/null)
if [[ -n "$REPLY_ID" ]]; then
  echo "✓ replied to comment #${COMMENT_ID} on PR #${PR_NUMBER} (reply id: ${REPLY_ID})"
else
  echo "✗ reply failed for comment #${COMMENT_ID}:" >&2
  [[ -s "$RESP_ERR" ]] && sed 's/^/    /' "$RESP_ERR" >&2
  [[ -n "$RESP" ]] && echo "  body: $(echo "$RESP" | head -c 300)" >&2
  exit 1
fi

# 4. Optionally resolve the thread. PRs with >100 review threads are real
# (long-lived branches accumulate them), so paginate. The inner `comments(first:50)`
# is OK because we only need to confirm a single matching databaseId; threads
# rarely have >50 replies and we only care about the first match.
if (( RESOLVE == 1 )); then
  THREADS_TMP=$(mktemp)
  : > "$THREADS_TMP"
  endCursor=""
  has_next=true
  while [[ "$has_next" == "true" ]]; do
    page=$(gh api graphql \
      -f query='
        query($owner:String!, $repo:String!, $pr:Int!, $endCursor:String) {
          repository(owner:$owner, name:$repo) {
            pullRequest(number:$pr) {
              reviewThreads(first: 100, after: $endCursor) {
                pageInfo { hasNextPage endCursor }
                nodes { id comments(first:50){ nodes { databaseId } } }
              }
            }
          }
        }' \
      -f owner="${OWNER_REPO%%/*}" -f repo="${OWNER_REPO##*/}" \
      -F pr="$PR_NUMBER" \
      ${endCursor:+-f endCursor="$endCursor"} \
      2>/dev/null) || break
    echo "$page" >> "$THREADS_TMP"
    has_next=$(echo "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.hasNextPage // false')
    endCursor=$(echo "$page" | jq -r '.data.repository.pullRequest.reviewThreads.pageInfo.endCursor // empty')
    [[ -z "$endCursor" ]] && break
  done

  THREAD_ID=$(jq -r --argjson cid "$COMMENT_ID" '
        .data.repository.pullRequest.reviewThreads.nodes[]
        | select(.comments.nodes[].databaseId == $cid)
        | .id' "$THREADS_TMP" 2>/dev/null | head -1)

  if [[ -n "$THREAD_ID" ]]; then
    if gh api graphql \
        -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{id isResolved}}}' \
        -f id="$THREAD_ID" >/dev/null 2>&1; then
      echo "✓ resolved thread (id: ${THREAD_ID})"
    else
      echo "⚠ reply landed but thread-resolve mutation failed (you can mark it resolved manually)"
    fi
  else
    echo "⚠ reply landed but couldn't locate the thread for comment #${COMMENT_ID} after paginating; not resolved"
  fi
fi
