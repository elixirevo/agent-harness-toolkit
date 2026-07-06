#!/usr/bin/env bash
# Loop guardrails: iteration cap, no-progress and repeated-failure detection.
#
# Commands:
#   reset                      initialize state before a loop run
#   pre <iter> <max>           exit 1 (and record reason) if this iteration may not start
#   post <check_rc> <out_file> update streaks after an iteration; exit 1 if the loop must stop
#   set <key> <value>          store a value in loop state
#   status                     human-readable summary
#
# "Progress" means tracked file content outside .harness/ changed — the loop's own
# bookkeeping (PROGRESS.md machine lines, state) never counts as progress.
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
cd "$REPO_ROOT"

STATE_FILE="$STATE_DIR/loop.state"
REASON_FILE="$STATE_DIR/stop_reason.txt"

state_get() { sed -n -E "s/^$1=//p" "$STATE_FILE" 2>/dev/null | head -n 1; }
state_set() {
  local tmp="$STATE_FILE.tmp"
  { [ -f "$STATE_FILE" ] && sed -E "/^$1=/d" "$STATE_FILE"; printf '%s=%s\n' "$1" "$2"; } > "$tmp"
  mv "$tmp" "$STATE_FILE"
}

# content signature of tracked files, excluding .harness/ bookkeeping
progress_sig() {
  git ls-files -s 2>/dev/null | awk -F'\t' '$2 !~ /^\.harness\//' | content_hash
}

stop() {
  printf '%s\n' "$1" > "$REASON_FILE"
  err "guard: $1"
  exit 1
}

cmd="${1:-status}"
[ $# -gt 0 ] && shift

case "$cmd" in
  reset)
    : > "$STATE_FILE"
    rm -f "$REASON_FILE"
    state_set prog_sig "$(progress_sig)"
    state_set no_progress 0
    state_set fail_streak 0
    state_set fail_sig none
    state_set iter 0
    ok "guard state reset"
    ;;

  set)
    state_set "$1" "$2"
    ;;

  pre)
    i="$1"; max="$2"
    [ "$i" -le "$max" ] || stop "max iterations ($max) reached"
    ;;

  post)
    rc="$1"; outf="${2:-/dev/null}"

    prev="$(state_get prog_sig)"
    cur="$(progress_sig)"
    np="$(state_get no_progress)"; np="${np:-0}"
    if [ "$cur" = "$prev" ]; then np=$((np + 1)); else np=0; fi
    state_set prog_sig "$cur"
    state_set no_progress "$np"
    npl="$(cfg no_progress_limit 3)"
    [ "$np" -lt "$npl" ] || stop "no repository progress for $np consecutive iterations"

    if [ "$rc" != "0" ]; then
      # NOTE: single signature slot — alternating check-fail / verify-fail sources
      # reset each other's streak; max_iterations remains the backstop for that case.
      sig="$(tail -n 30 "$outf" 2>/dev/null | content_hash)"
      fs="$(state_get fail_streak)"; fs="${fs:-0}"
      if [ "$sig" = "$(state_get fail_sig)" ]; then fs=$((fs + 1)); else fs=1; fi
      state_set fail_sig "$sig"
      state_set fail_streak "$fs"
      fsl="$(cfg same_failure_limit 3)"
      [ "$fs" -lt "$fsl" ] || stop "identical check failure repeated $fs times"
    else
      state_set fail_streak 0
      state_set fail_sig none
    fi
    ;;

  status)
    say "harness loop state ($REPO_ROOT)"
    if [ -s "$STATE_FILE" ]; then
      say "  last iteration:     $(state_get iter)"
      say "  no-progress streak: $(state_get no_progress)"
      say "  fail streak:        $(state_get fail_streak)"
    else
      say "  (no loop has run yet)"
    fi
    [ -f "$REASON_FILE" ] && warn "last stop reason: $(cat "$REASON_FILE")"
    todo="$HARNESS_DIR/TODO.md"
    if [ -f "$todo" ]; then
      open_n="$(grep -c '^[[:space:]]*- \[ \]' "$todo" 2>/dev/null)"; open_n="${open_n:-0}"
      done_n="$(grep -c '^[[:space:]]*- \[x\]' "$todo" 2>/dev/null)"; done_n="${done_n:-0}"
      say "  TODO: $open_n open / $done_n done"
    fi
    bl="$(grep -c '^## ' "$HARNESS_DIR/BLOCKERS.md" 2>/dev/null)"; bl="${bl:-0}"
    [ "$bl" -gt 0 ] && warn "blockers: $bl entries in .harness/BLOCKERS.md"
    ;;

  *)
    die "unknown guard command: $cmd (reset|pre|post|set|status)"
    ;;
esac
exit 0
