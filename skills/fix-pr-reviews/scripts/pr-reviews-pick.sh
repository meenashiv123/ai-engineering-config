#!/usr/bin/env bash
# scripts/pr-reviews-pick.sh
# Interactive picker UI for the unresolved PR review comments fetched into
# .agent/pr-reviews/<PR>.json. Renders a colored numbered table, accepts a
# selection grammar, writes <PR>-selected.json that the fix skill consumes.
#
# Selection grammar (anything parseable to "include this row"):
#   all                       — every row in the manifest
#   none / "" / q             — cancel, no selection
#   1                         — single row
#   1,3,5                     — comma list
#   1-5                       — range
#   1-5,8,12-15               — mixed
#   high                      — every high-severity row
#   high,medium               — multi-severity
#   bot:macroscope            — every row from one bot
#   bot:macroscope,1-3        — mixed
#   any combo, comma-separated. Whitespace ignored.
#
# Modes:
#   --pick <spec>     non-interactive: parse <spec> and write the selection.
#                     Used by `make pr-autofix PICK=...`.
#   (no flag, TTY)    interactive: print table + prompt for the spec.
#   (no flag, non-TTY) print table + bail with instructions.
#
# Output:
#   .agent/pr-reviews/<PR>-selected.json — the manifest filtered to chosen rows,
#   in the same shape as the fetcher's manifest (fix skill reads either file).

set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

PR=""
PICK_SPEC=""
need_value() { [[ -n "${2:-}" ]] || { echo "✗ $1 requires a value" >&2; exit 2; }; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pr)      need_value "$1" "${2:-}"; PR="$2"; shift 2 ;;
    --pick)    need_value "$1" "${2:-}"; PICK_SPEC="$2"; shift 2 ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *)         echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

# ANSI
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RED=$'\e[31m'; C_GREEN=$'\e[32m'; C_YEL=$'\e[33m'; C_BLU=$'\e[34m'
  C_CYAN=$'\e[36m'; C_DIM=$'\e[2m'; C_BOLD=$'\e[1m'; C_RESET=$'\e[0m'
else
  C_RED=''; C_GREEN=''; C_YEL=''; C_BLU=''; C_CYAN=''; C_DIM=''; C_BOLD=''; C_RESET=''
fi

# Auto-detect PR if not given
if [[ -z "$PR" ]]; then
  PR=$(gh pr view --json number --jq '.number' 2>/dev/null || true)
fi
[[ -z "$PR" ]] && { echo "✗ no PR. Pass --pr <N>." >&2; exit 1; }

MANIFEST="${REPO_ROOT}/.agent/pr-reviews/${PR}.json"
[[ -f "$MANIFEST" ]] || { echo "✗ no manifest: $MANIFEST. Run: make pr-reviews-fetch" >&2; exit 1; }

OUT="${REPO_ROOT}/.agent/pr-reviews/${PR}-selected.json"

# ── Print the numbered table ──────────────────────────────────────────────
print_table() {
  python3 - "$MANIFEST" "$C_RED" "$C_YEL" "$C_BLU" "$C_DIM" "$C_BOLD" "$C_RESET" "$C_CYAN" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
RED, YEL, BLU, DIM, BOLD, RESET, CYAN = sys.argv[2:9]
def color(sev):
    return {
      "critical": RED, "blocker": RED, "high": RED,
      "major": YEL, "medium": YEL,
      "low": BLU, "minor": BLU, "info": DIM,
    }.get(sev, "")

cs = m["comments"]
n = len(cs)
print(f"{BOLD}PR #{m['pr_number']}{RESET}  branch={m['branch']}  unresolved={n}  "
      f"fetched={m['fetched_at']}")
print(f"{DIM}severity counts:{RESET} " +
      ", ".join(f"{color(k)}{k}={v}{RESET}" for k,v in m['summary'].items()))
print()
print(f"{DIM}{'#':>3}  {'sev':<8}  {'bot':<13}  {'file:line':<70}  {'title (first 70)'}{RESET}")
print(f"{DIM}{'─'*3}  {'─'*8}  {'─'*13}  {'─'*70}  {'─'*70}{RESET}")
for i, c in enumerate(cs, 1):
    sev = f"{color(c['severity'])}{c['severity']:<8}{RESET}"
    bot = f"{c['bot']:<13}"
    loc = (c['file'] + ':' + str(c['line'])) if c['file'] else '(top-level)'
    if len(loc) > 70: loc = '…' + loc[-69:]
    title = c['title'][:70].replace('\n', ' ')
    print(f"  {i:>3}  {sev}  {DIM}{bot}{RESET}  {loc:<70}  {title}")
print()
print(f"{DIM}select with: 'all' / '1-5,8,12-15' / 'high' / 'high,medium' / 'bot:macroscope' / 'none'{RESET}")
PY
}

# ── Parse a selection spec into a sorted unique row-index list ────────────
parse_selection() {
  local spec="$1"
  python3 - "$MANIFEST" "$spec" <<'PY'
import json, sys, re
m = json.load(open(sys.argv[1]))
spec = sys.argv[2].strip().lower()
cs = m["comments"]
n = len(cs)

if spec in ("", "none", "q", "quit", "cancel"):
    print("CANCEL"); sys.exit(0)
if spec == "all":
    print(",".join(str(i+1) for i in range(n))); sys.exit(0)

picked = set()
parts = [p.strip() for p in spec.split(",") if p.strip()]

def add_range(a, b):
    if a > b:
        print(f"WARN reversed range '{a}-{b}' — interpreting as '{b}-{a}'", file=sys.stderr)
        a, b = b, a
    a, b = max(1, a), min(n, b)
    for i in range(a, b+1): picked.add(i)

bot_keys = {(c["bot"] or "").lower() for c in cs}
sev_keys = {(c["severity"] or "").lower() for c in cs}

# `none` anywhere in the list = cancel the whole selection.
if any(p in ("none", "q", "quit", "cancel") for p in parts):
    print("CANCEL"); sys.exit(0)

for p in parts:
    if p == "all":
        for i in range(1, n+1): picked.add(i)
    elif re.fullmatch(r"\d+", p):
        i = int(p)
        if 1 <= i <= n: picked.add(i)
        else: print(f"WARN out-of-range: {p} (max={n})", file=sys.stderr)
    elif re.fullmatch(r"\d+-\d+", p):
        a, b = (int(x) for x in p.split("-"))
        add_range(a, b)
    elif p in sev_keys:
        for i, c in enumerate(cs, 1):
            if (c["severity"] or "").lower() == p: picked.add(i)
    elif p.startswith("bot:") and p[4:] in bot_keys:
        b = p[4:]
        for i, c in enumerate(cs, 1):
            if (c["bot"] or "").lower() == b: picked.add(i)
    elif p in bot_keys:
        # Bare bot name (without the "bot:" prefix) — still accept
        for i, c in enumerate(cs, 1):
            if (c["bot"] or "").lower() == p: picked.add(i)
    else:
        print(f"WARN unrecognised token: {p!r} "
              f"(known severities={sorted(sev_keys)}, "
              f"bots={sorted(bot_keys)}, plus 'all'/'none'/numbers/ranges)",
              file=sys.stderr)

if not picked:
    print("CANCEL"); sys.exit(0)
print(",".join(str(i) for i in sorted(picked)))
PY
}

# ── Write the filtered manifest ───────────────────────────────────────────
write_selection() {
  local idx_list="$1"
  python3 - "$MANIFEST" "$OUT" "$idx_list" <<'PY'
import json, sys, datetime
m = json.load(open(sys.argv[1]))
out = sys.argv[2]
indices = {int(x) for x in sys.argv[3].split(",") if x}
sel = [c for i, c in enumerate(m["comments"], 1) if i in indices]
summary = {}
for c in sel:
    summary[c["severity"]] = summary.get(c["severity"], 0) + 1
out_doc = {
  "schema": 1,
  "kind": "selection",
  "pr_number": m["pr_number"],
  "repo": m.get("repo"),
  "branch": m["branch"],
  "selected_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
  "selected_count": len(sel),
  "total_unresolved": len(m["comments"]),
  "summary": summary,
  "comments": sel,
}
import os as _os
tmp = "{}.tmp.{}".format(out, _os.getpid())
try:
    with open(tmp, "w") as f:
        json.dump(out_doc, f, indent=2)
    _os.replace(tmp, out)
finally:
    if _os.path.exists(tmp):
        try: _os.unlink(tmp)
        except OSError: pass
PY
}

# ── Render the table ──────────────────────────────────────────────────────
print_table

# ── Decide where to get the spec ──────────────────────────────────────────
if [[ -z "$PICK_SPEC" ]]; then
  if [[ -t 0 ]]; then
    # Interactive
    read -r -p "${C_BOLD}Pick comments to fix:${C_RESET} " PICK_SPEC </dev/tty || PICK_SPEC=""
  else
    # Non-interactive (CI / agent piped). Print instructions and bail.
    cat <<EOF >&2

  ${C_YEL}No --pick spec given and stdin isn't a TTY.${C_RESET}
  Re-run with one of:
    ${C_BOLD}make pr-autofix PICK=high${C_RESET}
    ${C_BOLD}make pr-pick PICK="1-5,12,high"${C_RESET}
    ${C_BOLD}scripts/pr-reviews-pick.sh --pick "all"${C_RESET}

EOF
    exit 2
  fi
fi

# ── Resolve to indices ────────────────────────────────────────────────────
RESOLVED=$(parse_selection "$PICK_SPEC")
if [[ "$RESOLVED" == "CANCEL" ]]; then
  echo "${C_DIM}cancelled — no selection written.${C_RESET}"
  rm -f "$OUT"
  exit 0
fi

write_selection "$RESOLVED"
SEL_COUNT=$(jq -r '.selected_count' "$OUT")
echo
echo "${C_GREEN}${C_BOLD}✓ selected ${SEL_COUNT} comment(s)${C_RESET} → ${OUT}"
echo "${C_DIM}severity:$(jq -r '.summary | to_entries | map("\(.key)=\(.value)") | join(", ")' "$OUT")${C_RESET}"
