include harness.mk

.DEFAULT_GOAL := help
.PHONY: help
help:
	@echo "make check        — 전체 검증 (lint/type/test)"
	@echo "make verify       — 독립 verifier 에이전트로 적대적 검증 (VERDICT 출력)"
	@echo "make loop         — 에이전트 루프 (ARGS='--runner codex --max-iter 5')"
	@echo "make agent        — 단발 에이전트 실행 (ARGS='--prompt-file task.md' / '--role reviewer')"
	@echo "make roles        — 위임 가능한 서브에이전트 역할 목록"
	@echo "make doctor       — 하네스 자가진단"
	@echo "make snapshot     — git 체크포인트 커밋 (ARGS='메시지')"
	@echo "make loop-status  — 루프 상태 요약"
