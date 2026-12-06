#!/usr/bin/env bash
# scripts/pr-comments-resolve-batch.sh
#
# Batch-reply + resolve every comment in a selection JSON, all referencing
# a single commit SHA. Used by fix-pr-reviews skill at Step 11 (post-push).
#
# Inputs:
#   --pr <N>            PR number (auto-detected from current branch if omitted)
#   --commit <sha>      SHA to reference in every reply (default: current HEAD short)
#   --selected <path>   Selection manifest (default: .agent/pr-reviews/<PR>-selected.json)
#   --fix-log <path>    Optional .tsv "comment-id<TAB>file:line<TAB>test<TAB>one-liner"
#                       written by the agent during Step 6c. If absent, messages are
#                       built from the selection manifest's title field.
#   --parallel <N>      Concurrent thread-resolve workers (default 4)
#   --dry-run           Print what would happen, do nothing
#
# Output: per-line ✓/✗ for each comment id; non-zero exit on any failure.
#
# Reply message format per thread:
#   "Fixed in <sha>: <file:line> — <one-liner>. Test: <NewTest>." (TESTABLE)
#   "Fixed in <sha>: <file:line> — <one-liner>. (doc fix; no test added)" (DOC)
#
# DECLINED comments must be handled with `pr-comment-reply.sh` directly so the
# agent can write the rationale. This script always passes --resolve.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

PR=""
SHA=""
SELECTED=""
FIX_LOG=""
PARALLEL=4
DRY_RUN=0
need_value() { [[ -n "${2:-}" ]] || { echo "✗ $1 requires a value" >&2; exit 2; }; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pr)        need_value "$1" "${2:-}"; PR="$2"; shift 2 ;;
    --commit)    need_value "$1" "${2:-}"; SHA="$2"; shift 2 ;;
    --selected)  need_value "$1" "${2:-}"; SELECTED="$2"; shift 2 ;;
    --fix-log)   need_value "$1" "${2:-}"; FIX_LOG="$2"; shift 2 ;;
    --parallel)  need_value "$1" "${2:-}"; PARALLEL="$2"; shift 2 ;;
    --dry-run)   DRY_RUN=1; shift ;;
    -h|--help)   sed -n '2,30p' "$0"; exit 0 ;;
    *)           echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

# Auto-detect inputs.
[[ -z "$PR" ]]       && PR=$(gh pr view --json number --jq '.number' 2>/dev/null || true)
[[ -z "$PR" ]]       && { echo "✗ no PR. Pass --pr <N>." >&2; exit 1; }
[[ -z "$SHA" ]]      && SHA=$(git rev-parse --short HEAD)
[[ -z "$SELECTED" ]] && SELECTED="${REPO_ROOT}/.agent/pr-reviews/${PR}-selected.json"
[[ -f "$SELECTED" ]] || { echo "✗ no selection file: $SELECTED" >&2; exit 1; }
[[ -z "$FIX_LOG" ]]  && FIX_LOG="${REPO_ROOT}/.agent/pr-reviews/${PR}-fix-log.tsv"
# fix-log is optional — fall through silently if absent.

# Sanitise PARALLEL to a positive int (xargs -P 0 means "as many as possible";
# tighten to 1 if user passes garbage).
[[ "$PARALLEL" =~ ^[0-9]+$ ]] || PARALLEL=4
(( PARALLEL < 1 )) && PARALLEL=1

# ANSI
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_GREEN=$'\e[32m'; C_RED=$'\e[31m'; C_YEL=$'\e[33m'; C_DIM=$'\e[2m'; C_BOLD=$'\e[1m'; C_RESET=$'\e[0m'
else
  C_GREEN=''; C_RED=''; C_YEL=''; C_DIM=''; C_BOLD=''; C_RESET=''
fi

# Single cleanup hook for ALL temp files. Pre-initialise to empty so
# `set -u` + the trap firing during early exit (before mktemp ran) can't
# crash on an unbound variable. Stacking traps via `trap … EXIT` later
# would replace this one — call sites just assign the variable, never
# re-register the trap.
QUEUE=""
EXISTING_PARENTS=""
cleanup() {
  rm -f "${QUEUE:-}" "${EXISTING_PARENTS:-}"
}
trap cleanup EXIT

# Build the work queue: tab-separated "id<TAB>message".
# fix-log columns: comment-id, file:line, test|-, one-liner
QUEUE=$(mktemp)

if python3 - "$SELECTED" "$SHA" "$FIX_LOG" > "$QUEUE" <<'PY'
import json, os, sys

sel_path, sha, fix_log = sys.argv[1], sys.argv[2], sys.argv[3]
sel = json.load(open(sel_path))

# Index fix-log by comment-id. Missing rows fall back to selection title.
log = {}
if fix_log and os.path.exists(fix_log):
    with open(fix_log) as fh:
        for line in fh:
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 4:
                cid, loc, test, one = parts[0], parts[1], parts[2], parts[3]
                log[cid] = {"loc": loc, "test": test, "one": one}

for c in sel.get("comments", []):
    cid = str(c["id"])
    rec = log.get(cid)
    if rec:
        loc = rec["loc"] or ""
        test = rec["test"] or ""
        one  = rec["one"] or ""
    else:
        loc = (c.get("file") or "")
        if c.get("line"):
            loc += f":{c['line']}"
        test = ""
        title_lines = (c.get("title") or "").splitlines()
        one = (title_lines[0] if title_lines else "")[:140]

    suffix = f" Test: {test}." if test and test != "-" else ""
    if not test or test == "-":
        # No test — usually doc fix; flag it so reviewers know why.
        suffix = " (doc fix; no test added)"

    msg = f"Fixed in {sha}: {loc} — {one}.{suffix}"
    # Tabs in messages would corrupt the TSV pipe — replace.
    msg = msg.replace("\t", " ").replace("\n", " ")
    print(f"{cid}\t{msg}")
PY
then
  :  # python succeeded; QUEUE is populated.
else
  # Surface the real error rather than silently treating empty queue as
  # "nothing to do" and exiting 0 — the caller would think every thread
  # got resolved when in fact none did.
  echo "${C_RED}✗ python3 failed to build the resolve queue${C_RESET}" >&2
  exit 1
fi

TOTAL=$(wc -l < "$QUEUE" | tr -d ' ')
if (( TOTAL == 0 )); then
  echo "${C_YEL}no comments in selection — nothing to do${C_RESET}"
  exit 0
fi

echo "${C_BOLD}resolving ${TOTAL} thread(s) on PR #${PR} → ${SHA}${C_RESET}  ${C_DIM}(parallel=${PARALLEL})${C_RESET}"

if (( DRY_RUN )); then
  echo "${C_YEL}DRY RUN — printing planned actions only${C_RESET}"
  while IFS=$'\t' read -r cid msg; do
    printf "  %s %s\n" "${C_DIM}[dry]${C_RESET}" "$cid → $msg"
  done < "$QUEUE"
  exit 0
fi

REPLY_SCRIPT="${SCRIPT_DIR}/pr-comment-reply.sh"
[[ -x "$REPLY_SCRIPT" ]] || { echo "✗ missing reply script: $REPLY_SCRIPT" >&2; exit 1; }

# ── Idempotency: if a parent already has a reply from us referencing the
# same SHA, skip it. Without this, a re-run double-posts every reply (the
# resolver is naturally invoked from skill flows that may retry; one round
# of double-posting on PR #752 produced 15 duplicate "Fixed in <sha>" lines
# that had to be manually cleaned up). (#dup-after-rerun-on-pr-752)
EXISTING_PARENTS=$(mktemp)
# trap is set once at top of file via cleanup() — see
ME=$(gh api user --jq .login 2>/dev/null || echo "")
if [[ -n "$ME" ]]; then
  # Grab every existing review comment on this PR, keep ones authored by us
  # whose body starts with "Fixed in <SHA>: ", emit the in_reply_to_id of
  # each — that's the parent we've already replied to.
  gh api --paginate "/repos/{owner}/{repo}/pulls/${PR}/comments" \
       --jq ".[] | select(.user.login == \"${ME}\") | select(.in_reply_to_id != null) | select(.body | startswith(\"Fixed in ${SHA}\")) | .in_reply_to_id" \
       2>/dev/null | sort -u > "$EXISTING_PARENTS" || true
  ALREADY=$(wc -l < "$EXISTING_PARENTS" | tr -d ' ')
  if (( ALREADY > 0 )); then
    echo "${C_DIM}note: ${ALREADY} parent(s) already have a 'Fixed in ${SHA}' reply from ${ME} — will skip those${C_RESET}"
  fi
else
  echo "${C_YEL}warning: could not detect gh auth user — idempotency check disabled, may double-post${C_RESET}" >&2
fi

# ── Worker: stdout = single ✓ line, stderr carries diagnostic on failure ──
process_one() {
  local cid="$1" msg="$2" log
  # Idempotency check: skip if we've already replied to this parent with
  # the current SHA.
  if [[ -s "$EXISTING_PARENTS" ]] && grep -qxF "$cid" "$EXISTING_PARENTS"; then
    printf "  %s↻%s %s %s(already replied; skipped)%s\n" "$C_DIM" "$C_RESET" "$cid" "$C_DIM" "$C_RESET"
    return 0
  fi
  if log=$("$REPLY_SCRIPT" --comment-id "$cid" --message "$msg" --resolve 2>&1); then
    printf "  %s✓%s %s\n" "$C_GREEN" "$C_RESET" "$cid"
    # Record so a same-run repeat (shouldn't happen but be defensive) is also
    # caught.
    echo "$cid" >> "$EXISTING_PARENTS"
    return 0
  fi
  {
    printf "  %s✗%s %s\n" "$C_RED" "$C_RESET" "$cid"
    printf '%s\n' "$log" | sed 's/^/      /'
  } >&2
  return 1
}

ok=0
fail=0
fail_ids=()

# Sequential dispatch. PARALLEL is currently a documented knob but unused —
# parallel implementation requires bash 4 (declare -A, wait -n -p) which
# macOS default bash 3.2 lacks. For 50 comments × ~1s/call ≈ 1 min, which is
# fine for now; revisit if larger PRs become routine.
if (( PARALLEL > 1 )); then
  echo "${C_YEL}note: --parallel ${PARALLEL} requested but parallel mode is not yet implemented (bash 4+ only); running sequentially${C_RESET}" >&2
fi
while IFS=$'\t' read -r cid msg; do
  if process_one "$cid" "$msg"; then
    ok=$(( ok + 1 ))
  else
    fail=$(( fail + 1 ))
    fail_ids+=("$cid")
  fi
done < "$QUEUE"

if (( fail > 0 )); then
  echo "${C_RED}${fail} of ${TOTAL} failed${C_RESET} — re-run individually:" >&2
  for fid in "${fail_ids[@]}"; do
    echo "  scripts/pr-comment-reply.sh --comment-id $fid --message '...' --resolve" >&2
  done
  exit 1
fi

echo "${C_GREEN}${C_BOLD}✓ all ${TOTAL} thread(s) processed${C_RESET}"
