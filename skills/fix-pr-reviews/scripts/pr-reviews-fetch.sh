#!/usr/bin/env bash
# scripts/pr-reviews-fetch.sh
# Fetch + normalize PR review comments from configured reviewer bots.
#
# Pipeline:
#   1. Detect the PR for the current branch (or accept --pr <N>).
#   2. Pull both review-comments (line-attached) and issue-comments (top-level).
#   3. Filter to comments authored by bots listed in .agent/review-bots.yaml (enabled=true).
#   4. For each comment, run the bot's parser to extract severity.
#   5. Skip comments that are part of a RESOLVED review thread (GraphQL).
#   6. Emit a single normalized JSON manifest to .agent/pr-reviews/<pr>.json.
#
# Usage:
#   scripts/pr-reviews-fetch.sh                # auto-detect PR for current branch
#   scripts/pr-reviews-fetch.sh --pr 752       # explicit PR
#   scripts/pr-reviews-fetch.sh --bot macroscope --pr 752
#   scripts/pr-reviews-fetch.sh --include-resolved   # opt in to resolved threads
#   scripts/pr-reviews-fetch.sh --include-outdated   # opt in to outdated comments
#                                                    # (default: skip both)
#
# Output (.agent/pr-reviews/<pr>.json):
#   {
#     "pr_number": 752,
#     "branch": "...",
#     "fetched_at": "2026-04-27T…Z",
#     "comments": [
#       {
#         "id": 12345,
#         "thread_id": "PRT_…",
#         "bot": "macroscope",
#         "severity": "critical",
#         "author": "macroscopeapp[bot]",
#         "file": "service-core/.../Foo.java",
#         "line": 42,
#         "url": "https://github.com/.../#discussion_r12345",
#         "title": "first non-empty line of body",
#         "body": "full markdown",
#         "resolved": false,
#         "in_reply_to": null
#       },
#       …
#     ],
#     "summary": { "critical": 3, "high": 5, "medium": 7, "low": 2, "info": 1 }
#   }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

OUT_DIR="${REPO_ROOT}/.agent/pr-reviews"
CONFIG="${REPO_ROOT}/.agent/review-bots.yaml"; [[ -f "$CONFIG" ]] || CONFIG="${SCRIPT_DIR}/../config/review-bots.yaml"
PARSER_DIR="${SCRIPT_DIR}/review-parsers"
mkdir -p "$OUT_DIR"

# ── Args ──
PR=""
BOT_FILTER=""
INCLUDE_RESOLVED=0
INCLUDE_OUTDATED=0
need_value() { [[ -n "${2:-}" ]] || { echo "✗ $1 requires a value" >&2; exit 2; }; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pr)               need_value "$1" "${2:-}"; PR="$2"; shift 2 ;;
    --bot)              need_value "$1" "${2:-}"; BOT_FILTER="$2"; shift 2 ;;
    --include-resolved) INCLUDE_RESOLVED=1; shift ;;
    --include-outdated) INCLUDE_OUTDATED=1; shift ;;
    -h|--help)          sed -n '2,30p' "$0"; exit 0 ;;
    *)                  echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

# ── Tooling check ──
for tool in gh yq jq python3; do
  command -v "$tool" >/dev/null 2>&1 || { echo "[pr-reviews] missing tool: $tool" >&2; exit 1; }
done
gh auth status >/dev/null 2>&1 || { echo "[pr-reviews] gh not authenticated. Run: gh auth login" >&2; exit 1; }

# ── Detect PR if not given ──
if [[ -z "$PR" ]]; then
  PR=$(gh pr view --json number --jq '.number' 2>/dev/null || true)
  if [[ -z "$PR" ]]; then
    echo "[pr-reviews] no open PR for the current branch. Pass --pr <N> explicitly." >&2
    exit 1
  fi
fi
echo "[pr-reviews] fetching review comments for PR #${PR}…"

# ── Repo identity ──
OWNER_REPO=$(gh repo view --json nameWithOwner --jq '.nameWithOwner')
BRANCH=$(git rev-parse --abbrev-ref HEAD)

# ── Read enabled bots from config (bash 3.2-portable: no mapfile) ──
BOTS=()
while IFS= read -r _line; do
  [[ -n "$_line" ]] && BOTS+=("$_line")
done < <(yq -r '.bots[] | select(.enabled == true) | "\(.key)|\(.match)|\(.parser)"' "$CONFIG")
if (( ${#BOTS[@]} == 0 )); then
  echo "[pr-reviews] no enabled bots in $CONFIG" >&2
  exit 1
fi
if [[ -n "$BOT_FILTER" ]]; then
  filtered=()
  for b in "${BOTS[@]}"; do
    [[ "${b%%|*}" == "$BOT_FILTER" ]] && filtered+=("$b")
  done
  # `${#arr[@]}` always evaluates to 0 for an empty array even under `set -u`
  # (the length op short-circuits unbound expansion). The earlier
  # `${#arr[@]:-0}` is invalid bash 3.2 parameter syntax - you cannot combine
  # `#` with `:-` - and threw "bad substitution".
  if (( ${#filtered[@]} == 0 )); then
    echo "[pr-reviews] bot filter '$BOT_FILTER' matched 0 enabled bots" >&2
    exit 1
  fi
  BOTS=("${filtered[@]}")
fi

# ── Fetch comments (review + issue) ──
TMP_REVIEW=$(mktemp); TMP_ISSUE=$(mktemp); TMP_THREADS=$(mktemp)

# Capture stderr separately so we can surface a real failure instead of
# silently producing an empty manifest when the API is down or the PR doesn't exist.
TMP_REVIEW_ERR=$(mktemp); TMP_ISSUE_ERR=$(mktemp); TMP_THREADS_ERR=$(mktemp)
trap 'rm -f "$TMP_REVIEW" "$TMP_ISSUE" "$TMP_THREADS" "$TMP_REVIEW_ERR" "$TMP_ISSUE_ERR" "$TMP_THREADS_ERR"' EXIT

if ! gh api --paginate "repos/${OWNER_REPO}/pulls/${PR}/comments?per_page=100" > "$TMP_REVIEW" 2> "$TMP_REVIEW_ERR"; then
  echo "[pr-reviews] ✗ failed to fetch review-comments for PR #${PR}:" >&2
  sed 's/^/    /' "$TMP_REVIEW_ERR" >&2
  exit 1
fi
if ! gh api --paginate "repos/${OWNER_REPO}/issues/${PR}/comments?per_page=100" > "$TMP_ISSUE" 2> "$TMP_ISSUE_ERR"; then
  echo "[pr-reviews] ⚠ issue-comments fetch failed (continuing with review-comments only):" >&2
  sed 's/^/    /' "$TMP_ISSUE_ERR" >&2
  : > "$TMP_ISSUE"   # treat as empty
fi

# ── Resolved review threads (GraphQL) - paginate beyond 100 ──
# Lets us skip comments whose thread the developer already resolved.
echo "{}" > "$TMP_THREADS"
gh api graphql --paginate -f query='
  query($owner:String!, $repo:String!, $pr:Int!, $endCursor:String) {
    repository(owner:$owner, name:$repo) {
      pullRequest(number:$pr) {
        reviewThreads(first: 100, after: $endCursor) {
          pageInfo { hasNextPage endCursor }
          nodes { id isResolved comments(first: 50) { nodes { databaseId } } }
        }
      }
    }
  }' -f owner="${OWNER_REPO%%/*}" -f repo="${OWNER_REPO##*/}" -F pr="$PR" \
   > "$TMP_THREADS" 2> "$TMP_THREADS_ERR" \
   || echo "[pr-reviews] ⚠ reviewThreads GraphQL paginate failed; resolved-thread data unavailable so already-resolved comments may leak into the output" >&2

# ── Match a comment author to a bot row ──
# Serialise BOTS into a newline-separated env var so the function works inside
# `| while read` subshells on bash 3.2 (where array inheritance is buggy).
BOTS_SERIALISED=$(printf '%s\n' "${BOTS[@]}")
export BOTS_SERIALISED

match_bot() {
  local login_lc="$1"
  while IFS='|' read -r key match parser; do
    [[ -z "$key" ]] && continue
    local match_lc; match_lc=$(echo "$match" | tr '[:upper:]' '[:lower:]')
    if [[ "$login_lc" == *"$match_lc"* ]]; then
      echo "$key|$parser"; return 0
    fi
  done <<< "$BOTS_SERIALISED"
  return 1
}

# ── Build resolved-id set ──
RESOLVED_IDS=$(jq -r '
  .data.repository.pullRequest.reviewThreads.nodes[]
  | select(.isResolved == true)
  | .comments.nodes[].databaseId
' "$TMP_THREADS" 2>/dev/null | sort -u | paste -sd, - || true)

is_resolved() {
  [[ -z "$RESOLVED_IDS" ]] && return 1
  [[ ",$RESOLVED_IDS," == *",$1,"* ]]
}

# ── Build comment-id → thread-id map (for downstream tools that group by thread) ──
COMMENT_THREAD_MAP=$(mktemp)
jq -r '
  .data.repository.pullRequest.reviewThreads.nodes[]
  | .id as $tid
  | .comments.nodes[]
  | "\(.databaseId)\t\($tid)"
' "$TMP_THREADS" 2>/dev/null | sort -u > "$COMMENT_THREAD_MAP" || true

thread_id_for() {
  awk -F'\t' -v cid="$1" '$1==cid{print $2; exit}' "$COMMENT_THREAD_MAP" 2>/dev/null
}

# ── Normalize comments into one JSONL stream ──
NORMALIZED=$(mktemp); trap 'rm -f "$TMP_REVIEW" "$TMP_ISSUE" "$TMP_THREADS" "$TMP_REVIEW_ERR" "$TMP_ISSUE_ERR" "$TMP_THREADS_ERR" "$NORMALIZED" "$COMMENT_THREAD_MAP"' EXIT
: > "$NORMALIZED"

# Helper: one comment → one JSON line
emit_comment() {
  local raw="$1" kind="$2"   # kind: review|issue
  local id author body file line url thread_id in_reply_to position original_position
  id=$(jq -r '.id'                              <<<"$raw")
  author=$(jq -r '.user.login // ""'            <<<"$raw")
  body=$(jq -r '.body // ""'                    <<<"$raw")
  url=$(jq -r '.html_url // ""'                 <<<"$raw")
  if [[ "$kind" == "review" ]]; then
    file=$(jq -r '.path // ""'                   <<<"$raw")
    line=$(jq -r '.line // .original_line // 0'  <<<"$raw")
    in_reply_to=$(jq -r '.in_reply_to_id // null' <<<"$raw")
    position=$(jq -r '.position // empty'        <<<"$raw")
    original_position=$(jq -r '.original_position // empty' <<<"$raw")
  else
    file=""; line=0; in_reply_to=null; position=""; original_position=""
  fi

  local author_lc; author_lc=$(echo "$author" | tr '[:upper:]' '[:lower:]')
  local matched; matched=$(match_bot "$author_lc") || return 0   # not from a tracked bot
  local bot_key parser_name
  IFS='|' read -r bot_key parser_name <<< "$matched"

  # Resolved check (review threads only - issue comments are never threaded)
  local resolved="false"
  if [[ "$kind" == "review" ]] && is_resolved "$id"; then resolved="true"; fi
  if [[ "$resolved" == "true" && "$INCLUDE_RESOLVED" == "0" ]]; then return 0; fi

  # Outdated check - only meaningful for review comments (line-attached).
  # GitHub marks a comment outdated when its anchor line no longer exists in
  # the current diff (the user edited / removed that code in a later commit).
  # The signal: `position` is null/empty while `original_position` is non-empty.
  # `line` also falls back to `original_line` in our jq above, so file:line
  # still renders something, but the comment is no longer actionable.
  local outdated="false"
  if [[ "$kind" == "review" && -z "$position" && -n "$original_position" ]]; then
    outdated="true"
  fi
  if [[ "$outdated" == "true" && "$INCLUDE_OUTDATED" == "0" ]]; then return 0; fi

  # Severity. Always invoke via `bash` so a missing executable bit on a fresh
  # checkout doesn't silently fall back to default.sh (which is the same kind
  # of file and could also lack +x).
  local parser_path="${PARSER_DIR}/${parser_name}.sh"
  [[ -f "$parser_path" ]] || parser_path="${PARSER_DIR}/default.sh"
  local severity; severity=$(printf '%s' "$body" | bash "$parser_path" "$bot_key")
  [[ -z "$severity" ]] && severity="medium"   # never let an empty severity through

  local title; title=$(printf '%s' "$body" | sed '/^[[:space:]]*$/d' | head -n1 | cut -c1-160)

  local thread_id=""
  if [[ "$kind" == "review" ]]; then
    thread_id=$(thread_id_for "$id")
  fi

  jq -nc \
    --argjson id "$id" \
    --arg     bot "$bot_key" \
    --arg     severity "$severity" \
    --arg     author "$author" \
    --arg     file "$file" \
    --argjson line "${line:-0}" \
    --arg     url "$url" \
    --arg     title "$title" \
    --arg     body "$body" \
    --arg     resolved "$resolved" \
    --arg     outdated "$outdated" \
    --arg     thread_id "$thread_id" \
    --argjson in_reply_to "${in_reply_to:-null}" \
    '{id:$id, bot:$bot, severity:$severity, author:$author, file:$file, line:$line,
      url:$url, title:$title, body:$body,
      resolved:($resolved=="true"), outdated:($outdated=="true"),
      thread_id:(if $thread_id == "" then null else $thread_id end),
      in_reply_to:$in_reply_to}'
}

# Iterate review comments
jq -c '.[]' "$TMP_REVIEW" 2>/dev/null | while IFS= read -r c; do
  emit_comment "$c" review
done >> "$NORMALIZED"

# Iterate issue (top-level) comments
jq -c '.[]' "$TMP_ISSUE" 2>/dev/null | while IFS= read -r c; do
  emit_comment "$c" issue
done >> "$NORMALIZED"

# ── Sort by severity, then file, then line ──
SEVERITY_ORDER=$(yq -r '.severity_order | join(",")' "$CONFIG")
OUT_FILE="${OUT_DIR}/${PR}.json"

python3 - "$NORMALIZED" "$OUT_FILE" "$PR" "$BRANCH" "$OWNER_REPO" "$SEVERITY_ORDER" <<'PY'
import json, sys, datetime
src, out_path, pr, branch, repo, sev_order_str = sys.argv[1:7]
sev_order = sev_order_str.split(",")
sev_rank = {s: i for i, s in enumerate(sev_order)}

comments = []
for line in open(src):
    line = line.strip()
    if not line: continue
    try: comments.append(json.loads(line))
    except json.JSONDecodeError: continue

# Dedup by id (review + issue paths can both touch the same comment in rare cases)
seen, deduped = set(), []
for c in comments:
    if c["id"] in seen: continue
    seen.add(c["id"]); deduped.append(c)

deduped.sort(key=lambda c: (sev_rank.get(c.get("severity","medium"), 99),
                            c.get("file") or "", c.get("line") or 0))

summary = {}
for c in deduped:
    s = c["severity"]; summary[s] = summary.get(s, 0) + 1

manifest = {
  "schema": 1,
  "pr_number": int(pr),
  "repo": repo,
  "branch": branch,
  "fetched_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
  "summary": summary,
  "comments": deduped,
}
# Atomic write - pid-suffixed tmp + os.replace. Two parallel runs can't stomp
# each other's tmp file because each pid gets its own. os.replace is atomic.
import os as _os
tmp_path = "{}.tmp.{}".format(out_path, _os.getpid())
try:
    with open(tmp_path, "w") as f:
        json.dump(manifest, f, indent=2)
    _os.replace(tmp_path, out_path)
finally:
    if _os.path.exists(tmp_path):
        try: _os.unlink(tmp_path)
        except OSError: pass

# Human-readable summary on stdout
total = len(deduped)
by_bot = {}
for c in deduped: by_bot[c["bot"]] = by_bot.get(c["bot"], 0) + 1
print(f"[pr-reviews] PR #{pr} on {branch} → {total} unresolved comment(s) → {out_path}")
if total:
    print("[pr-reviews] severity:", ", ".join(f"{k}={v}" for k,v in summary.items()))
    print("[pr-reviews] by bot:  ", ", ".join(f"{k}={v}" for k,v in by_bot.items()))
PY
