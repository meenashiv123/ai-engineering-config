#!/usr/bin/env bash
# validate.sh: everything CI checks. Run before every push.
set -uo pipefail
cd "$(dirname "$0")/.."
rc=0; step() { echo "▶ $1"; }

step "JSON manifests";  for f in .claude-plugin/*.json hooks/hooks.json templates/project/.claude/settings.json; do python3 -m json.tool "$f" >/dev/null || { echo "✗ $f"; rc=1; }; done
step "shell syntax";    while IFS= read -r f; do bash -n "$f" || rc=1; done < <(find . -name '*.sh' -not -path './.git/*'; ls templates/project/.husky/*)
step "executable bits"; while IFS= read -r f; do [[ -x "$f" ]] || { echo "✗ not executable: $f"; rc=1; }; done < <(find hooks skills tools templates -name '*.sh' -o -path '*/.husky/*' -type f)
step "skills";          skills/skill-doctor/scripts/skill-doctor.sh skills || rc=1
step "hooks";           tools/test-hooks.sh || rc=1
step "token budget";    python3 tools/token-budget.py --budget "${TOKEN_BUDGET:-4000}" | tail -1 || rc=1
step "no placeholders in templates"; if grep -rnE '<[a-z][a-z0-9 ./_,-]*>' templates --include='*.md' | grep -v '<!--'; then echo "✗ fill or remove the placeholders above"; rc=1; fi
step "secrets";         if grep -rnIE 'AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{36}|xox[baprs]-[A-Za-z0-9-]{10}|sk-(live|proj|ant)-[A-Za-z0-9]{16}' --exclude-dir=.git . ; then rc=1; fi
(( rc == 0 )) && echo "✓ all checks passed" || echo "✗ validation failed"
exit $rc
