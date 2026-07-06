# Harness targets — installed/updated by the harness toolkit. Do not edit here;
# project-specific checks go in .harness/check.local.sh instead.
HARNESS_BIN := .harness/bin
ARGS ?=

.PHONY: check verify loop agent roles doctor snapshot loop-status

check: ## run all verification (lint/type/test)
	@HARNESS_IN_MAKE=1 $(HARNESS_BIN)/check.sh

verify: ## independent adversarial verification (ARGS="--runner codex")
	@$(HARNESS_BIN)/run-agent.sh --role verifier $(ARGS)

loop: ## run the agent loop (ARGS="--runner codex --max-iter 5")
	@$(HARNESS_BIN)/loop.sh $(ARGS)

agent: ## one-shot agent run (ARGS="--prompt-file task.md" / "--role reviewer")
	@$(HARNESS_BIN)/run-agent.sh $(ARGS)

roles: ## list delegable sub-agent roles
	@$(HARNESS_BIN)/run-agent.sh --list-roles

doctor: ## diagnose harness health
	@$(HARNESS_BIN)/doctor.sh

snapshot: ## checkpoint commit (ARGS="message")
	@$(HARNESS_BIN)/snapshot.sh $(ARGS)

loop-status: ## show loop state, TODO counts, blockers
	@$(HARNESS_BIN)/guard.sh status
