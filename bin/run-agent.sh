#!/usr/bin/env bash
# Unified adapter over agent CLIs: claude | codex | fake.
# Every run is logged to .harness/logs/ (transcript + one JSONL meta line).
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
cd "$REPO_ROOT"

usage() {
  cat <<'EOF'
Usage: run-agent.sh [--runner claude|codex|fake] [--prompt-file FILE]...
                    [--prompt TEXT] [--label NAME] [--timeout SECS]
Multiple --prompt-file/--prompt values are concatenated in order.
The 'fake' runner executes $HARNESS_FAKE_CMD (prompt in $HARNESS_PROMPT) — for tests/evals.
EOF
}

RUNNER="$(cfg runner claude)"
LABEL="adhoc"
TIMEOUT="$(cfg agent_timeout 1800)"
PROMPT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --runner) RUNNER="$2"; shift 2 ;;
    --prompt-file)
      [ -f "$2" ] || die "prompt file not found: $2"
      PROMPT="${PROMPT}$(cat "$2")"$'\n\n'
      shift 2 ;;
    --prompt) PROMPT="${PROMPT}$2"$'\n'; shift 2 ;;
    --label) LABEL="$2"; shift 2 ;;
    --timeout) TIMEOUT="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "unknown arg: $1" ;;
  esac
done
[ -n "$PROMPT" ] || { usage; die "no prompt given"; }

LABEL="$(printf '%s' "$LABEL" | sed -e 's/[^a-zA-Z0-9._-]/-/g')"
RUN_ID="$(now_id)"
LOG_FILE="$LOGS_DIR/${RUN_ID}-${RUNNER}-${LABEL}.log"
START="$(date +%s)"

say "▶ agent run: runner=$RUNNER label=$LABEL timeout=${TIMEOUT}s"
say "${C_DIM}  log: ${LOG_FILE#"$REPO_ROOT"/}${C_OFF}"

RC=0
case "$RUNNER" in
  claude)
    command -v claude >/dev/null 2>&1 || die "claude CLI not found in PATH"
    CLAUDE_ARGS="$(cfg claude_args '--permission-mode acceptEdits')"
    # shellcheck disable=SC2086
    run_with_timeout "$TIMEOUT" claude -p "$PROMPT" $CLAUDE_ARGS 2>&1 | tee "$LOG_FILE" || RC=$?
    ;;
  codex)
    command -v codex >/dev/null 2>&1 || die "codex CLI not found in PATH"
    CODEX_ARGS="$(cfg codex_args '--full-auto --skip-git-repo-check')"
    # shellcheck disable=SC2086
    printf '%s' "$PROMPT" | run_with_timeout "$TIMEOUT" codex exec $CODEX_ARGS - 2>&1 | tee "$LOG_FILE" || RC=$?
    ;;
  fake)
    [ -n "${HARNESS_FAKE_CMD:-}" ] || die "fake runner requires HARNESS_FAKE_CMD to be set"
    HARNESS_PROMPT="$PROMPT" bash -c "$HARNESS_FAKE_CMD" 2>&1 | tee "$LOG_FILE" || RC=$?
    ;;
  *)
    die "unknown runner: $RUNNER (expected claude|codex|fake)"
    ;;
esac

DUR=$(( $(date +%s) - START ))
printf '{"ts":"%s","runner":"%s","label":"%s","exit":%d,"seconds":%d,"log":"%s"}\n' \
  "$(now_iso)" "$RUNNER" "$LABEL" "$RC" "$DUR" "${LOG_FILE#"$REPO_ROOT"/}" \
  >> "$LOGS_DIR/runs.jsonl"

if [ "$RC" = 0 ]; then
  ok "agent finished (${DUR}s)"
else
  err "agent exited $RC (${DUR}s)"
fi
exit "$RC"
