# agent.mk: `include agent.mk` in your Makefile. Thin wrappers over the skill scripts.
SK := .claude/skills
.PHONY: agent-sync agent-check agent-help skill-doctor pii-scan new-branch context-load context-status pr-reviews-fetch pr-pick pr-status bypass-enable bypass-disable

agent-help: ## list agent targets
	@grep -E '^[a-z-]+:.*## ' agent.mk | awk -F':.*## ' '{printf "  %-16s %s\n", $$1, $$2}'
skill-doctor: ## validate skills + token budget
	@$(SK)/skill-doctor/scripts/skill-doctor.sh
pii-scan: ## PII scan on the staged diff
	@$(SK)/pii-audit/scripts/pii-scan.sh --staged
new-branch: ## make new-branch JIRA=PROJ-1 DESC=short-desc
	@scripts/new-branch.sh "$(JIRA)" "$(DESC)"
context-load: ## print branch memory
	@$(SK)/branch-context/scripts/branch-context.sh load
context-status: ## one-line branch memory status
	@$(SK)/branch-context/scripts/branch-context.sh status
pr-reviews-fetch: ## fetch unresolved review comments (PR=N optional)
	@$(SK)/fix-pr-reviews/scripts/pr-reviews-fetch.sh $(if $(PR),--pr $(PR),)
pr-pick: ## pick comments to fix (PR=N optional)
	@$(SK)/fix-pr-reviews/scripts/pr-reviews-pick.sh $(if $(PR),--pr $(PR),)
pr-status: ## table of fetched comments
	@$(SK)/fix-pr-reviews/scripts/pr-reviews-status.sh $(if $(PR),--pr $(PR),)
bypass-enable: ## make bypass-enable DURATION=30 REASON='...'
	@scripts/bypass-enable.sh "$(DURATION)" "$(REASON)"
bypass-disable: ## remove the time-boxed bypass flag
	@rm -f .husky/.bypass-enabled && echo "bypass disabled"
agent-sync: ## regenerate the AGENTS.md service card
	@scripts/agent-sync.py
agent-check: ## fail if the AGENTS.md service card is stale
	@scripts/agent-sync.py --check
