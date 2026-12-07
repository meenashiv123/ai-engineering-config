#!/usr/bin/env bash
# .claude/hooks/guard-bash.sh - PreToolUse hook for the Bash tool.
#
# Deterministic guardrail: CLAUDE.md *asks* the agent not to do these things;
# this hook *guarantees* it. Exit code 2 blocks the call and feeds stderr back
# to the agent so it can choose a safer path.
#
# Test:  echo '{"tool_input":{"command":"git push -f"}}' | .claude/hooks/guard-bash.sh; echo $?
set -uo pipefail

input="$(cat)"
cmd="$(printf '%s' "$input" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("tool_input",{}).get("command",""))' 2>/dev/null || true)"
[[ -z "$cmd" ]] && exit 0

block() { echo "BLOCKED by guard-bash: $1" >&2; echo "Command: $cmd" >&2; exit 2; }

# Patterns live in variables: bash [[ =~ ]] needs that for |, ;, & and ( ).
re_force='git[[:space:]]+push([[:space:]].*)?[[:space:]](--force|-f)([[:space:]]|$)'
re_lease='--force-with-lease'
re_main='git[[:space:]]+push([[:space:]]+[^[:space:]]+)*[[:space:]]+(origin[[:space:]]+)?(HEAD:)?(main|master)([[:space:]]|$)'
re_reset='git[[:space:]]+reset([[:space:]].*)?[[:space:]]--hard'
re_clean='git[[:space:]]+clean[[:space:]]+-[a-zA-Z]*f'
re_noverify='(^|[[:space:]])--no-verify([[:space:]]|$)'
re_rmroot='rm[[:space:]]+(-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)([[:space:]]+-[a-zA-Z]+)*[[:space:]]+(/|~|\$HOME|\.\.)(/|[[:space:]]|$)'
re_pipesh='(curl|wget)[^|]*\|[[:space:]]*(sudo[[:space:]]+)?(ba|z)?sh([[:space:]]|$)'
re_envdump='(^|[;&|][[:space:]]*)(env|printenv)[[:space:]]*($|\|)'
re_catsecret='(cat|less|more|head|tail|bat)[[:space:]]+([^[:space:]]*/)?(\.env(\.[a-z]+)?|id_rsa[^[:space:]]*|id_ed25519[^[:space:]]*|[^[:space:]]*\.pem|credentials(\.json)?)([[:space:]]|$)'

if [[ "$cmd" =~ $re_force && ! "$cmd" =~ $re_lease ]]; then
  block "force push. Use --force-with-lease, and only on your own feature branch."
fi
[[ "$cmd" =~ $re_main ]]     && block "direct push to main/master. Open a PR."
[[ "$cmd" =~ $re_reset ]]    && block "git reset --hard discards work. Stash or branch first."
[[ "$cmd" =~ $re_clean ]]    && block "git clean -f deletes untracked files irreversibly."
[[ "$cmd" =~ $re_noverify ]] && block "--no-verify skips the hooks that keep secrets and drift out. Fix the failure instead."
[[ "$cmd" =~ $re_rmroot ]]   && block "recursive delete outside the working tree."
[[ "$cmd" =~ $re_pipesh ]]   && block "piping a remote script into a shell. Download, read, then run."
[[ "$cmd" =~ $re_envdump ]]  && block "dumping the environment would leak secrets into the transcript."
if [[ "$cmd" =~ $re_catsecret && ! "$cmd" =~ \.example ]]; then
  block "reading a credential file into the transcript. Reference the variable NAME, never the value."
fi
exit 0
