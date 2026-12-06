#!/usr/bin/env bash
# scripts/branch-context.sh — branch-scoped persistent context store.
#
# Storage: .claude/branch-context/<sanitized-branch>/
#   summary.md       rolling, agent-curated TL;DR
#   decisions.md     append-only key decisions
#   todos.md         open work items
#   files.txt        files touched (deduped)
#   prompts.jsonl    last N turns (oldest folded into summary on compact)
#   meta.yaml        branch · started_at · last_updated · turn_count
#
# Sub-commands:
#   load            print full context for current branch (summary + decisions + todos + last 5 turns)
#   status          one-line meta
#   save --turn --user-msg "…" --action "…" [--files "a,b,c"] [--decision "…"]
#                   record a meaningful turn (--turn is a marker; content goes
#                   into --user-msg / --action — the description is NOT a value
#                   to --turn). On the first save with a non-empty --action,
#                   summary.md is auto-seeded so it's no longer the placeholder.
#   summary "<text>"          replace summary.md with the given curated TL;DR.
#   summary --append "<text>" append a dated paragraph to summary.md.
#   summary --auto            derive a summary from last 5 commits + open todos
#                              (useful right after a `git checkout` to a branch
#                              with no curated summary yet).
#   todo {add|done|list}
#   decide "…"      pin a key decision
#   files add <path…>
#   compact         fold oldest 50 prompts into summary
#   list            list every branch with stored context
#   prune           remove contexts whose branch no longer exists locally
#   show <branch>   print one branch's summary
#   path [branch]   print the storage path
#
# Configuration (env, optional):
#   AGENT_CTX_MAX_PROMPTS  (default 200) — cap before compact triggers
#   AGENT_CTX_ROOT         (default $REPO_ROOT/.claude/branch-context)

set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
CTX_ROOT="${AGENT_CTX_ROOT:-$REPO_ROOT/.claude/branch-context}"
MAX_PROMPTS="${AGENT_CTX_MAX_PROMPTS:-200}"
COMPACT_BATCH=50

mkdir -p "$CTX_ROOT"
# Self-ignoring store: memory never shows up in `git status` or a commit, even in repos
# whose .gitignore doesn't list it (e.g. plugin-only installs).
[[ -f "$CTX_ROOT/.gitignore" ]] || printf '*\n' > "$CTX_ROOT/.gitignore"

# ── helpers ────────────────────────────────────────────────────────────────

_sanitize() {
  # Map a branch name to a filesystem-safe directory name.
  # Reject path-traversal components ('.', '..', or anything starting/ending
  # with '..') — git itself rejects these as branch names, but the show/path
  # subcommands accept arbitrary user input, and `_branch_dir ..` would
  # resolve to "$CTX_ROOT/.." which lets the caller read or write outside
  # the context store.
  local raw="$1" safe
  safe=$(echo "$raw" | sed 's|[^A-Za-z0-9._-]|_|g')
  case "$safe" in
    ""|.|*..*)
      echo "branch-context: invalid branch name '$raw'" >&2
      return 1
      ;;
  esac
  echo "$safe"
}

_current_branch() {
  git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "DETACHED-$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
}

_branch_dir() {
  local b="${1:-$(_current_branch)}"
  local s
  s=$(_sanitize "$b") || return 1   # propagate path-traversal rejection
  echo "$CTX_ROOT/$s"
}

_iso_now() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

_ensure_dir() {
  local d="$1"
  mkdir -p "$d"
  if [[ ! -f "$d/meta.yaml" ]]; then
    cat > "$d/meta.yaml" <<EOF
branch: ${2:-$(_current_branch)}
started_at: $(_iso_now)
last_updated: $(_iso_now)
turn_count: 0
EOF
    : > "$d/prompts.jsonl"
    : > "$d/files.txt"
    cat > "$d/summary.md" <<'EOF'
# Branch summary

_(empty — agent will populate)_
EOF
    cat > "$d/decisions.md" <<'EOF'
# Decisions
EOF
    cat > "$d/todos.md" <<'EOF'
# Todos
EOF
  fi
}

_meta_set() {
  # _meta_set <dir> <key> <value>
  local d="$1" k="$2" v="$3"
  local f="$d/meta.yaml"
  if grep -q "^${k}:" "$f"; then
    # Pass V via env, not -v, so awk doesn't interpret backslash escapes
    # inside the value (a branch name containing `\n` etc. would otherwise
    # be corrupted). ENVIRON[] reads the raw bytes.
    K="$k" V="$v" awk 'BEGIN{FS=":"; OFS=":"; k=ENVIRON["K"]; v=ENVIRON["V"]} $1==k{print k": "v; next} {print}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  else
    echo "${k}: ${v}" >> "$f"
  fi
}

_meta_get() {
  local d="$1" k="$2"
  # Match the key column on first ": " only; print everything after the
  # separator so values containing ": " (e.g. branch name `fix: thing`) are
  # preserved instead of truncated.
  awk -v K="$k" '
    {
      i = index($0, ": ")
      if (i > 0 && substr($0, 1, i-1) == K) {
        print substr($0, i+2)
        exit
      }
    }' "$d/meta.yaml" 2>/dev/null
}

_inc_turn() {
  local d="$1"
  local n; n=$(_meta_get "$d" turn_count); n=${n:-0}
  _meta_set "$d" turn_count "$((n + 1))"
  _meta_set "$d" last_updated "$(_iso_now)"
}

# ── sub-commands ───────────────────────────────────────────────────────────

cmd_load() {
  local d; d=$(_branch_dir)
  if [[ ! -d "$d" || ! -f "$d/meta.yaml" ]]; then
    echo "(no prior context for branch $(_current_branch))"
    return 0
  fi
  echo "── meta ──"
  cat "$d/meta.yaml"
  echo
  echo "── summary.md ──"
  cat "$d/summary.md"
  echo
  echo "── decisions.md ──"
  cat "$d/decisions.md"
  echo
  echo "── todos.md ──"
  cat "$d/todos.md"
  echo
  echo "── recent turns (last 5) ──"
  if [[ -s "$d/prompts.jsonl" ]]; then
    tail -n 5 "$d/prompts.jsonl"
  else
    echo "(none)"
  fi
}

cmd_status() {
  local d; d=$(_branch_dir)
  if [[ ! -d "$d" ]]; then
    echo "branch=$(_current_branch) status=fresh turns=0"; return 0
  fi
  printf "branch=%s turns=%s started=%s last_update=%s\n" \
    "$(_meta_get "$d" branch)" \
    "$(_meta_get "$d" turn_count)" \
    "$(_meta_get "$d" started_at)" \
    "$(_meta_get "$d" last_updated)"
}

cmd_save() {
  # save --turn --user-msg "..." [--action "..."] [--files "a,b,c"] [--decision "..."]
  # `--turn` is a no-arg marker that signals "this is a turn-save"; the message
  # itself is carried by --user-msg, the action by --action, etc. Tests rely on
  # this shape (tests/branch-context/test_save_load.sh).
  local user_msg="" action="" files="" decision=""
  shift || true   # drop "save"
  while (( $# )); do
    case "$1" in
      --turn) ;;                                      # no-arg marker; ignore
      --user-msg)  user_msg="$2"; shift ;;
      --action)    action="$2";   shift ;;
      --files)     files="$2";    shift ;;
      --decision)  decision="$2"; shift ;;
      *) echo "save: unknown flag $1" >&2; return 2 ;;
    esac
    shift
  done

  local d; d=$(_branch_dir)
  _ensure_dir "$d"

  # Truncate user_msg
  local truncated="${user_msg:0:200}"
  local ts; ts=$(_iso_now)
  # Escape for JSON. Timestamp passed via argv too — interpolating it into
  # the Python source breaks if a future _iso_now ever yields a single quote.
  python3 -c "
import json, sys
print(json.dumps({
  'ts':       sys.argv[1],
  'user_msg': sys.argv[2],
  'action':   sys.argv[3],
}))
" "$ts" "$truncated" "$action" >> "$d/prompts.jsonl"

  # Files
  if [[ -n "$files" ]]; then
    IFS=',' read -ra arr <<< "$files"
    for f in "${arr[@]}"; do
      f="${f// /}"
      [[ -z "$f" ]] && continue
      grep -qxF "$f" "$d/files.txt" || echo "$f" >> "$d/files.txt"
    done
  fi

  # Decision
  if [[ -n "$decision" ]]; then
    echo "- [$(_iso_now)] $decision" >> "$d/decisions.md"
  fi

  # Auto-seed summary.md on first meaningful save. summary.md is meant to be a
  # rolling, agent-curated TL;DR but `compact` only writes to it after 200+
  # turns. Without this seed, summary.md stays as the placeholder text for
  # weeks, leaving the `load` view feeling thin. Seed once with the first
  # non-empty action; subsequent agent calls to `cmd_summary` overwrite it.
  if [[ -n "$action" && -f "$d/summary.md" ]]; then
    if grep -q '^_(empty — agent will populate)_$' "$d/summary.md"; then
      cat > "$d/summary.md" <<EOF
# Branch summary

_Auto-seeded $(date -u +%FT%TZ) from first save. The agent should replace this
with a curated TL;DR via:_ \`bash scripts/branch-context.sh summary "<text>"\`

**Initial action:** ${action}
EOF
    fi
  fi

  _inc_turn "$d"

  # Auto-compact
  local count; count=$(wc -l < "$d/prompts.jsonl" | tr -d ' ')
  if (( count > MAX_PROMPTS )); then
    cmd_compact >/dev/null
  fi

  echo "✓ branch-context: saved (turn=$(_meta_get "$d" turn_count))"
}

cmd_todo() {
  shift   # drop "todo"
  local action="${1:-list}"; shift || true
  local d; d=$(_branch_dir)
  _ensure_dir "$d"
  case "$action" in
    add)
      local text="$*"
      [[ -z "$text" ]] && { echo "todo add: text required"; return 2; }
      echo "- [ ] $text" >> "$d/todos.md"
      _inc_turn "$d"
      echo "✓ todo added"
      ;;
    done)
      local prefix="$*"
      [[ -z "$prefix" ]] && { echo "todo done: prefix required"; return 2; }
      # Use python for in-place safe edit. Exit 0 on hit, 1 on miss so we
      # only bump turn_count when something actually changed.
      if python3 - "$d/todos.md" "$prefix" <<'PY'
import sys, re
path, prefix = sys.argv[1], sys.argv[2]
out = []
hit = False
with open(path) as f:
    for line in f:
        if not hit and re.match(r'^- \[ \] ' + re.escape(prefix), line.rstrip()):
            out.append('- [x] ' + line[6:])
            hit = True
        else:
            out.append(line)
with open(path, 'w') as f: f.writelines(out)
print('  ' + ('✓' if hit else '✗ no matching open todo'))
sys.exit(0 if hit else 1)
PY
      then
        _inc_turn "$d"
      fi
      ;;
    list|"")
      cat "$d/todos.md"
      ;;
    *) echo "todo: unknown sub-action $action"; return 2 ;;
  esac
}

cmd_decide() {
  shift   # drop "decide"
  local text="$*"
  [[ -z "$text" ]] && { echo "decide: text required"; return 2; }
  local d; d=$(_branch_dir); _ensure_dir "$d"
  echo "- [$(_iso_now)] $text" >> "$d/decisions.md"
  _inc_turn "$d"
  echo "✓ decision recorded"
}

cmd_files() {
  shift; local action="${1:-list}"; shift || true
  local d; d=$(_branch_dir); _ensure_dir "$d"
  case "$action" in
    add)
      for f in "$@"; do
        grep -qxF "$f" "$d/files.txt" || echo "$f" >> "$d/files.txt"
      done
      _inc_turn "$d"
      ;;
    list|"") cat "$d/files.txt" ;;
    *) echo "files: unknown sub-action $action"; return 2 ;;
  esac
}

cmd_compact() {
  local d; d=$(_branch_dir)
  [[ -d "$d" ]] || { echo "compact: no context dir"; return 0; }
  local count; count=$(wc -l < "$d/prompts.jsonl" 2>/dev/null | tr -d ' ')
  count=${count:-0}
  (( count <= COMPACT_BATCH )) && { echo "compact: only $count entries — nothing to fold"; return 0; }

  # Take the oldest COMPACT_BATCH entries, summarize naively, append to summary.md
  local fold; fold=$(head -n "$COMPACT_BATCH" "$d/prompts.jsonl")
  # Build the rolled paragraph: "Folded N earlier turns: <action1>; <action2>; …"
  local actions; actions=$(echo "$fold" \
    | python3 -c "
import json,sys
acts=[]
for line in sys.stdin:
  try: o=json.loads(line)
  except: continue
  a=(o.get('action') or '').strip()
  if a: acts.append(a)
# Dedup but keep order
seen=set(); out=[]
for a in acts:
  if a in seen: continue
  seen.add(a); out.append(a)
print('; '.join(out[:30]))")

  {
    echo
    echo "## Folded $(date -u +%FT%TZ) — earlier $COMPACT_BATCH turns"
    echo "$actions"
  } >> "$d/summary.md"

  # Drop folded entries
  tail -n "+$((COMPACT_BATCH+1))" "$d/prompts.jsonl" > "$d/prompts.jsonl.tmp"
  mv "$d/prompts.jsonl.tmp" "$d/prompts.jsonl"
  _meta_set "$d" last_updated "$(_iso_now)"
  echo "✓ compact: folded $COMPACT_BATCH entries into summary.md"
}

cmd_list() {
  if [[ ! -d "$CTX_ROOT" ]]; then echo "(no contexts)"; return 0; fi
  printf "%-40s %6s %22s %22s\n" BRANCH TURNS STARTED LAST_UPDATE
  for d in "$CTX_ROOT"/*/; do
    [[ -f "$d/meta.yaml" ]] || continue
    printf "%-40s %6s %22s %22s\n" \
      "$(_meta_get "$d" branch)" \
      "$(_meta_get "$d" turn_count)" \
      "$(_meta_get "$d" started_at)" \
      "$(_meta_get "$d" last_updated)"
  done
}

cmd_prune() {
  if [[ ! -d "$CTX_ROOT" ]]; then echo "(nothing to prune)"; return 0; fi
  local removed=0
  for d in "$CTX_ROOT"/*/; do
    [[ -f "$d/meta.yaml" ]] || continue
    local b; b=$(_meta_get "$d" branch)
    if ! git rev-parse --verify --quiet "refs/heads/$b" >/dev/null 2>&1; then
      rm -rf "$d"
      echo "  - removed: $b"
      removed=$((removed+1))
    fi
  done
  echo "✓ pruned: $removed branch context(s)"
}

cmd_show() {
  shift
  local b="${1:-$(_current_branch)}"
  # Split the declaration so _sanitize's exit code isn't masked by `local`.
  # When _sanitize rejects path-traversal (e.g. `..`), it returns 1 and
  # prints nothing — the previous form would silently set d="$CTX_ROOT/"
  # and then the `[[ -d ... ]]` on $CTX_ROOT/ would PASS, bypassing the
  # path-traversal guard.
  local sanitized
  sanitized=$(_sanitize "$b") || { echo "(invalid branch name '$b')" >&2; return 1; }
  local d="$CTX_ROOT/$sanitized"
  [[ -d "$d" ]] || { echo "(no context for $b)"; return 0; }
  cat "$d/summary.md"
}

cmd_path() {
  shift
  # Don't wrap _branch_dir in command-substitution `echo`: bash discards the
  # subshell's non-zero exit, so a path-traversal rejection there silently
  # produced an empty stdout + exit 0. Assign + check explicitly so the
  # caller actually sees the failure.
  local d
  d=$(_branch_dir "${1:-}") || return 1
  echo "$d"
}

cmd_summary() {
  # summary "<text>"        — replace the curated TL;DR with <text>.
  # summary --append "<>"   — append a paragraph instead of replacing.
  # summary --auto          — derive a 1-line summary from last 5 commits + open
  #                            todos; useful right after a `git checkout`.
  shift   # drop "summary"
  local mode="replace" text=""
  if [[ "${1:-}" == "--append" ]]; then mode="append"; shift; fi
  if [[ "${1:-}" == "--auto" ]]; then
    mode="auto"
    shift
  else
    text="${1:-}"
  fi

  local d; d=$(_branch_dir)
  _ensure_dir "$d"
  local ts; ts=$(_iso_now)

  case "$mode" in
    replace)
      [[ -n "$text" ]] || { echo "summary: missing text. Usage: summary \"<text>\" | --append \"<text>\" | --auto" >&2; return 2; }
      cat > "$d/summary.md" <<EOF
# Branch summary

_Last curated $ts._

${text}
EOF
      echo "✓ summary: replaced ($(printf '%s' "$text" | wc -w | tr -d ' ') words)"
      ;;
    append)
      [[ -n "$text" ]] || { echo "summary --append: missing text" >&2; return 2; }
      # If the file is still placeholder, replace instead of appending dross.
      if grep -q '^_(empty — agent will populate)_$' "$d/summary.md" 2>/dev/null; then
        cat > "$d/summary.md" <<EOF
# Branch summary

_Last curated $ts._

${text}
EOF
      else
        printf '\n_Update %s:_ %s\n' "$ts" "$text" >> "$d/summary.md"
      fi
      echo "✓ summary: appended"
      ;;
    auto)
      # Best-effort auto-summary from git: last 5 commit subjects + open todos.
      local commits todos branch
      branch=$(_current_branch)
      commits=$(git log -5 --pretty=format:'  - [%h] %s' "$branch" 2>/dev/null || echo "  (no commits found)")
      if [[ -f "$d/todos.md" ]]; then
        todos=$(grep -E '^- \[ \]' "$d/todos.md" 2>/dev/null | head -5 || true)
      fi
      todos="${todos:-  (none)}"
      cat > "$d/summary.md" <<EOF
# Branch summary

_Auto-curated $ts from git history (replace with hand-curated text via \`branch-context.sh summary "<text>"\`)._

**Branch:** \`$branch\`

**Recent commits:**
${commits}

**Open todos:**
${todos}
EOF
      echo "✓ summary: auto-derived from last 5 commits + open todos"
      ;;
  esac
  _meta_set "$d" last_updated "$ts"
}

# ── dispatch ──────────────────────────────────────────────────────────────

case "${1:-load}" in
  load)    cmd_load ;;
  status)  cmd_status ;;
  save)    cmd_save "$@" ;;
  summary) cmd_summary "$@" ;;
  todo)    cmd_todo "$@" ;;
  decide)  cmd_decide "$@" ;;
  files)   cmd_files "$@" ;;
  compact) cmd_compact ;;
  list)    cmd_list ;;
  prune)   cmd_prune ;;
  show)    cmd_show "$@" ;;
  path)    cmd_path "$@" ;;
  -h|--help|help)
    sed -n '1,28p' "$0" | sed 's/^# *//;s/^!//'
    ;;
  *) echo "branch-context: unknown command '$1'. Try: load|status|save|todo|decide|files|compact|list|prune|show|path" >&2; exit 2 ;;
esac
