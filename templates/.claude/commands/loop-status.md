---
description: 하네스 루프/작업 상태 요약
allowed-tools: Bash(.harness/bin/guard.sh:*), Bash(tail:*), Bash(grep:*)
---

다음을 실행하고 결과를 한국어로 짧게 요약해줘:

1. `.harness/bin/guard.sh status`
2. `tail -n 20 .harness/PROGRESS.md` — 최근 진행 내용
3. `.harness/BLOCKERS.md`에 미해결 `## ` 섹션이 있으면 그 내용

남은 TODO 수, 마지막 회차 결과, 사람이 지금 해야 할 일(있다면)을 중심으로.
