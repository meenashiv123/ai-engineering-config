#!/usr/bin/env python3
"""token-budget.py: estimate the context cost of this config, by load tier.

Tiers (how Claude Code loads things):
  every-turn   skill name + description (unless disable-model-invocation),
               user CLAUDE.md, project AGENTS.md + CLAUDE.md
  on-invoke    SKILL.md body, loaded when the skill is used
  on-demand    references/*.md, loaded only if the body links and the model opens it
  executed     scripts/hooks: run, never read, so zero context cost

Estimate: ~4 chars per token (good enough for budgeting; real counts vary ±15%).

Usage: tools/token-budget.py [--md] [--budget N]   (exit 1 if every-turn > N, default 2500)
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
tok = lambda s: round(len(s) / 4)
md = "--md" in sys.argv
budget = int(sys.argv[sys.argv.index("--budget") + 1]) if "--budget" in sys.argv else 2500

rows, every = [], 0
for skill in sorted((ROOT / "skills").glob("*/SKILL.md")):
    text = skill.read_text()
    fm, body = text.split("---", 2)[1], text.split("---", 2)[2]
    name = re.search(r"^name:\s*(.*)$", fm, re.M).group(1)
    desc = re.search(r"^description:\s*(.*)$", fm, re.M).group(1)
    user_only = "disable-model-invocation: true" in fm
    d = 0 if user_only else tok(name + desc)
    refs = sum(tok(p.read_text()) for p in skill.parent.glob("references/*.md"))
    every += d
    rows.append((name, d, tok(body), refs, "user-only" if user_only else ""))

always_files = ["templates/user/CLAUDE.md", "templates/project/AGENTS.md", "templates/project/CLAUDE.md"]
file_rows = [(f, tok((ROOT / f).read_text())) for f in always_files]
every_total = every + sum(t for _, t in file_rows)

if md:
    print("| Skill | every-turn | on-invoke | on-demand refs | note |\n|---|--:|--:|--:|---|")
    for r in rows: print(f"| `{r[0]}` | {r[1]} | {r[2]} | {r[3]} | {r[4]} |")
    print(f"| **skills total** | **{every}** | {sum(r[2] for r in rows)} | {sum(r[3] for r in rows)} | |\n")
    print("| Always-loaded file | tokens |\n|---|--:|")
    for f, t in file_rows: print(f"| `{f}` | {t} |")
    print(f"| **every-turn total** | **{every_total}** |")
else:
    print(f"{'skill':22} {'every-turn':>10} {'on-invoke':>10} {'refs':>6}")
    for r in rows: print(f"{r[0]:22} {r[1]:>10} {r[2]:>10} {r[3]:>6} {r[4]}")
    for f, t in file_rows: print(f"{f:44} {t:>6}")
    print(f"every-turn total ≈ {every_total} tokens (budget {budget})")
sys.exit(0 if every_total <= budget else 1)
