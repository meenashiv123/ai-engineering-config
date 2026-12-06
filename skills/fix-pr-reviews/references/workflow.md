# fix-pr-reviews: detailed workflow

## Contents

- When you (the agent) are invoked
  - Step 1 — verify gh auth, prompt user to authorise from any browser if needed
  - Step 2 — detect or ask for PR number
  - Step 3 — wait for the bot? Default is **NO**.
  - Step 4 — fetch and normalise
  - Step 5 — present a numbered picker
  - Step 6 — Batch TDD fix loop (write all tests, then all fixes)
  - Step 7 — Local code-review pass
  - Step 8 — Quality gate (auto-repair on failure)
  - Step 9 — One consolidated commit
  - Step 10 — ASK before push (non-negotiable)
  - Step 11 — Push, then batch-resolve threads
  - Step 12 — Final summary
- Inputs you can rely on (set by earlier steps)
- Hard rules
- Stop conditions — surface to the user, don't proceed
- Adding a new reviewer bot — recap
- CLI alternatives (for terminal users)
- Validation at the end of every run


> **Adapting to your stack.** The `${CLAUDE_SKILL_DIR}/scripts/pr-*.sh` helpers are stack-agnostic (bash + `gh` + `jq` + `python3`).
> Test and lint commands below are shown for a Maven multi-module repo — swap `./mvnw … test` and
> the lint/quality gate for your project's equivalents (`pytest -k`, `go test ./pkg/...`, `npm test -- <file>`, `ruff`, `eslint` …).
> `make` targets in the table at the end are optional thin wrappers around the scripts.

End-to-end PR review fix loop. **The skill drives everything itself** — the user types "fix PR reviews" (or any trigger phrase) and the agent runs the scripts.

**Optimised for big PRs.** Old workflow committed + replied per fix; that produces N noisy commits and N round-trips per push for a 50-comment PR. New workflow batches **every selected fix into one commit, one push, one parallel sweep of thread resolutions**, with TDD up-front and selective testing on changed modules only.

## When you (the agent) are invoked

Walk through these steps **in order**. Each step has a specific shell command. Don't skip ahead — earlier steps gate later ones.

### Step 1 — verify gh auth, prompt user to authorise from any browser if needed

```bash
gh auth status -h github.com
```

If exit non-zero → drive the device-code flow ONCE, then poll:

```bash
${CLAUDE_SKILL_DIR}/scripts/gh-auth-browser.sh
```

**Show the user the entire code + URL block as-is** in your reply so they can complete the flow from their phone / laptop / any browser.

**Don't call `gh-auth-browser.sh` more than once unnecessarily.** The script saves the active device code in `.agent/.gh-auth-pending`. If you re-invoke it while a code is still alive, it **resumes the same code** (it won't invalidate the user's in-flight attempt). If you genuinely want a fresh code (e.g. they reported the previous URL didn't load), pass `--force-new`.

The script polls every 5 s and unblocks when the user authorises. Don't fail just because you can't observe their browser — the script waits up to 14 minutes per code. If it times out, run it again and a fresh code is requested automatically.

If the user reports "browser flow isn't working", surface the manual fallback:

> "Set `GH_TOKEN=ghp_xxx` in your shell (scopes: repo, read:org) and re-run me."

### Step 2 — detect or ask for PR number

```bash
gh pr view --json number,title,additions,deletions,changedFiles --jq '.'
```

If it returns a PR object: use `.number`. If it returns nothing (no open PR for the current branch), ASK the user for a PR number.

State the PR's size to the user: "PR #752 — 31k+ adds, 336 files changed".

### Step 3 — wait for the bot? Default is **NO**.

When the user explicitly invokes the skill, they almost always want to fix what's *already* there — not block for minutes waiting on the bot. **Skip the wait by default.** Just go straight to fetch.

Wait *only* when:

- The user explicitly says "wait for the bot to finish first" / "the bot is still scanning, give it a minute".
- You were invoked from a post-push trigger (e.g. the user just pushed and asked you to handle the next round).

When you do wait, cap it tight:

```bash
${CLAUDE_SKILL_DIR}/scripts/pr-reviews-wait.sh --pr <PR> --timeout 60 --then fetch
```

For big pushes, suggest `${CLAUDE_SKILL_DIR}/scripts/pr-reviews-wait.sh --pr <N> &` in another terminal — it backgrounds the waiter.

**Never default to multi-minute waits in an interactive session.**

### Step 4 — fetch and normalise

```bash
${CLAUDE_SKILL_DIR}/scripts/pr-reviews-fetch.sh --pr <PR>
```

This filters to **unresolved AND active comments only** (drops resolved threads and outdated/orphaned anchors), runs the per-bot severity parser, dedupes, sorts by severity, writes `.agent/pr-reviews/<PR>.json`. Override with `--include-resolved` / `--include-outdated` if needed.

Read the resulting manifest:

```bash
jq '{summary, total: (.comments | length)}' .agent/pr-reviews/<PR>.json
```

### Step 5 — present a numbered picker

Render a numbered list yourself in the chat:

```
Found 47 unresolved comments on PR #752:
  high=6  medium=14  low=27

  1.  high      [macroscope]      .agent-manifest.yaml:28
      🟠 **High** — module paths in manifest don't match repo layout
  2.  high      [macroscope]      agent-friendly-template/Makefile:285
      🟠 **High** — …
  …

Which to fix? Examples: "all", "1-5", "high", "high,medium",
"bot:macroscope", "1-3,7,12-15".
```

Wait for the user's answer. Then materialise the selection:

```bash
${CLAUDE_SKILL_DIR}/scripts/pr-reviews-pick.sh --pr <PR> --pick "<user-spec>"
```

Read `.agent/pr-reviews/<PR>-selected.json`. If `selected_count == 0`, exit gracefully ("nothing selected, no work").

### Step 6 — Batch TDD fix loop (write all tests, then all fixes)

For the **entire selection**, working highest-severity first within the batch:

**6a. Triage every comment into one of four buckets.**
Read `file:line` in context for each. Restate the bug. Then bucket:

| Bucket | When | Action this step |
|---|---|---|
| `TESTABLE`  | bug-shaped — a unit/integration test can prove it | write failing test now, fix later |
| `DOC`       | typo / dead link / wrong example                  | no test; will fix inline at 6c |
| `DECLINED`  | false positive / valid trade-off                  | no fix, no resolve — reply only at Step 11 |
| `BLOCKED`   | ambiguous / public-API change / repros against `master` | **stop & ask the user before continuing** |

If anything lands in `BLOCKED`, surface to the user **now**. Don't quietly skip.

**6b. Write every failing test FIRST. Run them as a batch — all must fail for the right reason.**

For each `TESTABLE` comment, use the `write-unit-tests` skill. Tag each test method/class with the comment id so the link is traceable, e.g.:

```java
// fixes review bot finding — null id crash in resolveStrategy()
@Test
void resolveStrategy_nullCustomerId_throwsIllegalArgument() { … }
```

Then run only the new test classes in one shot:

```bash
# New tests added in 6b (untracked or modified *Test*.java files).
new_tests=$(git status --porcelain \
  | awk '/\.java$/ && /Test\.java$/ {print $2}' \
  | xargs -I{} basename {} .java | sort -u | paste -sd, -)

# Modules they live in (so -am can build deps; surefire runs only -Dtest).
new_test_modules=$(git status --porcelain \
  | awk '/^(\?\?|.M) / && /src\/test\// {print $2}' \
  | awk -F/ '{print $1}' | sort -u | paste -sd, -)

./mvnw -pl "$new_test_modules" -am test \
  -Dtest="$new_tests" \
  -DfailIfNoTests=false
```

Confirm each failure trace matches the bug. If a test passes already, you mis-wrote it — fix the test, don't proceed.

**6c. Apply every smallest-possible production fix.**

For each `TESTABLE` and `DOC` comment, make the production change. Don't refactor beyond the fix. **Track the mapping**: every comment-id → the file(s) it changed and the test that proves it. You'll need this for the per-thread reply messages at Step 11.

A simple way: append to `.agent/pr-reviews/<PR>-fix-log.tsv` as you go (already-existing helper not required — a plain shell `>>` works):

```bash
printf "%s\t%s\t%s\t%s\n" "<comment-id>" "<file:line>" "<NewTest|->" "<one-liner>" \
  >> ".agent/pr-reviews/${PR}-fix-log.tsv"
```

**6d. Re-run tests for CHANGED CLASSES ONLY — not the whole module, not the full suite.**

The unit of test scope is the **class**, not the module. Build a `-Dtest=Foo,Bar,…` list from:
1. Test classes you added in 6b (the new failing tests, now passing).
2. Existing test classes that cover any source class you touched.

```bash
# 1. New tests added in 6b — git status will show them as untracked.
new_tests=$(git status --porcelain \
  | awk '/\.java$/ && /Test\.java$/ {print $2}' \
  | xargs -I{} basename {} .java | sort -u)

# 2. Existing tests for changed sources. Map src/main/.../Foo.java → FooTest, FooIT, FooIntegrationTest.
changed_classes=$(git diff --name-only HEAD \
  | awk -F/ '/src\/main\/.*\.java$/ {print $NF}' \
  | xargs -I{} basename {} .java | sort -u)

existing_tests=""
for cls in $changed_classes; do
  for suffix in Test IntegrationTest IT; do
    candidate="${cls}${suffix}"
    # Surefire wildcard form is fine; '$candidate' resolves on classpath.
    existing_tests="${existing_tests:+${existing_tests},}${candidate}"
  done
done

test_list=$(printf "%s\n%s\n" "$new_tests" "$existing_tests" \
  | tr ',' '\n' | grep -v '^$' | sort -u | paste -sd, -)

# Modules to scan come from the same diff; -am builds their deps.
changed_modules=$(git diff --name-only HEAD \
  | awk -F/ '/src\/(main|test)\// {print $1}' \
  | sort -u | paste -sd, -)

# Run only the listed test classes. Surefire silently skips names that
# don't resolve, so `-DfailIfNoTests=false` is required to avoid a false
# red when a source change has no corresponding *Test*.java.
./mvnw -pl "$changed_modules" -am test \
  -Dtest="$test_list" \
  -DfailIfNoTests=false
```

If a changed source class has **no matching test class**, that's a coverage gap — write the test in 6b, don't paper over it.

Every test must pass. If anything red, fix and re-run — **do not proceed with red tests in scope**.

### Step 7 — Local code-review pass

```bash
git diff
```

Mental review: tests adequate? public APIs unchanged? cross-cutting concerns (multi-tenancy, PII, resilience)? If anything is off, write the missing test, fix, re-run Step 6d.

### Step 8 — Quality gate (auto-repair on failure)

Run the repo's own lint/static-analysis command on the changed files only (`make lint`, `ruff`, `eslint`, Checkstyle/Sonar…; see AGENTS.md §4). Fix findings in the same uncommitted change and re-run. After three red iterations, stop and report (see Stop conditions). Run the full CI-equivalent gate only if you changed test or build infrastructure.

### Step 9 — One consolidated commit

Stage every changed file (production code + new tests). Build a structured commit message that enumerates each fix, grouped by bot:

```bash
git add -A
git commit -m "$(cat <<EOF
[<JIRA>]: fix(pr-review): address ${SELECTED_COUNT} review comments on PR #${PR}

Macroscope:
  - <file:line> — <one-liner> (#<comment-id>)
  - <file:line> — <one-liner> (#<comment-id>)

chatgpt-codex:
  - <file:line> — <one-liner> (#<comment-id>)

Doc-only:
  - <file:line> — <one-liner> (#<comment-id>)

Declined (no fix, no resolve):
  - <file:line> — <reason> (#<comment-id>)

Tests added:
  - <NewTestA>
  - <NewTestB>
EOF
)"
sha=$(git rev-parse --short HEAD)
```

If the pre-commit hook regenerates docs and they get folded into the commit, that's fine — single commit still holds.

### Step 10 — ASK before push (non-negotiable)

Show the user:

```bash
git log origin/master..HEAD --oneline
git diff --stat HEAD~1..HEAD
```

Then ask explicitly:

> "1 consolidated commit fixing **N** review comments on PR #752 (M macroscope + K codex). Threads to resolve after push: **T**. Quality gate green. Push and auto-resolve threads? [y/N]"

Only `y` / `yes` proceeds. Anything else stops with "OK, commit stays local — `git push` when you're ready, then re-run me to resolve threads."

### Step 11 — Push, then batch-resolve threads

```bash
git push
```

Verify it landed on remote so the SHA is reachable from the GitHub thread:

```bash
gh pr view <PR> --json url --jq .url
```

Resolve every `TESTABLE` + `DOC` thread, all referencing the pushed SHA. Use the batch helper for big PRs:

```bash
${CLAUDE_SKILL_DIR}/scripts/pr-comments-resolve-batch.sh \
  --pr <PR> \
  --commit "$sha" \
  --selected ".agent/pr-reviews/${PR}-selected.json" \
  --fix-log  ".agent/pr-reviews/${PR}-fix-log.tsv"
```

The helper reads the fix-log and emits per-thread messages of the form:

> Fixed in `<sha>`: `<file:line>` — `<one-liner>`. Test: `<NewTest>`.

**The helper is idempotent.** Before posting on each parent it checks the PR's existing review comments and skips any parent that already has a `Fixed in <SHA>` reply from the current `gh` user with the same SHA. So running the resolver twice (e.g. when the agent retries after a timeout, or when a CI workflow and a local invocation overlap) **does not** double-post — already-replied threads print `↻ <id> (already replied; skipped)` and the script exits 0.

This guarantee was added after a bug on PR #752 where two runs ~3 minutes apart produced 30 replies for 15 threads (had to be cleaned up manually). If you ever see duplicate "Fixed in …" replies on a PR, the resolver predates the fix — re-pull `master` and re-run.

For `DECLINED` comments, override per-id (no `--resolve`):

```bash
${CLAUDE_SKILL_DIR}/scripts/pr-comment-reply.sh --comment-id <id> \
  --message "Acknowledged but not changing: <reason>. Suppression: <NOSONAR / // ignore> with rationale."
```

For `BLOCKED` comments — leave unresolved. Don't reply unless the user has signed off on the message.

### Step 12 — Final summary

Print to the user:

```
✓ PR #752 — fixed N comments, resolved T threads, declined D, blocked B.
  commit: <sha>
  url:    https://github.com/your-org/your-service/pull/752

Validate:
  gh pr view 752 --json reviewThreads,reviewDecision  # check resolutions
  git log origin/master..HEAD --oneline                # one commit
  cat .agent/pr-reviews/752-fix-log.tsv                  # per-comment mapping
```

## Inputs you can rely on (set by earlier steps)

- `gh auth status` succeeds (Step 1).
- `.agent/pr-reviews/<PR>.json` exists, fresh, unresolved-only, severity-sorted (Step 4).
- `.agent/pr-reviews/<PR>-selected.json` reflects the user's pick (Step 5).
- `.agent/pr-reviews/<PR>-fix-log.tsv` accumulates one row per applied fix (Step 6c).
- The repo's working tree is clean at start (if it's not, ASK).

## Hard rules

- ✅ **Failing tests first** for every `TESTABLE` comment, run as a single batch before any production fix.
- ✅ **Selective `mvn` scope** — `-Dtest=<changed-classes-list>` only. `-pl <module> -am` exists only to give surefire a classpath; surefire still runs only the listed test classes. Never the full suite, never every test in a module.
- ✅ **One commit, one push, one batch of resolves** for the whole selection.
- ✅ **Quality gate green before commit.**
- ✅ **Always confirm before push** — non-negotiable. Never `git push` without explicit user `y`.
- ✅ **Idempotent resolves** — call `pr-comments-resolve-batch.sh` exactly once per push. Re-running is *safe* (the script skips parents that already have a `Fixed in <SHA>` reply from the current `gh` user with the same SHA), but it's still wasted API quota. If the agent is unsure whether the previous resolver invocation finished (e.g. background task with empty output file), inspect `gh api /repos/{owner}/{repo}/pulls/<PR>/comments` first; **don't** "just rerun to be safe" without checking.
- ❌ Never auto-resolve a thread for a `DECLINED` fix.
- ❌ Never push if the lint/quality gate is red.
- ❌ Never silence a finding via `// NOSONAR` / `@SuppressWarnings` without an explicit rationale in the reply.
- ❌ Never bundle fixes from MULTIPLE PRs into one commit.
- ❌ Never push the agent's own intermediate test files unless they belong in the fix's test class.

## Stop conditions — surface to the user, don't proceed

- A fix would change a public API (REST endpoint, event payload, MongoDB schema field name).
- The reproduction test fails AGAINST current `master`, meaning the bug already shipped — confirm before fixing in this PR.
- A comment is ambiguous and a wrong fix would be worse than no fix.
- Three quality-gate iterations didn't turn it green.
- The fix-log shows >1 production file per comment for >1/3 of comments — likely the batch is doing too much; offer to split.

## Adding a new reviewer bot — recap

The skill is bot-agnostic. To onboard SonarCloud / Snyk / etc:

1. Add a row to [`.agent/review-bots.yaml`](../config/review-bots.yaml) (`enabled: true`).
2. (Optional) Drop a parser at `${CLAUDE_SKILL_DIR}/scripts/lib/review-parsers/<key>.sh` if the bot's severity markers are unusual.

Then re-invoke the skill — the new bot's comments are merged into the same manifest.

## CLI alternatives (for terminal users)

The skill is the recommended path — invoke it once and it walks every step. For developers in pure terminal mode (no agent), individual phases are also available as Make targets:

| Skill phase | Terminal equivalent | Notes |
|---|---|---|
| Step 1 (auth)         | `${CLAUDE_SKILL_DIR}/scripts/gh-auth-browser.sh`     | one-time, browser device-code flow |
| Step 3 (optional wait)| `${CLAUDE_SKILL_DIR}/scripts/pr-reviews-wait.sh --pr <N> &`            | backgrounds; releases the shell immediately |
| Step 4 (fetch)        | `${CLAUDE_SKILL_DIR}/scripts/pr-reviews-fetch.sh --pr <N>`    | normalises comments → `.agent/pr-reviews/<PR>.json` |
| Step 5 (pick)         | `${CLAUDE_SKILL_DIR}/scripts/pr-reviews-pick.sh --pr <N>`             | interactive picker |
| Step 6 (TDD)          | (agent only)               | needs LLM reasoning |
| Step 8 (gate)         | your lint command          | changed files only |
| Step 11 (resolve)     | `${CLAUDE_SKILL_DIR}/scripts/pr-comments-resolve-batch.sh --pr <N> --commit <sha>` | post-push thread sweep |

The skill drives all 12 steps itself when invoked; the CLI targets are only for users who want manual control.

## Validation at the end of every run

Print to the user:
```
gh pr view <PR> --json reviewThreads,reviewDecision     # confirm resolutions landed
git log origin/master..HEAD --oneline                    # exactly one new commit
.agent/pr-reviews/<PR>-selected.json                       # what was in scope
.agent/pr-reviews/<PR>-fix-log.tsv                         # comment-id → file:line → test
```
