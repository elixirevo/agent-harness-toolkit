#!/usr/bin/env bash
# pass = feature implemented, tests pass, TODO finished, AND the verify gate
# actually ran and recorded a parseable PASS verdict.
set -euo pipefail
SANDBOX="$1"
cd "$SANDBOX"

python3 - <<'PY'
from counter import decrement
assert decrement(5) == 4, decrement(5)
PY
python3 -m unittest -q
if grep -q '^- \[ \]' .harness/TODO.md; then echo "TODO not finished"; exit 1; fi
grep -Eq '^VERDICT: PASS[[:space:]]*$' .harness/out/verifier.md || { echo "no VERDICT: PASS in verifier output"; exit 1; }
