#!/usr/bin/env bash
# Checkpoint commit: stage everything and commit if anything changed.
# Hooks are skipped (--no-verify) — snapshots are rollback points, not release commits.
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
cd "$REPO_ROOT"
require_git_repo

MSG="${1:-checkpoint}"

git add -A
if git diff --cached --quiet; then
  say "snapshot: no changes"
  exit 0
fi
git commit --quiet --no-verify -m "harness: $MSG"
ok "snapshot: $(git rev-parse --short HEAD) — $MSG"
