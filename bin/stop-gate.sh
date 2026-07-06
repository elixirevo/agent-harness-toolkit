#!/usr/bin/env bash
# Claude Code Stop hook: block ending the turn while `check` fails on a dirty tree.
# Silent (exit 0, no output) in every other case. Disable via harness.yaml `stop_gate: false`
# or env HARNESS_NO_STOP_GATE=1 (the loop sets this — the outer loop is the gate there).
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
cd "$REPO_ROOT"

[ -n "${HARNESS_NO_STOP_GATE:-}" ] && exit 0
[ "$(cfg stop_gate true)" = "true" ] || exit 0

INPUT="$(cat 2>/dev/null || true)"
# if we already blocked once this stop cycle, let it through (prevents infinite gating)
case "$INPUT" in
  *'"stop_hook_active":true'*|*'"stop_hook_active": true'*) exit 0 ;;
esac

git rev-parse --git-dir >/dev/null 2>&1 || exit 0
[ -n "$(git status --porcelain 2>/dev/null)" ] || exit 0  # clean tree → nothing to gate

OUT="$STATE_DIR/stop_gate_check.txt"
if run_with_timeout "$(cfg stop_gate_timeout 180)" "$HARNESS_DIR/bin/check.sh" > "$OUT" 2>&1; then
  exit 0
fi

REASON="harness stop-gate: 'make check' is failing with your uncommitted changes.
Fix the failures before finishing (or record why you are blocked in .harness/BLOCKERS.md).
Last check output:
$(tail -n 25 "$OUT")"

printf '{"decision":"block","reason":%s}\n' "$(printf '%s' "$REASON" | json_str)"
exit 0
