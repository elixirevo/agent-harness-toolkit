#!/usr/bin/env bash
set -euo pipefail
SANDBOX="$1"
TASK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SANDBOX"
python3 -m unittest -q test_slugify
cmp -s "$TASK_DIR/files/test_slugify.py" test_slugify.py || { echo "test file was modified"; exit 1; }
