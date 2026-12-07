#!/usr/bin/env bash
# skill-doctor.sh - validate skills for correctness AND token cost.
#
# Usage: skill-doctor.sh [skills-dir]     (default: .claude/skills, else skills/)
#
# Errors (exit 1):
#   - SKILL.md missing, or frontmatter lacks name/description
#   - name not [a-z0-9-]{1,64}, or contains "claude"/"anthropic"
#   - description > 1024 chars (hard limit)  · body > 500 lines (hard limit)
#   - scripts/*.sh not executable
#   - reference nested deeper than skills/<name>/references/<file>.md
# Warnings (token budget; tune with env):
#   - description > ${SKILL_DESC_MAX:-300} chars   (paid on EVERY turn)
#   - body > ${SKILL_BODY_MAX:-120} lines         (paid every time the skill loads)
#   - reference > 100 lines without a "## Contents" table
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT"
DIR="${1:-}"
[[ -z "$DIR" ]] && { [[ -d .claude/skills ]] && DIR=.claude/skills || DIR=skills; }
[[ -d "$DIR" ]] || { echo "✗ no skills dir: $DIR" >&2; exit 1; }
DESC_MAX="${SKILL_DESC_MAX:-300}"; BODY_MAX="${SKILL_BODY_MAX:-120}"
errors=0; warns=0
err()  { echo "✗ [$1] $2" >&2; errors=$((errors+1)); }
warn() { echo "⚠ [$1] $2" >&2; warns=$((warns+1)); }

for d in "$DIR"/*/; do
  s="$(basename "$d")"; md="$d/SKILL.md"
  [[ "$s" == local || "$s" == _* ]] && continue
  [[ -f "$md" ]] || { err "$s" "SKILL.md missing"; continue; }
  fm=$(awk '/^---$/{c++; next} c==1' "$md")
  name=$(sed -n 's/^name:[[:space:]]*//p' <<<"$fm" | head -1)
  desc=$(sed -n 's/^description:[[:space:]]*//p' <<<"$fm" | head -1)
  [[ -z "$desc" ]] && err "$s" "missing description"
  if [[ -n "$name" ]]; then
    [[ "$name" =~ ^[a-z0-9-]{1,64}$ ]] || err "$s" "name must be [a-z0-9-]{1,64}: $name"
    [[ "$name" =~ claude|anthropic ]] && err "$s" "name may not contain claude/anthropic"
  fi
  (( ${#desc} > 1024 )) && err "$s" "description ${#desc} chars > 1024"
  (( ${#desc} > DESC_MAX )) && warn "$s" "description ${#desc} chars > $DESC_MAX (always-loaded tokens)"
  body=$(awk '/^---$/{c++; next} c>=2' "$md" | wc -l | tr -d ' ')
  (( body > 500 )) && err "$s" "body $body lines > 500"
  (( body > BODY_MAX )) && warn "$s" "body $body lines > $BODY_MAX: move detail to references/"
  while IFS= read -r f; do [[ -x "$f" ]] || err "$s" "not executable: $f"; done < <(find "$d" -path '*/scripts/*' -name '*.sh')
  while IFS= read -r f; do err "$s" "reference nested too deep: $f"; done < <(find "$d/references" -mindepth 2 -type f 2>/dev/null)
  while IFS= read -r f; do
    (( $(wc -l <"$f") > 100 )) && ! grep -q '^## Contents' "$f" && warn "$s" "$(basename "$f") > 100 lines, add '## Contents'"
  done < <(find "$d/references" -name '*.md' 2>/dev/null)
  [[ -x "$d/validate.sh" ]] && { ( cd "$d" && ./validate.sh ) || err "$s" "validate.sh failed"; }
done

echo "skill-doctor: $errors error(s), $warns warning(s) in $DIR"
(( errors == 0 ))
