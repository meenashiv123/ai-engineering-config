#!/usr/bin/env bash
# scripts/lib/branch-name-regex.sh — single source of truth for the branch-name policy.
# Sourced by both the client-side hook and the CI workflow so they cannot disagree.
#
# Policy (relaxed):
#   A branch is valid if its name CONTAINS a JIRA / Linear ticket pattern anywhere:
#       <project-key>-<number>
#       project-key  : letter, then letters/digits  (case-insensitive)
#       number       : one or more digits
#     ⇒ regex token  : [A-Za-z][A-Za-z0-9]+-[0-9]+
#
#   Examples that pass:
#     jdoe/PROJ-123-fix-sonar-issues
#     jdoe/proj-123-make-service-agent-friendly  ← lowercase ticket OK
#     hotfix/PROJ-200-cve-jackson
#     feat/PLAT-123-anything
#     abc-1234-quick-fix
#
#   Also valid (regardless of ticket):
#     master, main, develop                             — protected (trunk)
#     qa, stage, staging                              — protected (deploy targets)
#     release/<MAJOR>.<MINOR>[.<PATCH>]                  — release branches
#     bot/<anything>                                     — automation (e.g. docs-sync)
#
# Why deploy branches are protected: long-lived environment branches
# (qa, stage, staging) are merge targets, not feature branches, so they
# don't carry a single ticket. Pushing to them is normal — that's how
# environments get updated.

readonly BRANCH_REGEX_TICKET='[A-Za-z][A-Za-z0-9]+-[0-9]+'
readonly BRANCH_REGEX_RELEASE='^release/[0-9]+\.[0-9]+(\.[0-9]+)?$'
readonly BRANCH_REGEX_PROTECTED='^(master|main|develop|qa|stage|staging)$'
readonly BRANCH_REGEX_BOT='^bot/[a-zA-Z0-9._/-]+$'

is_valid_branch_name() {
  local b="$1"
  [[ -z "$b" ]] && return 1
  [[ "$b" =~ $BRANCH_REGEX_PROTECTED ]] && return 0
  [[ "$b" =~ $BRANCH_REGEX_RELEASE   ]] && return 0
  [[ "$b" =~ $BRANCH_REGEX_BOT       ]] && return 0
  [[ "$b" =~ $BRANCH_REGEX_TICKET    ]] && return 0
  return 1
}

print_branch_policy() {
  cat <<EOF
Branch name must CONTAIN a JIRA / Linear ticket somewhere, OR be protected.

  ✓ Contains a ticket pattern <KEY>-<number>  (case-insensitive)
       e.g. PROJ-123, proj-123, PLAT-123, abc-1234, ABC123-99

  Examples that pass:
       jdoe/PROJ-123-fix-sonar-issues
       jdoe/proj-123-anything-here
       hotfix/PROJ-200-cve-jackson
       feat/PLAT-123-quick-fix

  Also accepted (no ticket required):
       master, main, develop          (protected — trunk)
       qa, stage, staging           (protected — deploy targets)
       release/<X>.<Y>[.<Z>]          (release)
       bot/<anything>                 (automation only)

Tip:  make new-branch JIRA=PROJ-123 DESC=fix-sonar-issues
EOF
}
