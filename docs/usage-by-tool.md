# 도구별 하네스 사용 가이드

Claude Code · Codex · Antigravity · 로컬 LLM에서 이 하네스를 쓰는 방법.
공통 전제: 대상 레포에 `install.sh <레포>`로 설치가 끝났고 `make doctor`가 통과한 상태.

## 0. 공통 — 도구가 무엇이든 똑같이 동작하는 것

| 명령 | 역할 |
|---|---|
| `make check` | 원커맨드 검증. 에이전트 완료 판정의 기준 |
| `make verify` | 독립 verifier 에이전트가 적대적 검증 → `VERDICT: PASS\|FAIL\|PARTIAL` |
| `make agent ARGS="..."` | 단발 에이전트 실행 (러너/역할 선택 가능) |
| `make roles` | 위임 가능한 역할 목록 (explorer / reviewer / verifier + 커스텀) |
| `make loop ARGS="..."` | TODO 소진 루프 (작업 브랜치에서) |
| `make loop-status` / `make doctor` | 상태 확인 / 자가진단 |

지침 원본은 `AGENTS.md` 하나입니다. 어느 도구로 작업하든 에이전트는 이 파일에서
검증 명령·하네스 계약·위임 정책을 읽습니다. 서브에이전트 산출물은 항상
`.harness/out/<역할>.md`, 실행 이력은 `.harness/logs/runs.jsonl`입니다.

---

## 1. Claude Code에서

**설정: 없음 (전부 자동).**

- `CLAUDE.md`가 `@AGENTS.md`를 import → 지침 자동 적용
- `.claude/settings.json` → 권한 allowlist + Stop 훅(check 실패 시 턴 종료 차단) 적용
- `/loop-status` 슬래시 커맨드 사용 가능

```text
# 대화에서 그냥 시키면 됩니다
"이 기능 구현하고 make check 통과까지 확인해줘"
"explorer 역할에 위임해서 인증 흐름 조사해줘"        ← 위임도 지시 가능
"구현 끝났으면 make verify로 독립 검증 받아줘"
```

터미널에서 직접:

```bash
make agent ARGS="--prompt-file task.md"          # headless 단발 실행
make loop  ARGS="--done check+todo+verify"       # verify 게이트까지 걸린 루프
```

**주의**: headless(`claude -p`) 기본 권한은 `acceptEdits`라 파일 편집만 자동 승인됩니다.
allowlist에 없는 Bash 명령(서버 기동, curl 프로브 등)은 거부될 수 있어 **verifier
역할은 제약을 받습니다**. 완전 무인 운용은 격리 브랜치/샌드박스 전제로
`harness.yaml`의 `claude_args: "--dangerously-skip-permissions"`.

## 2. Codex에서

**설정: 승인/샌드박스 정책만 (지침은 자동).**

- Codex는 레포 루트 `AGENTS.md`를 자동으로 읽습니다 — Delegation 절 포함
- `.claude/` 설정과 Stop 훅은 Claude 전용이라 무시됩니다. "끝내기 전 check"는
  AGENTS.md 지침으로만 작동합니다

```text
# Codex 세션에서
"TODO 백로그 정리하고 make loop 돌려줘"
"make agent ARGS='--role reviewer'로 독립 리뷰 받고 반영해줘"
```

러너로 쓰기 (하네스가 Codex를 구동):

```bash
make loop  ARGS="--runner codex"                    # 루프 러너로
make agent ARGS="--runner codex --role verifier"    # 검증 러너로 (프로브 자유로움)
```

**주의 두 가지**:
1. Codex 기본 샌드박스(workspace-write)는 **네트워크 차단** — Codex 세션 안에서
   `make agent`(서브에이전트 스폰)를 실행하면 자식 CLI의 API 호출이 막힐 수 있습니다.
   승인 요청 모드로 운용하거나(`--ask-for-approval on-request`) 신뢰 프로젝트로
   등록하세요. 반대로 **하네스가 codex를 러너로 부르는 방향은 문제없습니다**.
2. `codex exec --full-auto`는 승인 없이 돌므로 루프는 반드시 작업 브랜치에서
   (main이면 루프가 거부).

## 3. Antigravity에서

**설정: 터미널 명령 실행 정책만.**

- Antigravity도 `AGENTS.md`를 읽습니다 — 지침·위임 정책 자동 적용
- 터미널 명령은 로컬 프로세스라 Codex 같은 네트워크 제약이 없습니다.
  `make check` / `make agent` / `make verify`가 실행 승인 대상이면 승인하거나
  자동 실행 허용 목록에 추가하세요

```text
# Antigravity 에이전트에게
"AGENTS.md의 위임 정책대로 explorer에 위임해서 조사부터 해줘"
"작업 끝나면 make verify 돌리고 VERDICT 확인해줘"
```

에이전트 매니저의 장기 실행 태스크에는 스펙을 `.harness/TODO.md`에 정리해두면
하네스 루프와 같은 상태 파일 규약을 공유할 수 있습니다.

## 4. 로컬 LLM에서 — 3가지 방법

세 방법 모두 `run-agent.sh`의 러너로 통합되므로, **로컬 모델도 역할·게이트·로그·
루프를 클라우드 모델과 똑같이** 씁니다.

### 4a. Codex CLI + ollama (추천 시작점 — 에이전트 런타임 재사용)

```bash
ollama pull gpt-oss:20b        # 도구호출 지원 모델
```

`.harness/harness.yaml`에 프로파일 주석을 해제:

```yaml
runner_local_base: codex
runner_local_args: "--oss -m gpt-oss:20b --full-auto --skip-git-repo-check"
```

```bash
make agent ARGS="--runner local --prompt '깨진 테스트 고쳐줘'"
make loop  ARGS="--runner local"                 # 로컬 모델로 무인 루프
make agent ARGS="--runner local --role explorer --prompt '...'"
```

### 4b. Claude Code + 프록시 (LiteLLM 등 Anthropic 호환 변환)

```yaml
runner_proxy_base: claude
runner_proxy_env: "ANTHROPIC_BASE_URL=http://localhost:4000"
```

→ `make agent ARGS="--runner proxy ..."`. Claude Code의 도구 실행력을 유지한 채
백엔드 모델만 바꿉니다. (env 값에 공백 불가)

### 4c. native 러너 (에이전트 CLI 없이 OpenAI 호환 엔드포인트 직결)

ollama / LM Studio / llama.cpp server / vLLM에 바로 붙는 하네스 내장 미니 루프
(`bin/native_agent.py`, 의존성 없음). 모델이 **OpenAI 스타일 tool-calling**을
지원해야 합니다.

```yaml
native_base_url: http://localhost:11434/v1     # LM Studio는 :1234/v1
native_model: qwen2.5-coder:14b
native_max_turns: 40
```

```bash
make agent ARGS="--runner native --prompt-file task.md"
make loop  ARGS="--runner native --max-iter 10"
```

동작: read_file / write_file / edit_file / bash 4개 도구로 도는 최소 루프.
파일 도구는 레포 밖 경로를 거부하고, edit는 "읽기 전 편집 금지"를 강제합니다.
시스템 프롬프트는 `.harness/prompts/core/native.md` + `norms.md` — 모델에 맞게
수정 가능합니다.

### 로컬 모델 운용 팁

- **역할 배분**: 로컬 소형 모델은 explorer(탐색·요약)부터. 구현 루프는 14B+
  코딩 모델, verifier는 되도록 더 강한 모델로.
- **교차 검증**: 구현은 로컬, `make verify ARGS="--runner codex"`로 검증은
  클라우드 — 비용은 줄이고 품질 게이트는 유지.
- **성능 측정은 감이 아니라 evals로**:

  ```bash
  cat > local.yaml <<'EOF'
  runner_local_base: codex
  runner_local_args: "--oss -m gpt-oss:20b --full-auto --skip-git-repo-check"
  EOF
  HARNESS_EVAL_CONFIG=local.yaml evals/run-evals.sh --runner local
  ```

  4개 태스크(버그수정/기능구현/루프백로그/verify게이트)의 통과율이
  `evals/results.jsonl`에 쌓입니다. 프롬프트·모델을 바꿀 때마다 돌려서 비교하세요.
- 루프 프롬프트의 구조(고정 본문 + 끝에 동적 주입)는 llama.cpp/ollama의 KV
  프리픽스 캐시와 맞물려 로컬에서도 회차 간 재계산을 줄입니다.

---

## 5. 트러블슈팅

| 증상 | 원인/조치 |
|---|---|
| `unknown runner: local` | `runner_local_base`가 harness.yaml에 없음 — 프로파일 주석 해제 |
| native 러너가 즉시 실패 | 엔드포인트 미기동/모델명 오타 — `make doctor`가 도달성 표시 |
| native가 도구를 안 씀 | 모델이 tool-calling 미지원 — 지원 모델로 교체 (docs 참조) |
| verifier가 항상 PARTIAL | 러너 권한 부족(프로브 거부) — `agents/verifier.md` frontmatter에 `runner: codex` 지정. 단 루프에 `--runner`를 명시하면 그쪽이 우선 |
| verify 게이트가 spawn 실패로 중단 | `agents_enabled: false`거나 역할 파일 없음 — doctor 확인 |
| Codex 세션에서 make agent 실패 | 샌드박스 네트워크 차단 — 승인 모드/신뢰 설정 |
| 로컬 모델이 TODO 형식을 깨뜨림 | 소형 모델 한계 — TODO 항목을 더 짧고 기계적으로 |
