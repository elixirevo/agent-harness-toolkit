#!/usr/bin/env bash
# Outer agent loop: agent → snapshot → check → done-or-guard judgment → repeat.
#
# Done condition (config done_condition):
#   check             — stop as soon as check passes
#   check+todo        — check passes AND .harness/TODO.md has no unchecked items (default)
#   check+verify      — check passes AND an independent verifier role returns VERDICT: PASS
#   check+todo+verify — all three
# On verifier FAIL the findings are fed into the next iteration; on PARTIAL
# (environmental limitation) the loop stops for a human. The loop also stops early
# when the agent records a new blocker, or a guard trips (max iterations /
# no progress / identical failure repeated).
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
cd "$REPO_ROOT"
require_git_repo

BIN="$HARNESS_DIR/bin"
RUNNER="$(cfg runner claude)"
RUNNER_EXPLICIT=0
MAX="$(cfg max_iterations 20)"
DONE_MODE="$(cfg done_condition check+todo)"
PROMPT_FILE="$HARNESS_DIR/prompts/loop.md"
ALLOW_MAIN=0

usage() {
  cat <<'EOF'
Usage: loop.sh [--runner NAME] [--max-iter N] [--prompt-file FILE]
               [--done check|check+todo|check+verify|check+todo+verify] [--allow-main]
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --runner) RUNNER="$2"; RUNNER_EXPLICIT=1; shift 2 ;;
    --max-iter) MAX="$2"; shift 2 ;;
    --prompt-file) PROMPT_FILE="$2"; shift 2 ;;
    --done) DONE_MODE="$2"; shift 2 ;;
    --allow-main) ALLOW_MAIN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "unknown arg: $1" ;;
  esac
done
[ -f "$PROMPT_FILE" ] || die "prompt file not found: $PROMPT_FILE"
case "$DONE_MODE" in
  check|check+todo|check+verify|check+todo+verify) : ;;
  *) die "invalid done condition '$DONE_MODE' (check|check+todo|check+verify|check+todo+verify)" ;;
esac

branch="$(git rev-parse --abbrev-ref HEAD)"
if [ "$ALLOW_MAIN" != 1 ] && { [ "$branch" = "main" ] || [ "$branch" = "master" ]; }; then
  die "refusing to loop on '$branch' — create a work branch first (git switch -c loop/topic) or pass --allow-main"
fi

TODO_FILE="$HARNESS_DIR/TODO.md"
BLOCKERS_FILE="$HARNESS_DIR/BLOCKERS.md"
LAST_CHECK="$STATE_DIR/last_check.txt"
LAST_VERIFY="$STATE_DIR/last_verify.txt"
GUARD="$BIN/guard.sh"

# verifier deliverable path: honor the role's `output:` frontmatter, like run-agent does
VERIFY_OUT=".harness/out/verifier.md"
VERIFIER_FILE="$HARNESS_DIR/agents/verifier.md"
if [ -f "$VERIFIER_FILE" ] && head -n 1 "$VERIFIER_FILE" | grep -q '^---[[:space:]]*$'; then
  vo="$(awk '/^---[[:space:]]*$/{f++; next} f==1' "$VERIFIER_FILE" \
    | sed -n -E 's/^output[[:space:]]*:[[:space:]]*//p' | head -n 1 \
    | sed -E 's/[[:space:]]+#.*$//' | sed -E 's/^"(.*)"$/\1/')"
  [ -n "$vo" ] && VERIFY_OUT="$vo"
fi
case "$VERIFY_OUT" in
  /*) : ;;
  *) VERIFY_OUT="$REPO_ROOT/$VERIFY_OUT" ;;
esac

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
rm -f "$LAST_CHECK" "$LAST_VERIFY"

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
      printf '\n## Check output from the previous iteration (snapshot — reference only)\n'
      printf 'This is a point-in-time snapshot. It may be stale or irrelevant to the item\n'
      printf 'you pick; verify against the current code before acting on it.\n```\n'
      tail -n 40 "$LAST_CHECK"
      printf '```\n'
    } >> "$ITER_PROMPT"
  fi
  if [ -s "$LAST_VERIFY" ]; then
    {
      printf '\n## Verifier findings from the previous iteration (must address)\n'
      printf 'An independent verifier blocked completion with these findings. Addressing\n'
      printf 'them IS your task for this iteration if TODO.md has no unchecked item.\n'
      printf 'Treat details as a snapshot — verify against the current code.\n```\n'
      cat "$LAST_VERIFY"
      printf '```\n'
    } >> "$ITER_PROMPT"
    rm -f "$LAST_VERIFY"   # inject once; the next verify run regenerates it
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

  # done? (a verify gate may veto)
  DONE_NOW=0
  VERIFY_FAILED=0
  if [ "$rc" = 0 ]; then
    base_done=1
    case "$DONE_MODE" in
      *todo*) [ "$(todo_left)" = 0 ] || base_done=0 ;;
    esac
    if [ "$base_done" = 1 ]; then
      case "$DONE_MODE" in
        *verify*)
          say "${C_DIM}── verify gate: spawning independent verifier ──${C_OFF}"
          rm -f "$VERIFY_OUT"
          vrc=0
          # forward --runner only when the user chose one explicitly — otherwise the
          # verifier role's own frontmatter runner (e.g. runner: codex) must win,
          # matching `make verify` behavior
          if [ "$RUNNER_EXPLICIT" = 1 ]; then
            HARNESS_RATE_EXEMPT=1 "$BIN/run-agent.sh" --runner "$RUNNER" --role verifier \
              --label "loop-verify-i$i" || vrc=$?
          else
            HARNESS_RATE_EXEMPT=1 "$BIN/run-agent.sh" --role verifier \
              --label "loop-verify-i$i" || vrc=$?
          fi
          verdict="$(tr -d '\r' < "$VERIFY_OUT" 2>/dev/null | grep -E '^VERDICT: (PASS|FAIL|PARTIAL)[[:space:]]*$' | tail -n 1 | awk '{print $2}')"
          case "$verdict" in
            PASS)
              DONE_NOW=1
              ;;
            PARTIAL)
              STOP_REASON="verifier returned PARTIAL (environmental limitation — needs a human)"
              break
              ;;
            FAIL)
              err "verifier FAIL — findings feed into the next iteration"
              tail -n 60 "$VERIFY_OUT" > "$LAST_VERIFY" 2>/dev/null || :
              VERIFY_FAILED=1
              ;;
            *)
              if [ ! -s "$VERIFY_OUT" ]; then
                STOP_REASON="verify gate could not run (verifier exit $vrc, no output — check agents_enabled / runner / agents/verifier.md)"
                break
              fi
              warn "verifier produced no parseable VERDICT line — treating as FAIL"
              tail -n 60 "$VERIFY_OUT" > "$LAST_VERIFY" 2>/dev/null || :
              VERIFY_FAILED=1
              ;;
          esac
          ;;
        *)
          DONE_NOW=1
          ;;
      esac
    fi
  fi
  if [ "$DONE_NOW" = 1 ]; then
    say ""
    done_note="check passing"
    case "$DONE_MODE" in *todo*) done_note="$done_note, TODO empty";; esac
    case "$DONE_MODE" in *verify*) done_note="$done_note, verifier PASS";; esac
    ok "loop complete after $i iteration(s) — $done_note"
    exit 0
  fi

  # agent asked for a human?
  if [ "$(blocker_count)" -gt "$bl_before" ]; then
    STOP_REASON="agent recorded a new blocker in .harness/BLOCKERS.md"
    break
  fi

  # guard streaks: a verifier FAIL counts as the failing signal for this iteration
  if [ "$VERIFY_FAILED" = 1 ]; then
    guard_rc=1; guard_out="$LAST_VERIFY"
  else
    guard_rc="$rc"; guard_out="$LAST_CHECK"
  fi
  if ! "$GUARD" post "$guard_rc" "$guard_out"; then
    STOP_REASON="$(cat "$STATE_DIR/stop_reason.txt" 2>/dev/null || echo "guard stop")"
    [ "$VERIFY_FAILED" = 1 ] && STOP_REASON="$STOP_REASON (failing signal: verifier findings, not make check)"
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
  if [ -s "$LAST_VERIFY" ]; then
    printf -- '- last verifier findings:\n\n```\n'
    tail -n 20 "$LAST_VERIFY"
    printf '```\n'
  fi
} >> "$BLOCKERS_FILE"

err "loop stopped: $STOP_REASON"
say "→ recorded in .harness/BLOCKERS.md — resolve it, then rerun the loop. Logs: .harness/logs/"
exit 1
