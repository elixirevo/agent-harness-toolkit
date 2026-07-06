# Agent Harness Toolkit

Claude Code / Codex / Antigravity 어디서든 동작하는 **설치형 에이전트 하네스**.
레포에 한 번 설치하면 에이전트가 스스로 검증하고, 상태를 파일로 남기고,
무인 루프로 백로그를 소진할 수 있는 작업 환경이 만들어진다.

설계 원칙:

1. **도구 불가지론** — 실체는 공용 스크립트/문서, 도구별 파일은 얇은 연결층만
2. **검증이 심장** — `make check` 하나가 루프 종료 판정·Stop 게이트·완료 기준의 근거
3. **상태는 파일로** — TODO/PROGRESS/BLOCKERS + git 커밋에 외재화 (대화 히스토리 의존 금지)
4. **규칙은 기계로 강제** — 문서의 권고는 가드/훅이 막는 규칙으로 승격

## 요구사항

- bash, git (필수)
- `claude` CLI, `codex` CLI (쓸 러너만 있으면 됨)
- python3 권장 (JSON 처리), `timeout` 권장 (`brew install coreutils`)

## 설치

```bash
./install.sh ~/dev/project/my-repo        # 설치/업데이트 (재실행 = 업데이트)
cd ~/dev/project/my-repo && make doctor   # 상태 진단
```

- 재실행하면 하네스 소유 파일(`.harness/bin/`, `harness.mk`)만 갱신되고,
  직접 수정한 파일(AGENTS.md, prompts, TODO 등)은 보존된다. `--force`는 템플릿을
  덮어쓰되 TODO/PROGRESS/BLOCKERS(작업 데이터)는 절대 건드리지 않는다.
- `--link`: 복사 대신 심링크 (툴킷 자체를 개발할 때).

설치 후 할 일: **AGENTS.md의 FILL-ME 채우기** → `make check`가 프로젝트를 제대로
검증하는지 확인 (부족하면 `.harness/check.local.sh` 작성 — 자동감지를 대체한다).

## 설치되는 것

| 경로 | 역할 | 소유 |
|---|---|---|
| `AGENTS.md` | 에이전트 지침 원본 (Codex/Antigravity가 직접 읽음) | 사용자 |
| `CLAUDE.md` | `@AGENTS.md` import (Claude Code 연결) | 사용자 |
| `Makefile` + `harness.mk` | `make check/loop/agent/doctor/...` 진입점 | 하네스 |
| `.harness/bin/` | check, loop, guard, run-agent, snapshot, doctor, stop-gate | 하네스 |
| `.harness/harness.yaml` | 러너, 반복 상한, 게이트 등 선언적 설정 | 사용자 |
| `.harness/TODO.md` `PROGRESS.md` `BLOCKERS.md` | 루프 상태 파일 | 에이전트/사용자 |
| `.harness/prompts/` | loop / implement 프롬프트 | 사용자 |
| `.harness/agents/` | 위임 가능한 서브에이전트 역할 정의 (reviewer, explorer, …) | 사용자 |
| `.harness/out/` | 서브에이전트 산출물 (gitignored) | 자동 |
| `.claude/settings.json` | 권한 allowlist + Stop 훅 (check 실패 시 턴 종료 차단) | 사용자 |
| `.claude/commands/loop-status.md` | `/loop-status` 슬래시 커맨드 | 하네스 |
| `.harness/logs/` `state/` | 실행 로그(JSONL)·루프 상태 (gitignored) | 자동 |

## 일상 사용

```bash
make check                                     # 전체 검증 — 에이전트 완료 판정의 기준
make agent ARGS="--prompt-file task.md"        # 단발 실행 (기본 러너는 harness.yaml)
make agent ARGS="--runner codex --role reviewer"  # 교차 리뷰 (Codex가 독립 리뷰)
make roles                                     # 위임 가능한 역할 목록
make loop  ARGS="--max-iter 10"                # TODO 소진 루프 (작업 브랜치에서)
make loop-status                               # 루프 상태 / 남은 TODO / 블로커
make doctor                                    # 하네스 자가진단
```

도구별:

- **Claude Code** — CLAUDE.md/settings.json/훅/커맨드가 자동 적용. `/loop-status` 사용 가능.
- **Codex** — AGENTS.md를 자동 인식. `make loop ARGS="--runner codex"`로 루프 러너로도 사용.
- **Antigravity** — AGENTS.md를 읽는다. 검증 명령(`make check`)이 지침에 있으므로 그대로 활용.

## 루프 운용법

```bash
git switch -c loop/feature-x    # 1. 작업 브랜치 (main에서는 루프가 거부됨)
$EDITOR .harness/TODO.md        # 2. 백로그 작성 — 한 줄 = 한 회차 분량, 검증 가능하게
make loop                       # 3. 실행
```

한 회차 = **에이전트 실행 → 체크포인트 커밋 → check → 판정**. 종료 조건:

- **완료**: check 통과 + TODO에 미완료 없음 (`done_condition: check`로 완화 가능)
- **중단(사람 호출)**: 에이전트가 BLOCKERS.md에 기록 / 진전 없음 `no_progress_limit`회 /
  동일 실패 `same_failure_limit`회 / `max_iterations` 도달 → BLOCKERS.md에 사유 기록됨

중단되면: BLOCKERS.md의 질문에 답을 적고 → 다시 `make loop`. 매 회차가 커밋이므로
`git log`로 추적, 잘못된 회차는 `git revert`로 롤백.

**무인 권한**: 기본값(`--permission-mode acceptEdits`)은 파일 편집만 자동 승인이라,
headless에서 임의 Bash 명령은 거부될 수 있다. 완전 무인 루프는 격리 브랜치/샌드박스
전제로 `harness.yaml`의 `claude_args`를 `--dangerously-skip-permissions`로. Codex는
`--full-auto`가 기본이며 워크스페이스 샌드박스 안에서 동작한다.

## 서브에이전트 위임 (roles)

세 도구의 공통분모(셸 실행)만 사용하는 이식 가능한 서브에이전트 메커니즘.
**서브에이전트 = 신선한 컨텍스트의 독립 CLI 프로세스, 결과 = 고정 경로의 파일.**

```bash
make agent ARGS="--role explorer --prompt '인증 토큰 갱신 흐름이 어디서 처리되는지 찾아줘'"
cat .harness/out/explorer.md    # 산출물은 항상 여기 — 오케스트레이터는 이 파일만 읽으면 됨
```

역할 정의는 `.harness/agents/<역할>.md` — frontmatter(runner/enabled/timeout/output/
claude_args/codex_args) + 본문(역할 프롬프트). 산출물 경로 지시는 run-agent가 자동
주입하므로 본문에 쓸 필요 없다. 기본 제공: `reviewer`(독립 코드리뷰), `explorer`(읽기
전용 탐색). AGENTS.md의 Delegation 절이 "언제 위임할지"를 안내하므로 Claude Code /
Codex / Antigravity 모두 별도 설정 없이 `make agent ARGS="--role ..."`로 위임할 수 있다.

**기계적 게이트** (지침이 아니라 스크립트가 차단 — 도구가 무엇이든 우회 불가):

- `agents_enabled: false` → `--role` 스폰 전면 거부
- `agent_max_depth` → 스폰 깊이 상한. 깊이는 `HARNESS_AGENT_DEPTH` 환경변수로 모든
  자식 에이전트에 자동 전파된다. 기본 `1` = 대화형 세션(깊이 0)은 위임 가능,
  스폰된 에이전트(루프 회차 포함)는 재위임 불가. `2`로 올리면 1단계 재위임 허용.
- `agent_max_spawns` → 최근 1시간당 role 스폰 횟수 상한 (`runs.jsonl` 기반, 비용 통제)

거부 메시지는 에이전트가 읽는 프롬프트다 — "직접 수행하라"는 지시형으로 나가므로
게이트에 막힌 에이전트는 위임 없이 작업을 계속한다.

한계 두 가지: (1) "언제 위임을 **시작**할지"는 모델 판단이라 AGENTS.md 지침으로
유도만 가능하다 (막는 것만 기계적). (2) 역할의 읽기 전용 제약은 프롬프트 수준이다 —
러너의 read-only 샌드박스는 산출물 파일 쓰기까지 막아서 v1에서는 쓰지 않았고,
위반은 회차 스냅샷 커밋으로 사후 감지된다. Claude Code의 내장 서브에이전트
(`.claude/agents/`)와는 별개 경로이며 공존 가능하다.

## 설정 (.harness/harness.yaml)

| 키 | 기본값 | 의미 |
|---|---|---|
| `runner` | `claude` | 기본 러너 (claude/codex/fake) |
| `claude_args` / `codex_args` | acceptEdits / full-auto | 러너별 추가 플래그 |
| `max_iterations` | 20 | 루프 반복 상한 |
| `no_progress_limit` | 3 | `.harness/` 외 파일 변화 없는 회차 허용치 |
| `same_failure_limit` | 3 | 동일 check 실패 반복 허용치 |
| `done_condition` | `check+todo` | 종료 조건 (`check` = 통과 즉시 종료) |
| `agents_enabled` | `true` | 서브에이전트 위임(`--role`) 허용 여부 |
| `agent_max_depth` | 1 | 스폰 깊이 상한 (1 = 스폰된 에이전트는 재위임 불가) |
| `agent_max_spawns` | 10 | 최근 1시간당 role 스폰 상한 |
| `agent_timeout` | 1800 | 회차당 에이전트 타임아웃(초) |
| `stop_gate` | `true` | Claude Code Stop 훅 게이트 on/off |

## Evals — 하네스 자체의 개선 측정

프롬프트/설정을 바꿨을 때 감이 아니라 수치로 판단하기 위한 대표 태스크:

```bash
evals/run-evals.sh --runner claude          # 전체 (01 버그수정, 02 기능구현, 03 루프백로그)
evals/run-evals.sh --task 01-fix-bug --keep # 하나만, 샌드박스 보존
```

각 태스크는 임시 샌드박스에 git init + 하네스 설치 후 에이전트를 돌리고, 결정적
`grade.sh`로 채점한다 (테스트 파일 변조 감지 포함). 결과는 `evals/results.jsonl`에
누적된다. 새 태스크 추가: `evals/tasks/<name>/{task.conf,spec.md,files/,grade.sh}`.

## fake 러너

LLM 호출 없이 루프/eval 배관을 테스트하는 러너. `HARNESS_FAKE_CMD`에 담긴 셸 명령을
에이전트 대신 실행한다 (프롬프트는 `$HARNESS_PROMPT`로 전달).

```bash
HARNESS_FAKE_CMD='bash my-scripted-agent.sh' make loop ARGS="--runner fake"
```
