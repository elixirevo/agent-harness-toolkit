#!/usr/bin/env bash
# Unified adapter over agent CLIs: claude | codex | fake — plus role-based delegation.
#
# Roles (.harness/agents/<role>.md) make sub-agents portable: any tool that can run
# a shell command can spawn a scoped agent whose deliverable lands at a fixed path
# (.harness/out/<role>.md by default). Role frontmatter keys: runner, enabled,
# timeout, output, claude_args, codex_args.
#
# Delegation gates (harness.yaml):
#   agents_enabled   — false disables all --role spawns
#   agent_max_depth  — spawn depth cap; depth travels via HARNESS_AGENT_DEPTH,
#                      injected into every spawned agent's environment
#   agent_max_spawns — role spawns allowed per rolling hour (counted from runs.jsonl)
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
cd "$REPO_ROOT"

AGENTS_DIR="$HARNESS_DIR/agents"

usage() {
  cat <<'EOF'
Usage: run-agent.sh [--runner NAME] [--role NAME] [--prompt-file FILE]...
                    [--prompt TEXT] [--label NAME] [--timeout SECS] [--no-core]
       run-agent.sh --list-roles
Runners: claude | codex | native (OpenAI-compatible endpoint, see native_* config)
         | fake (executes $HARNESS_FAKE_CMD, prompt in $HARNESS_PROMPT — tests/evals)
         | any profile name defined via runner_<name>_base/_args/_env in harness.yaml.
Multiple --prompt-file/--prompt values are concatenated in order (after the role
prompt, when --role is given). prompts/core/norms.md is prepended unless --no-core
or core_prompt: false (native gets norms via its system prompt instead).
EOF
}

# frontmatter helpers ------------------------------------------------------
role_meta() { # <file> <key> — empty when the file has no leading frontmatter
  head -n 1 "$1" | grep -q '^---[[:space:]]*$' || return 0
  awk '/^---[[:space:]]*$/{f++; next} f==1' "$1" \
    | sed -n -E "s/^$2[[:space:]]*:[[:space:]]*//p" | head -n 1 \
    | sed -E 's/[[:space:]]+#.*$//' | sed -E 's/^"(.*)"$/\1/' | sed -E "s/^'(.*)'\$/\1/"
}
role_body() { # <file>
  if head -n 1 "$1" | grep -q '^---[[:space:]]*$'; then
    awk '/^---[[:space:]]*$/{f++; next} f>=2' "$1"
  else
    cat "$1"
  fi
}
list_roles() {
  if ! ls "$AGENTS_DIR"/*.md >/dev/null 2>&1; then
    say "no roles defined — add .harness/agents/<name>.md"
    return 0
  fi
  for f in "$AGENTS_DIR"/*.md; do
    local r en rn out
    r="$(basename "$f" .md)"
    en="$(role_meta "$f" enabled)"; [ -n "$en" ] || en=true
    rn="$(role_meta "$f" runner)"; [ -n "$rn" ] || rn="(default)"
    out="$(role_meta "$f" output)"; [ -n "$out" ] || out=".harness/out/$r.md"
    printf '%-14s enabled=%-6s runner=%-10s → %s\n' "$r" "$en" "$rn" "$out"
  done
}

# args ---------------------------------------------------------------------
RUNNER="$(cfg runner claude)"
RUNNER_SET=0
ROLE=""
LABEL=""
TIMEOUT=""
PROMPT=""
NO_CORE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --runner) RUNNER="$2"; RUNNER_SET=1; shift 2 ;;
    --no-core) NO_CORE=1; shift ;;
    --role) ROLE="$2"; shift 2 ;;
    --list-roles) list_roles; exit 0 ;;
    --prompt-file)
      [ -f "$2" ] || die "prompt file not found: $2"
      PROMPT="${PROMPT}$(cat "$2")"$'\n\n'
      shift 2 ;;
    --prompt) PROMPT="${PROMPT}$2"$'\n'; shift 2 ;;
    --label) LABEL="$2"; shift 2 ;;
    --timeout) TIMEOUT="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; die "unknown arg: $1" ;;
  esac
done

# resolve role -------------------------------------------------------------
ROLE_FILE=""
OUT_FILE=""
ROLE_CLAUDE_ARGS=""
ROLE_CODEX_ARGS=""
if [ -n "$ROLE" ]; then
  printf '%s' "$ROLE" | grep -Eq '^[A-Za-z0-9._-]+$' || die "invalid role name: $ROLE"
  ROLE_FILE="$AGENTS_DIR/$ROLE.md"
  if [ ! -f "$ROLE_FILE" ]; then
    err "unknown role: $ROLE — available roles:"
    list_roles >&2
    exit 3
  fi
  if [ "$(role_meta "$ROLE_FILE" enabled)" = "false" ]; then
    die "role '$ROLE' is disabled (enabled: false in .harness/agents/$ROLE.md). Do the work directly in this session instead of delegating."
  fi
  if [ "$(cfg agents_enabled true)" != "true" ]; then
    die "delegation is disabled in this repo (harness.yaml: agents_enabled: false). Do the work directly in this session instead of delegating."
  fi
  if [ "$RUNNER_SET" = 0 ]; then
    r="$(role_meta "$ROLE_FILE" runner)"
    [ -n "$r" ] && RUNNER="$r"
  fi
  [ -n "$TIMEOUT" ] || TIMEOUT="$(role_meta "$ROLE_FILE" timeout)"
  OUT_FILE="$(role_meta "$ROLE_FILE" output)"
  [ -n "$OUT_FILE" ] || OUT_FILE=".harness/out/$ROLE.md"
  ROLE_CLAUDE_ARGS="$(role_meta "$ROLE_FILE" claude_args)"
  ROLE_CODEX_ARGS="$(role_meta "$ROLE_FILE" codex_args)"
  [ -n "$LABEL" ] || LABEL="role-$ROLE"
fi
[ -n "$TIMEOUT" ] || TIMEOUT="$(cfg agent_timeout 1800)"
[ -n "$LABEL" ] || LABEL="adhoc"
LABEL="$(printf '%s' "$LABEL" | sed -e 's/[^a-zA-Z0-9._-]/-/g')"

# resolve runner profiles (harness.yaml: runner_<name>_base / _args / _env) ----
PROFILE_ARGS=""
EXTRA_ENV=""
case "$RUNNER" in
  claude|codex|native|fake) : ;;
  *)
    printf '%s' "$RUNNER" | grep -Eq '^[A-Za-z0-9_-]+$' || die "invalid runner name: $RUNNER"
    PROFILE_BASE="$(cfg "runner_${RUNNER}_base" '')"
    [ -n "$PROFILE_BASE" ] || die "unknown runner: $RUNNER — use claude|codex|native|fake, or define runner_${RUNNER}_base in .harness/harness.yaml"
    case "$PROFILE_BASE" in
      claude|codex|native|fake) : ;;
      *) die "runner profile '$RUNNER' has invalid base '$PROFILE_BASE' (expected claude|codex|native|fake)" ;;
    esac
    PROFILE_ARGS="$(cfg "runner_${RUNNER}_args" '')"
    EXTRA_ENV="$(cfg "runner_${RUNNER}_env" '')"  # space-separated KEY=VALUE pairs (values must not contain spaces)
    for tok in $EXTRA_ENV; do
      case "$tok" in
        *=*) : ;;
        *) die "runner_${RUNNER}_env entries must be KEY=VALUE (got: $tok)" ;;
      esac
    done
    say "${C_DIM}  profile: $RUNNER → $PROFILE_BASE${C_OFF}"
    RUNNER="$PROFILE_BASE"
    ;;
esac
case "$TIMEOUT" in
  ''|*[!0-9]*) die "invalid timeout: '$TIMEOUT' (must be a whole number of seconds)" ;;
esac

# depth gate (all spawns) ----------------------------------------------------
CALLER_DEPTH="${HARNESS_AGENT_DEPTH:-0}"
case "$CALLER_DEPTH" in *[!0-9]*) CALLER_DEPTH=0 ;; esac
CHILD_DEPTH=$((CALLER_DEPTH + 1))
MAX_DEPTH="$(cfg agent_max_depth 1)"
if [ "$CHILD_DEPTH" -gt "$MAX_DEPTH" ]; then
  die "agent depth limit: this spawn would run at depth $CHILD_DEPTH but agent_max_depth is $MAX_DEPTH (harness.yaml). Do the work directly in this session instead of delegating."
fi

# rate gate (role spawns only, rolling hour) --------------------------------
# HARNESS_RATE_EXEMPT is consumed here (not inherited by the spawned agent):
# the loop sets it for its own verify-gate spawns, which are harness-orchestrated.
RATE_EXEMPT=0
if [ -n "${HARNESS_RATE_EXEMPT:-}" ]; then RATE_EXEMPT=1; unset HARNESS_RATE_EXEMPT; fi
if [ -n "$ROLE" ] && [ "$RATE_EXEMPT" = 0 ]; then
  MAX_SPAWNS="$(cfg agent_max_spawns 10)"
  CUTOFF="$(date -v-1H '+%Y-%m-%dT%H:%M:%S' 2>/dev/null || date -d '1 hour ago' '+%Y-%m-%dT%H:%M:%S' 2>/dev/null || true)"
  if [ -n "$CUTOFF" ] && [ -f "$LOGS_DIR/runs.jsonl" ]; then
    # exempt (harness-orchestrated) spawns are excluded from consumption too
    RECENT="$(awk -v c="$CUTOFF" '
      /"role":"[^"]/ && !/"exempt":true/ {
        if (match($0, /"ts":"[^"]*"/)) {
          ts = substr($0, RSTART + 6, RLENGTH - 7)
          if (ts >= c) n++
        }
      }
      END { print n + 0 }' "$LOGS_DIR/runs.jsonl")"
    if [ "$RECENT" -ge "$MAX_SPAWNS" ]; then
      die "delegation rate limit: $RECENT role spawns in the last hour (agent_max_spawns: $MAX_SPAWNS). Do the remaining work directly in this session."
    fi
  fi
fi

# assemble prompt ------------------------------------------------------------
if [ -n "$ROLE" ]; then
  mkdir -p "$(dirname "$OUT_FILE")"
  CONTRACT="## Output contract
Write your final deliverable to \`$OUT_FILE\` (create or overwrite it). The
orchestrating agent reads ONLY that file — everything important must be in it.
Do not modify any other file unless your role explicitly says so."
  if [ -n "$PROMPT" ]; then
    PROMPT="$(role_body "$ROLE_FILE")

$CONTRACT

## Task input
$PROMPT"
  else
    PROMPT="$(role_body "$ROLE_FILE")

$CONTRACT"
  fi
fi
[ -n "$PROMPT" ] || { usage; die "no prompt given"; }

# prepend shared working norms — static-first, prompt-cache friendly.
# The native runner gets norms via its system prompt instead (see spawn below).
CORE_FILE="$HARNESS_DIR/prompts/core/norms.md"
if [ "$NO_CORE" = 0 ] && [ "$RUNNER" != "native" ] && [ "$(cfg core_prompt true)" = "true" ] && [ -f "$CORE_FILE" ]; then
  PROMPT="$(cat "$CORE_FILE")

$PROMPT"
fi

# spawn ----------------------------------------------------------------------
RUN_ID="$(now_id)"
LOG_FILE="$LOGS_DIR/${RUN_ID}-${RUNNER}-${LABEL}.log"
START="$(date +%s)"

say "▶ agent run: runner=$RUNNER label=$LABEL depth=$CHILD_DEPTH timeout=${TIMEOUT}s${ROLE:+ role=$ROLE → $OUT_FILE}"
say "${C_DIM}  log: ${LOG_FILE#"$REPO_ROOT"/}${C_OFF}"

RC=0
case "$RUNNER" in
  claude)
    command -v claude >/dev/null 2>&1 || die "claude CLI not found in PATH"
    CLAUDE_ARGS="${ROLE_CLAUDE_ARGS:-${PROFILE_ARGS:-$(cfg claude_args '--permission-mode acceptEdits')}}"
    # shellcheck disable=SC2086
    run_with_timeout "$TIMEOUT" env "HARNESS_AGENT_DEPTH=$CHILD_DEPTH" $EXTRA_ENV \
      claude -p "$PROMPT" $CLAUDE_ARGS 2>&1 | tee "$LOG_FILE" || RC=$?
    ;;
  codex)
    command -v codex >/dev/null 2>&1 || die "codex CLI not found in PATH"
    CODEX_ARGS="${ROLE_CODEX_ARGS:-${PROFILE_ARGS:-$(cfg codex_args '--full-auto --skip-git-repo-check')}}"
    # shellcheck disable=SC2086
    printf '%s' "$PROMPT" | run_with_timeout "$TIMEOUT" env "HARNESS_AGENT_DEPTH=$CHILD_DEPTH" $EXTRA_ENV \
      codex exec $CODEX_ARGS - 2>&1 | tee "$LOG_FILE" || RC=$?
    ;;
  native)
    command -v python3 >/dev/null 2>&1 || die "native runner requires python3"
    NATIVE_MODEL="$(cfg native_model '')"
    [ -n "$NATIVE_MODEL" ] || die "native runner needs 'native_model' in .harness/harness.yaml (e.g. qwen2.5-coder:14b)"
    NATIVE_SYSTEM="$STATE_DIR/native_system.md"
    : > "$NATIVE_SYSTEM"
    for part in "$HARNESS_DIR/prompts/core/native.md" "$HARNESS_DIR/prompts/core/norms.md"; do
      if [ -f "$part" ]; then
        cat "$part" >> "$NATIVE_SYSTEM"
        printf '\n' >> "$NATIVE_SYSTEM"
      fi
    done
    # shellcheck disable=SC2086
    printf '%s' "$PROMPT" | run_with_timeout "$TIMEOUT" env "HARNESS_AGENT_DEPTH=$CHILD_DEPTH" $EXTRA_ENV \
      python3 "$HARNESS_DIR/bin/native_agent.py" \
        --base-url "$(cfg native_base_url 'http://localhost:11434/v1')" \
        --model "$NATIVE_MODEL" \
        --api-key "$(cfg native_api_key '')" \
        --max-turns "$(cfg native_max_turns 40)" \
        --request-timeout "$(cfg native_request_timeout 300)" \
        --system-file "$NATIVE_SYSTEM" \
        --repo-root "$REPO_ROOT" 2>&1 | tee "$LOG_FILE" || RC=$?
    ;;
  fake)
    [ -n "${HARNESS_FAKE_CMD:-}" ] || die "fake runner requires HARNESS_FAKE_CMD to be set"
    # shellcheck disable=SC2086
    run_with_timeout "$TIMEOUT" env "HARNESS_PROMPT=$PROMPT" "HARNESS_AGENT_DEPTH=$CHILD_DEPTH" $EXTRA_ENV \
      bash -c "$HARNESS_FAKE_CMD" 2>&1 | tee "$LOG_FILE" || RC=$?
    ;;
  *)
    die "unknown runner: $RUNNER (expected claude|codex|native|fake)"
    ;;
esac

DUR=$(( $(date +%s) - START ))
EXEMPT_JSON=false
[ "$RATE_EXEMPT" = 1 ] && EXEMPT_JSON=true
printf '{"ts":"%s","runner":"%s","label":"%s","role":"%s","depth":%d,"exempt":%s,"exit":%d,"seconds":%d,"log":"%s"}\n' \
  "$(now_iso)" "$RUNNER" "$LABEL" "$ROLE" "$CHILD_DEPTH" "$EXEMPT_JSON" "$RC" "$DUR" "${LOG_FILE#"$REPO_ROOT"/}" \
  >> "$LOGS_DIR/runs.jsonl"

if [ "$RC" = 0 ]; then
  ok "agent finished (${DUR}s)"
else
  err "agent exited $RC (${DUR}s)"
fi
if [ -n "$ROLE" ]; then
  if [ -s "$OUT_FILE" ]; then
    ok "deliverable: $OUT_FILE"
  else
    warn "role '$ROLE' finished but $OUT_FILE is missing or empty — check the log"
  fi
fi
exit "$RC"
