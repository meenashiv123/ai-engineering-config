---
name: fix-pr-reviews
description: Fix unresolved PR review comments (bots or humans) end to end. Fetch, pick, fix test-first, one commit, ask before push, then resolve threads. Use on "fix PR review", "address review comments", "what does the bot say".
allowed-tools: Bash("${CLAUDE_SKILL_DIR}/scripts/pr-reviews-fetch.sh" *) Bash("${CLAUDE_SKILL_DIR}/scripts/pr-reviews-status.sh" *) Bash("${CLAUDE_SKILL_DIR}/scripts/pr-reviews-pick.sh" *)
---

# fix-pr-reviews

Batch loop: every selected fix goes into **one** commit and **one** push, then one sweep resolves the threads. Scripts need `gh`, `jq` and `python3`. Run them; don't read them. `S="${CLAUDE_SKILL_DIR}/scripts"`

## Steps

1. **Auth:** `gh auth status`. If that fails, run `"$S/gh-auth-browser.sh"` once and show the user its code and URL verbatim.
2. **PR:** `gh pr view --json number,title,changedFiles`, or ask the user for the number.
3. **Fetch** (don't wait for bots unless asked): `"$S/pr-reviews-fetch.sh" --pr <N>`. This writes `.agent/pr-reviews/<N>.json`, unresolved and active comments only, sorted by severity.
4. **Pick:** show a numbered list (severity · bot · `file:line` · one line) and ask which to fix (`all`, `1-5`, `high`, `bot:<name>`). Then run `"$S/pr-reviews-pick.sh" --pr <N> --pick "<spec>"`.
5. **Triage** each selected comment as TESTABLE, DOC, DECLINED or BLOCKED. **Stop and ask** on BLOCKED (ambiguous, public API, schema or event change).
6. **Tests first:** write failing tests for every TESTABLE comment, tagged with the comment id, and run only those classes. Then make the smallest fixes. Run the tests for the changed classes only, then the repo's lint command.
7. **One commit:** `fix(review): address N comments on #<N>` with a per-comment list in the body. Append `id<TAB>file:line<TAB>test` to `.agent/pr-reviews/<N>-fix-log.tsv`.
8. **Ask before push.** Show the commit, the counts, and the threads to resolve. Push only after an explicit yes.
9. **Resolve:** `"$S/pr-comments-resolve-batch.sh" --pr <N> --commit <sha>` replies "Fixed in <sha>" and resolves. For DECLINED comments, reply with the reason and leave the thread open.

## Hard rules

- Never `--no-verify`, never force-push, never push without a yes.
- Never silence a finding (`NOSONAR`, `# noqa`, `@SuppressWarnings`) without a written rationale in the reply.
- Don't refactor beyond the comment.

Bots are configured in `.agent/review-bots.yaml` (default: [config/review-bots.yaml](config/review-bots.yaml)). Per-step commands, stop conditions and how to add a new bot are in [references/workflow.md](references/workflow.md).
