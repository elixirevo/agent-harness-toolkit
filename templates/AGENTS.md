# Agent Guide

<!-- FILL-ME: 이 프로젝트가 무엇인지 1-2문장 -->

## Commands

| 목적 | 명령 |
|---|---|
| 전체 검증 (필수) | `make check` |
| 개발 서버 실행 | <!-- FILL-ME --> |
| 빌드 | <!-- FILL-ME --> |

**작업을 마쳤다고 판단하기 전에 반드시 `make check`를 실행하고 통과를 확인한다.**
check가 실패한 상태로 작업을 끝내지 않는다.

## Structure

<!-- FILL-ME: 주요 디렉터리 3~7줄. 예:
- `src/` — 애플리케이션 코드
- `tests/` — 테스트 (src 구조를 미러링)
-->

## Conventions & pitfalls

<!-- FILL-ME: 린터가 못 잡는 규칙만. 예:
- `src/generated/`는 자동 생성 — 직접 수정 금지, `make codegen` 사용
- 새 API 엔드포인트는 `src/api/users.ts`를 모범 예시로 참고
-->

## Delegation (sub-agents)

큰 컨텍스트를 소모하는 작업은 서브에이전트로 위임할 수 있다:

- 역할 목록: `make roles` (정의: `.harness/agents/<역할>.md`)
- 실행: `make agent ARGS="--role explorer --prompt '질문...'"`
  → 산출물은 `.harness/out/<역할>.md` — **그 파일만 읽으면 된다.**
- **위임하라**: 10개 이상 파일을 읽어야 하는 탐색(explorer), 구현 완료 후 독립
  리뷰(reviewer), 완료 주장 전 적대적 검증(verifier — `make verify`).
- **위임하지 마라**: 파일 1~2개의 단순 수정, 이미 답을 아는 질문.
- 하네스가 기계적으로 차단하는 것: 중첩 스폰 깊이(`agent_max_depth`), 시간당
  스폰 횟수(`agent_max_spawns`), 전역 비활성화(`agents_enabled`). 스폰이 거부되면
  거부 메시지의 지시대로 **직접 수행**한다.

## Harness contract

이 레포에는 에이전트 하네스가 설치되어 있다:

- `make check` — 단일 검증 진입점. 통과가 "완료"의 최소 조건.
- `.harness/TODO.md` — 작업 백로그. 루프 모드에서는 한 회차에 **하나만** 처리하고 `- [x]`로 체크.
- `.harness/PROGRESS.md` — 작업을 마칠 때마다 한 줄 추가:
  `- Scope: <요약> | Result: <done|partial|blocked> | Files: <경로> | Why: <한 구절>`
- `.harness/BLOCKERS.md` — 사람 판단이 필요하면 `## `로 시작하는 섹션으로 기록하고 멈춘다. 추측으로 우회하지 않는다.
- 테스트를 약화시키거나 skip 처리해서 check를 통과시키는 것 금지.
- `.harness/bin/`과 `harness.mk`는 하네스 소유 — 수정 금지.
