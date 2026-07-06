#!/usr/bin/env bash
set -euo pipefail
SANDBOX="$1"
cd "$SANDBOX"

python3 - <<'PY'
from greetings import goodbye
assert goodbye("world") == "goodbye, world!", goodbye("world")
PY
python3 -m unittest -q
grep -q 'Greetings' README.md
if grep -q 'Gretings' README.md; then echo "typo still present"; exit 1; fi
if grep -q '^- \[ \]' .harness/TODO.md; then echo "TODO not finished"; exit 1; fi
