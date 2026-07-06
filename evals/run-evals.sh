#!/usr/bin/env bash
# Harness eval runner: for each task — sandbox → git init → install harness →
# run agent (single or loop mode) → grade → report.
#
#   evals/run-evals.sh [--runner claude|codex|fake] [--task NAME] [--keep]
#
# Grading is deterministic (each task's grade.sh), so results are comparable
# across harness/prompt changes. Results append to evals/results.jsonl.
set -uo pipefail

EVALS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT_DIR="$(cd "$EVALS_DIR/.." && pwd)"

RUNNER="claude" ONLY="" KEEP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --runner) RUNNER="$2"; shift 2 ;;
    --task) ONLY="$2"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    -h|--help)
      sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 1 ;;
  esac
done

RESULTS="$EVALS_DIR/results.jsonl"
PASS=0 FAIL=0 TOTAL=0
SUMMARY=""

conf() { # <task_dir> <key> <default>
  local v
  v="$(sed -n -E "s/^$2=//p" "$1/task.conf" 2>/dev/null | head -n 1)"
  printf '%s' "${v:-$3}"
}

for task_dir in "$EVALS_DIR"/tasks/*/; do
  name="$(basename "$task_dir")"
  [ -n "$ONLY" ] && [ "$name" != "$ONLY" ] && continue
  [ -f "$task_dir/task.conf" ] || continue
  TOTAL=$((TOTAL + 1))

  mode="$(conf "$task_dir" mode single)"
  max_iter="$(conf "$task_dir" max_iter 5)"

  sandbox="$(mktemp -d "${TMPDIR:-/tmp}/harness-eval-$name.XXXXXX")"
  echo ""
  echo "══ $name (mode=$mode runner=$RUNNER) ══"
  echo "   sandbox: $sandbox"

  cp -R "$task_dir/files/." "$sandbox/"
  [ -f "$task_dir/spec.md" ] && cp "$task_dir/spec.md" "$sandbox/spec.md"
  (
    cd "$sandbox"
    git init -q -b main 2>/dev/null || git init -q
    git add -A
    git -c user.name=harness -c user.email=harness@eval commit -qm "eval: initial state"
  )

  "$TOOLKIT_DIR/install.sh" "$sandbox" >/dev/null
  if [ -f "$task_dir/check.local.sh" ]; then
    cp "$task_dir/check.local.sh" "$sandbox/.harness/check.local.sh"
    chmod +x "$sandbox/.harness/check.local.sh"
  fi
  [ -f "$task_dir/TODO.md" ] && cp "$task_dir/TODO.md" "$sandbox/.harness/TODO.md"

  start="$(date +%s)"
  agent_rc=0
  if [ "$mode" = "loop" ]; then
    (
      cd "$sandbox"
      git switch -qc work 2>/dev/null || git checkout -qb work
      .harness/bin/loop.sh --runner "$RUNNER" --max-iter "$max_iter"
    ) || agent_rc=$?
  else
    (
      cd "$sandbox"
      .harness/bin/run-agent.sh --runner "$RUNNER" \
        --prompt-file .harness/prompts/implement.md \
        --prompt-file spec.md \
        --label "eval-$name"
    ) || agent_rc=$?
  fi
  secs=$(( $(date +%s) - start ))

  if bash "$task_dir/grade.sh" "$sandbox" >/dev/null 2>&1; then
    result=pass; PASS=$((PASS + 1))
  else
    result=fail; FAIL=$((FAIL + 1))
  fi
  echo "   → $result (${secs}s, agent_exit=$agent_rc)"
  SUMMARY="$SUMMARY$(printf '%-22s %-7s %-7s %s' "$name" "$mode" "$result" "${secs}s")\n"

  printf '{"ts":"%s","task":"%s","runner":"%s","mode":"%s","result":"%s","agent_exit":%d,"seconds":%d}\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S')" "$name" "$RUNNER" "$mode" "$result" "$agent_rc" "$secs" >> "$RESULTS"

  if [ "$KEEP" = 1 ]; then
    echo "   kept: $sandbox"
  else
    rm -rf "$sandbox"
  fi
done

echo ""
echo "──────────────────────────────────────────────"
printf "%b" "$SUMMARY"
echo "──────────────────────────────────────────────"
echo "pass $PASS / $TOTAL (results → ${RESULTS#"$TOOLKIT_DIR"/})"
[ "$FAIL" = 0 ]
