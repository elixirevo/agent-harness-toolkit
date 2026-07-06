#!/usr/bin/env bash
# Outer agent loop: agent → snapshot → check → done-or-guard judgment → repeat.
#
# Done condition (config done_condition):
#   check       — stop as soon as check passes
#   check+todo  — check passes AND .harness/TODO.md has no unchecked items (default)
# The loop also stops early when the agent records a new blocker, or a guard trips
# (max iterations / no progress / identical failure repeated).
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
cd "$REPO_ROOT"
require_git_repo

BIN="$HARNESS_DIR/bin"
RUNNER="$(cfg runner claude)"
MAX="$(cfg max_iterations 20)"
DONE_MODE="$(cfg done_condition check+todo)"
PROMPT_FILE="$HARNESS_DIR/prompts/loop.md"
ALLOW_MAIN=0

usage() {
  cat <<'EOF'
Usage: loop.sh [--runner claude|codex|fake] [--max-iter N] [--prompt-file FILE]
               [--done check|check+todo] [--allow-main]
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --runner) RUNNER="$2"; shift 2 ;;
    --max-iter) MAX="$2"; shift 2 ;;
    --prompt-file) PROMPT_FILE="$2"; shift 2 ;;
    --done) DONE_MODE="$2"; shift 2 ;;
    --allow-main) ALLOW_MAIN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "unknown arg: $1" ;;
  esac
done
[ -f "$PROMPT_FILE" ] || die "prompt file not found: $PROMPT_FILE"

branch="$(git rev-parse --abbrev-ref HEAD)"
if [ "$ALLOW_MAIN" != 1 ] && { [ "$branch" = "main" ] || [ "$branch" = "master" ]; }; then
  die "refusing to loop on '$branch' — create a work branch first (git switch -c loop/topic) or pass --allow-main"
fi

TODO_FILE="$HARNESS_DIR/TODO.md"
BLOCKERS_FILE="$HARNESS_DIR/BLOCKERS.md"
LAST_CHECK="$STATE_DIR/last_check.txt"
GUARD="$BIN/guard.sh"

todo_left() {
  local n
  n="$(grep -c '^[[:space:]]*- \[ \]' "$TODO_FILE" 2>/dev/null)"
  printf '%s' "${n:-0}"
}
blocker_count() {
  local n
  n="$(grep -c '^## ' "$BLOCKERS_FILE" 2>/dev/null)"
  printf '%s' "${n:-0}"
}

# the outer loop is the gate — don't double-gate inside the runner's Stop hook
export HARNESS_NO_STOP_GATE=1

"$GUARD" reset >/dev/null
rm -f "$LAST_CHECK"

say "harness loop: runner=$RUNNER max=$MAX done=$DONE_MODE branch=$branch todo_open=$(todo_left)"

STOP_REASON=""
i=1
while :; do
  if ! "$GUARD" pre "$i" "$MAX"; then
    STOP_REASON="$(cat "$STATE_DIR/stop_reason.txt" 2>/dev/null || echo "guard stop")"
    break
  fi
  "$GUARD" set iter "$i"
  say ""
  say "${C_DIM}══ iteration $i/$MAX ══${C_OFF}"

  bl_before="$(blocker_count)"

  # per-iteration prompt = base prompt + last check output (if any)
  ITER_PROMPT="$STATE_DIR/iter_prompt.md"
  cp "$PROMPT_FILE" "$ITER_PROMPT"
  if [ -s "$LAST_CHECK" ]; then
    {
      printf '\n## Check output from the previous iteration\n```\n'
      tail -n 40 "$LAST_CHECK"
      printf '```\n'
    } >> "$ITER_PROMPT"
  fi

  "$BIN/run-agent.sh" --runner "$RUNNER" --prompt-file "$ITER_PROMPT" --label "loop-i$i" \
    || warn "agent exited non-zero; continuing to verification"

  "$BIN/snapshot.sh" "loop iteration $i ($RUNNER)"

  rc=0
  "$BIN/check.sh" > "$LAST_CHECK" 2>&1 || rc=$?
  if [ "$rc" = 0 ]; then
    ok "check passed"
  else
    err "check failed (exit $rc) — tail:"
    tail -n 8 "$LAST_CHECK" | sed 's/^/    /'
  fi
  printf -- '- %s [loop] iter %s: check_exit=%s todo_open=%s\n' \
    "$(now_iso)" "$i" "$rc" "$(todo_left)" >> "$HARNESS_DIR/PROGRESS.md"

  # done?
  if [ "$rc" = 0 ]; then
    if [ "$DONE_MODE" = "check" ] || [ "$(todo_left)" = 0 ]; then
      say ""
      ok "loop complete after $i iteration(s) — check passing$([ "$DONE_MODE" = check ] || printf ', TODO empty')"
      exit 0
    fi
  fi

  # agent asked for a human?
  if [ "$(blocker_count)" -gt "$bl_before" ]; then
    STOP_REASON="agent recorded a new blocker in .harness/BLOCKERS.md"
    break
  fi

  if ! "$GUARD" post "$rc" "$LAST_CHECK"; then
    STOP_REASON="$(cat "$STATE_DIR/stop_reason.txt" 2>/dev/null || echo "guard stop")"
    break
  fi
  i=$((i + 1))
done

{
  printf '\n## %s — loop stopped (needs human)\n' "$(now_iso)"
  printf -- '- reason: %s\n' "$STOP_REASON"
  printf -- '- branch: %s, iteration: %s, runner: %s\n' "$branch" "$i" "$RUNNER"
  if [ -s "$LAST_CHECK" ]; then
    printf -- '- last check tail:\n\n```\n'
    tail -n 15 "$LAST_CHECK"
    printf '```\n'
  fi
} >> "$BLOCKERS_FILE"

err "loop stopped: $STOP_REASON"
say "→ recorded in .harness/BLOCKERS.md — resolve it, then rerun the loop. Logs: .harness/logs/"
exit 1
