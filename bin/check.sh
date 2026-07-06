#!/usr/bin/env bash
# Single verification entrypoint. Exit 0 == everything passed.
# Custom checks: create an executable .harness/check.local.sh — it replaces autodetection.
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
cd "$REPO_ROOT"

LIST_ONLY=0
case "${1:-}" in
  --list) LIST_ONLY=1 ;;
  -h|--help)
    say "Usage: check.sh [--list]"
    say "  Runs every detected lint/type/test suite. --list only shows what would run."
    say "  Override autodetection with an executable .harness/check.local.sh"
    exit 0 ;;
esac

if [ -x "$HARNESS_DIR/check.local.sh" ]; then
  if [ "$LIST_ONLY" = 1 ]; then say "custom: .harness/check.local.sh"; exit 0; fi
  exec "$HARNESS_DIR/check.local.sh"
fi

FAILED=0
DETECTED=0

suite() { # suite <name> <cmd...>
  local name="$1"; shift
  DETECTED=1
  if [ "$LIST_ONLY" = 1 ]; then say "auto: $name"; return 0; fi
  say "${C_DIM}── ${name}${C_OFF}"
  if "$@"; then
    ok "$name"
  else
    err "$name (exit $?)"
    FAILED=1
  fi
}

# --- node ---------------------------------------------------------------
if [ -f package.json ]; then
  PM=npm
  [ -f yarn.lock ] && PM=yarn
  [ -f pnpm-lock.yaml ] && PM=pnpm
  { [ -f bun.lockb ] || [ -f bun.lock ]; } && PM=bun
  has_script() { grep -Eq "\"$1\"[[:space:]]*:" package.json; }
  if has_script check; then
    suite "$PM run check" "$PM" run check
  else
    if has_script lint; then suite "$PM run lint" "$PM" run lint; fi
    if has_script typecheck; then suite "$PM run typecheck" "$PM" run typecheck; fi
    if has_script test; then suite "$PM run test" "$PM" run test; fi
  fi
fi

# --- python -------------------------------------------------------------
if [ -f pyproject.toml ] || [ -f setup.py ] || [ -f setup.cfg ] || [ -f requirements.txt ]; then
  if command -v ruff >/dev/null 2>&1; then
    suite "ruff check" ruff check .
  fi
  if python3 -c 'import pytest' >/dev/null 2>&1; then
    suite "pytest" python3 -m pytest -q
  elif ls test_*.py >/dev/null 2>&1 || ls tests/test_*.py >/dev/null 2>&1; then
    suite "unittest" python3 -m unittest -q
  fi
fi

# --- rust / go ----------------------------------------------------------
if [ -f Cargo.toml ]; then
  suite "cargo test" cargo test --quiet
fi
if [ -f go.mod ]; then
  suite "go vet" go vet ./...
  suite "go test" go test ./...
fi

if [ "$LIST_ONLY" = 1 ]; then
  [ "$DETECTED" = 1 ] || say "none"
  exit 0
fi
if [ "$DETECTED" = 0 ]; then
  warn "no checks detected — create .harness/check.local.sh (counts as PASS until then)"
  exit 0
fi
if [ "$FAILED" = 0 ]; then ok "all checks passed"; else err "check failed"; fi
exit "$FAILED"
