#!/usr/bin/env bash
# install.sh: non-plugin install. (Preferred for skills + Claude hooks: the plugin; see README.)
#
#   ./install.sh --user                   templates/user/CLAUDE.md → ~/.claude/CLAUDE.md
#   ./install.sh --user --skills          …and skills → ~/.claude/skills/ (only if NOT using the plugin)
#   ./install.sh --project /path/to/repo  AGENTS.md, CLAUDE.md, agent.mk, .claude/{settings.json,hooks,skills}, .husky/, scripts/
#   add --dry-run to preview. Existing files are backed up to <file>.bak.<timestamp>.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; TS="$(date +%Y%m%d%H%M%S)"
DRY=0; USER_CFG=0; SKILLS=0; PROJECT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --user) USER_CFG=1; shift ;;  --skills) SKILLS=1; shift ;;
    --project) PROJECT="${2:?--project needs a path}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 1 ;;
  esac
done
[[ $USER_CFG -eq 0 && -z "$PROJECT" ]] && { sed -n '2,8p' "$0"; exit 1; }

put() { # put <src> <dst>
  if (( DRY )); then echo "would install: $2"; return; fi
  mkdir -p "$(dirname "$2")"
  if [[ -e "$2" ]] && ! cmp -s "$1" "$2"; then cp "$2" "$2.bak.$TS"; echo "backed up: $2"; fi
  cp -p "$1" "$2"; echo "installed: $2"
}
put_tree() { (cd "$1" && find . -type f ! -name '.DS_Store') | while IFS= read -r f; do put "$1/${f#./}" "$2/${f#./}"; done; }

if (( USER_CFG )); then
  put "$HERE/templates/user/CLAUDE.md" "$HOME/.claude/CLAUDE.md"
  (( SKILLS )) && put_tree "$HERE/skills" "$HOME/.claude/skills"
fi

if [[ -n "$PROJECT" ]]; then
  P="$(cd "$PROJECT" && pwd)"
  git -C "$P" rev-parse --git-dir >/dev/null 2>&1 || { echo "✗ $P is not a git repo" >&2; exit 1; }
  put_tree "$HERE/templates/project" "$P"
  put_tree "$HERE/skills" "$P/.claude/skills"
  for h in guard-bash protect-files session-start stop-checkpoint; do put "$HERE/hooks/$h.sh" "$P/.claude/hooks/$h.sh"; done
  if (( ! DRY )); then
    git -C "$P" config core.hooksPath .husky
    for l in .claude/branch-context/ .claude/settings.local.json CLAUDE.local.md .claude/skills/local/ .husky/local/ \
             .agent/pr-reviews/ '.agent/.gh-auth-*' .husky/.bypass-audit.log .husky/.bypass-enabled; do
      grep -qxF "$l" "$P/.gitignore" 2>/dev/null || echo "$l" >> "$P/.gitignore"
    done
    echo "✓ git hooks on (core.hooksPath=.husky). Next: fill <placeholders> in AGENTS.md; run .claude/skills/skill-doctor/scripts/skill-doctor.sh"
  fi
fi
