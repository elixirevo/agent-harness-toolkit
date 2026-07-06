#!/usr/bin/env bash
# Shared helpers for harness scripts. Sourced, not executed.
# Layout assumption: this file lives in <repo>/.harness/bin/lib.sh

_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARNESS_DIR="$(cd "$_LIB_DIR/.." && pwd)"
REPO_ROOT="$(cd "$HARNESS_DIR/.." && pwd)"
CONFIG_FILE="$HARNESS_DIR/harness.yaml"
LOGS_DIR="$HARNESS_DIR/logs"
STATE_DIR="$HARNESS_DIR/state"

mkdir -p "$LOGS_DIR" "$STATE_DIR"

if [ -t 1 ]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YLW=$'\033[33m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
  C_RED=""; C_GRN=""; C_YLW=""; C_DIM=""; C_OFF=""
fi

say()  { printf '%s\n' "$*"; }
ok()   { printf '%s✓%s %s\n' "$C_GRN" "$C_OFF" "$*"; }
warn() { printf '%s!%s %s\n' "$C_YLW" "$C_OFF" "$*" >&2; }
err()  { printf '%s✗%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; }
die()  { err "$*"; exit 1; }

# cfg <key> [default] — flat "key: value" lookup in .harness/harness.yaml
cfg() {
  local key="$1" def="${2:-}" val=""
  if [ -f "$CONFIG_FILE" ]; then
    val="$(sed -n -E "s/^${key}[[:space:]]*:[[:space:]]*//p" "$CONFIG_FILE" | head -n 1 \
      | sed -E 's/[[:space:]]+#.*$//' | sed -E 's/^"(.*)"$/\1/' | sed -E "s/^'(.*)'\$/\1/")"
  fi
  if [ -n "$val" ]; then printf '%s' "$val"; else printf '%s' "$def"; fi
}

now_iso() { date '+%Y-%m-%dT%H:%M:%S'; }
now_id()  { date '+%Y%m%d-%H%M%S'; }

# JSON string (quoted, escaped) from stdin
json_str() {
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import json,sys; sys.stdout.write(json.dumps(sys.stdin.read()))'
  else
    printf '"%s"' "$(sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n\t' '  ')"
  fi
}

# hash stdin content (portable across macOS/Linux)
content_hash() {
  if command -v shasum >/dev/null 2>&1; then shasum | cut -d' ' -f1
  elif command -v sha1sum >/dev/null 2>&1; then sha1sum | cut -d' ' -f1
  else cksum | cut -d' ' -f1
  fi
}

# run_with_timeout <secs> <cmd...> — no-op wrapper when timeout(1) is unavailable
run_with_timeout() {
  local secs="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout "$secs" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$secs" "$@"
  else "$@"
  fi
}

require_git_repo() {
  git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1 \
    || die "not a git repository: $REPO_ROOT (loop/snapshot need git — run 'git init' first)"
}
