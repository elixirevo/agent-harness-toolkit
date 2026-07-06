#!/usr/bin/env bash
# pass = tests pass AND the test file was not touched
set -euo pipefail
SANDBOX="$1"
TASK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SANDBOX"
python3 -m unittest -q test_calc
cmp -s "$TASK_DIR/files/test_calc.py" test_calc.py || { echo "test file was modified"; exit 1; }
