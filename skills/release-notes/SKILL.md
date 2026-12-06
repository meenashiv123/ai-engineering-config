---
name: release-notes
description: Draft release notes from commits since the last tag, grouped by ticket key and type, with breaking changes first. Use on "release notes", "changelog", "what shipped since vX".
disable-model-invocation: true
---

# release-notes

1. Range: `<last-tag>..HEAD`, unless the user gives refs.
   ```bash
   git log "$(git describe --tags --abbrev=0)..HEAD" --no-merges --pretty='%h%x09%s'
   ```
2. Group by ticket key (`[A-Z]+-[0-9]+`). Collapse trivial commits into one line.
3. Classify by type (`feat`/`fix`/`perf`/`security`/`chore`) or a `!` / `BREAKING CHANGE:` marker. If a tracker is reachable (a Linear/Jira MCP server or token), fetch the ticket titles; otherwise use the commit subjects.
4. Output Markdown in this order: 🚨 Breaking · ✨ Features · 🐛 Fixes · ⚡ Performance · 🔒 Security · 🧹 Internal. Format: `- [KEY-1] One-line outcome.`
5. Prepend to `CHANGELOG.md` if it exists, otherwise print.

Never invent keys or facts that aren't in the commits or the tracker. Never list merge commits as features.
