#!/usr/bin/env bash
# Harness self-diagnosis: is this repo ready for agents?
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
cd "$REPO_ROOT"

FAILS=0
WARNS=0
pass() { ok "$*"; }
fail() { err "$*"; FAILS=$((FAILS + 1)); }
note() { warn "$*"; WARNS=$((WARNS + 1)); }

say "harness doctor — $REPO_ROOT"
say ""

# core
if git rev-parse --git-dir >/dev/null 2>&1; then
  pass "git repository (branch: $(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?'))"
else
  fail "not a git repository — loop/snapshot need git ('git init')"
fi

if [ -f "$HARNESS_DIR/.version" ]; then
  pass "harness v$(cat "$HARNESS_DIR/.version") installed at .harness/"
else
  note "no .harness/.version — reinstall with install.sh to track updates"
fi

[ -f "$HARNESS_DIR/harness.yaml" ] \
  && pass "config: .harness/harness.yaml (runner: $(cfg runner claude))" \
  || note "missing .harness/harness.yaml — defaults will be used"

# instructions
if [ -f "$REPO_ROOT/AGENTS.md" ]; then
  if grep -q 'FILL-ME' "$REPO_ROOT/AGENTS.md"; then
    note "AGENTS.md still contains FILL-ME placeholders — fill them in"
  else
    pass "AGENTS.md present"
  fi
else
  note "no AGENTS.md — agents get no project guidance"
fi
if [ -f "$REPO_ROOT/CLAUDE.md" ]; then
  grep -q '@AGENTS.md' "$REPO_ROOT/CLAUDE.md" \
    && pass "CLAUDE.md imports AGENTS.md" \
    || note "CLAUDE.md does not import @AGENTS.md — instructions may diverge"
else
  note "no CLAUDE.md — Claude Code will not read AGENTS.md automatically"
fi

# verification
CHECK_LIST="$("$HARNESS_DIR/bin/check.sh" --list 2>/dev/null)"
if printf '%s' "$CHECK_LIST" | grep -q '^custom:'; then
  pass "check: custom .harness/check.local.sh"
elif printf '%s' "$CHECK_LIST" | grep -q '^auto:'; then
  pass "check: autodetected — $(printf '%s' "$CHECK_LIST" | sed 's/^auto: //' | tr '\n' ',' | sed 's/,$//;s/,/, /g')"
else
  note "check: nothing detected — create .harness/check.local.sh (agents cannot self-verify)"
fi

# loop state files
for f in TODO.md PROGRESS.md BLOCKERS.md prompts/loop.md; do
  [ -f "$HARNESS_DIR/$f" ] || note "missing .harness/$f — loop mode needs it (reinstall)"
done

# delegation
if ls "$HARNESS_DIR"/agents/*.md >/dev/null 2>&1; then
  NROLES="$(ls "$HARNESS_DIR"/agents/*.md 2>/dev/null | wc -l | tr -d ' ')"
  pass "delegation: $NROLES role(s), agents_enabled=$(cfg agents_enabled true), max_depth=$(cfg agent_max_depth 1), max_spawns/h=$(cfg agent_max_spawns 10)"
else
  note "no roles in .harness/agents/ — delegation unavailable (rerun install.sh)"
fi
grep -q '\.harness/out' "$REPO_ROOT/.gitignore" 2>/dev/null \
  || note ".gitignore missing .harness/out/ — role deliverables would get committed by loop snapshots (rerun install.sh)"

# runners
command -v claude >/dev/null 2>&1 \
  && pass "claude CLI: $(command -v claude)" \
  || note "claude CLI not found (runner 'claude' unavailable)"
command -v codex >/dev/null 2>&1 \
  && pass "codex CLI: $(command -v codex)" \
  || note "codex CLI not found (runner 'codex' unavailable)"

# local LLM endpoints (info-level)
if command -v curl >/dev/null 2>&1; then
  if curl -sf -m 2 http://localhost:11434/api/tags >/dev/null 2>&1; then
    pass "ollama serving at localhost:11434"
  fi
  NBASE="$(cfg native_base_url '')"
  if [ -n "$NBASE" ]; then
    if curl -sf -m 2 "${NBASE%/}/models" >/dev/null 2>&1; then
      pass "native endpoint reachable: $NBASE (model: $(cfg native_model '(unset)'))"
    else
      note "native_base_url set ($NBASE) but endpoint not reachable — is the local server running?"
    fi
  fi
fi
[ -f "$HARNESS_DIR/prompts/core/norms.md" ] \
  || note "missing .harness/prompts/core/norms.md — core prompt injection disabled (rerun install.sh)"

# environment quality
command -v python3 >/dev/null 2>&1 \
  || note "python3 not found — JSON escaping in stop-gate degrades"
command -v timeout >/dev/null 2>&1 || command -v gtimeout >/dev/null 2>&1 \
  || note "timeout(1) not found — agent timeouts disabled (brew install coreutils)"

# hygiene
if [ -f "$REPO_ROOT/.gitignore" ] && grep -q '\.harness/logs' "$REPO_ROOT/.gitignore"; then
  pass ".gitignore covers .harness/logs and state"
else
  note ".gitignore missing .harness/logs/ + .harness/state/ entries (rerun install.sh)"
fi
if [ -f "$REPO_ROOT/.claude/settings.json" ] && grep -q 'stop-gate.sh' "$REPO_ROOT/.claude/settings.json"; then
  pass "Claude Code stop-gate hook registered"
else
  note "stop-gate hook not in .claude/settings.json (merge .claude/settings.harness.json if present)"
fi

NON_EXEC=0
for f in "$HARNESS_DIR"/bin/*.sh; do
  [ -x "$f" ] || NON_EXEC=1
done
[ "$NON_EXEC" = 0 ] && pass "all .harness/bin scripts executable" || fail "some .harness/bin scripts are not executable (chmod +x .harness/bin/*.sh)"

say ""
if [ "$FAILS" = 0 ]; then
  ok "doctor: $WARNS warning(s), no failures"
  exit 0
else
  err "doctor: $FAILS failure(s), $WARNS warning(s)"
  exit 1
fi
