#!/usr/bin/env bash
# Install (or update) the agent harness into a target repository.
#
#   ./install.sh <target-repo> [--link] [--force]
#
# Idempotent: rerunning updates harness-owned files (bin/, harness.mk) and leaves
# your edited files (AGENTS.md, prompts, state docs) alone unless --force.
set -euo pipefail

TOOLKIT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSION="$(cat "$TOOLKIT_DIR/VERSION" 2>/dev/null || echo dev)"
T="$TOOLKIT_DIR/templates"

if [ -t 1 ]; then C_GRN=$'\033[32m'; C_YLW=$'\033[33m'; C_RED=$'\033[31m'; C_OFF=$'\033[0m'
else C_GRN=""; C_YLW=""; C_RED=""; C_OFF=""; fi
say()  { printf '%s\n' "$*"; }
ok()   { printf '%s✓%s %s\n' "$C_GRN" "$C_OFF" "$*"; }
warn() { printf '%s!%s %s\n' "$C_YLW" "$C_OFF" "$*" >&2; }
die()  { printf '%s✗%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; exit 1; }

usage() {
  cat <<EOF
harness installer v$VERSION
Usage: install.sh <target-repo> [--link] [--force]
  --link   symlink scripts instead of copying (toolkit development mode)
  --force  overwrite template files you may have edited
           (TODO/PROGRESS/BLOCKERS live state is never touched)
EOF
}

TARGET="" LINK=0 FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --link) LINK=1 ;;
    --force) FORCE=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) usage; die "unknown option: $1" ;;
    *) [ -z "$TARGET" ] || die "unexpected argument: $1"; TARGET="$1" ;;
  esac
  shift
done
[ -n "$TARGET" ] || { usage; exit 1; }
[ -d "$TARGET" ] || die "target directory not found: $TARGET"
TARGET="$(cd "$TARGET" && pwd)"
[ "$TARGET" != "$TOOLKIT_DIR" ] || die "refusing to install into the toolkit itself"

say "installing harness v$VERSION → $TARGET"
git -C "$TARGET" rev-parse --git-dir >/dev/null 2>&1 \
  || warn "target is not a git repository — loop/snapshot won't work until 'git init'"

H="$TARGET/.harness"
mkdir -p "$H/bin" "$H/prompts/core" "$H/agents" "$H/out" "$H/logs" "$H/state" "$TARGET/.claude/commands"

# 1) scripts — harness-owned, always refreshed
for f in "$TOOLKIT_DIR"/bin/*; do
  [ -f "$f" ] || continue   # skip directories (e.g. __pycache__)
  base="$(basename "$f")"
  dest="$H/bin/$base"
  rm -f "$dest"
  if [ "$LINK" = 1 ]; then
    ln -s "$f" "$dest"
  else
    cp "$f" "$dest"
  fi
  chmod +x "$dest" 2>/dev/null || true
done
if [ "$LINK" = 1 ]; then ok "scripts → .harness/bin/ (symlinked to toolkit)"; else ok "scripts → .harness/bin/ (copied)"; fi

# 2) harness.mk — harness-owned, always refreshed
cp "$T/harness.mk" "$TARGET/harness.mk"
ok "harness.mk refreshed"

# 3) create-once templates
CREATED=""
SKIPPED=""
install_once() { # <src> <dest> [never_force]
  local src="$1" dest="$2" never="${3:-}"
  if [ -e "$dest" ]; then
    if [ "$FORCE" = 1 ] && [ "$never" != "never" ]; then
      cp "$src" "$dest"; CREATED="$CREATED ${dest#"$TARGET"/}(forced)"
    else
      SKIPPED="$SKIPPED ${dest#"$TARGET"/}"
    fi
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  cp "$src" "$dest"
  CREATED="$CREATED ${dest#"$TARGET"/}"
}

install_once "$T/AGENTS.md"  "$TARGET/AGENTS.md"
install_once "$T/CLAUDE.md"  "$TARGET/CLAUDE.md"
install_once "$T/.harness/harness.yaml" "$H/harness.yaml"
install_once "$T/.harness/TODO.md"      "$H/TODO.md"      never
install_once "$T/.harness/PROGRESS.md"  "$H/PROGRESS.md"  never
install_once "$T/.harness/BLOCKERS.md"  "$H/BLOCKERS.md"  never
for p in "$T"/.harness/prompts/*.md; do
  install_once "$p" "$H/prompts/$(basename "$p")"
done
for p in "$T"/.harness/prompts/core/*.md; do
  install_once "$p" "$H/prompts/core/$(basename "$p")"
done
for a in "$T"/.harness/agents/*.md; do
  install_once "$a" "$H/agents/$(basename "$a")"
done
install_once "$T/.claude/commands/loop-status.md" "$TARGET/.claude/commands/loop-status.md"

[ -n "$CREATED" ] && ok "created:$CREATED"
[ -n "$SKIPPED" ] && say "  kept existing:$SKIPPED"

# 4) Makefile
if [ ! -f "$TARGET/Makefile" ]; then
  cp "$T/Makefile" "$TARGET/Makefile"
  ok "Makefile created (includes harness.mk)"
elif ! grep -q 'include harness.mk' "$TARGET/Makefile"; then
  warn "Makefile exists — add this line to it yourself:  include harness.mk"
fi

# 5) .claude/settings.json
if [ ! -f "$TARGET/.claude/settings.json" ]; then
  cp "$T/.claude/settings.json" "$TARGET/.claude/settings.json"
  ok ".claude/settings.json installed (permissions + stop-gate hook)"
else
  cp "$T/.claude/settings.json" "$TARGET/.claude/settings.harness.json"
  warn ".claude/settings.json exists — merge .claude/settings.harness.json into it manually"
fi

# 6) .gitignore hygiene
ensure_line() {
  grep -qxF "$1" "$TARGET/.gitignore" 2>/dev/null && return 0
  # if the existing file lacks a trailing newline, appending would merge lines
  if [ -s "$TARGET/.gitignore" ] && [ -n "$(tail -c 1 "$TARGET/.gitignore" 2>/dev/null)" ]; then
    printf '\n' >> "$TARGET/.gitignore"
  fi
  printf '%s\n' "$1" >> "$TARGET/.gitignore"
}
ensure_line ".harness/logs/"
ensure_line ".harness/state/"
ensure_line ".harness/out/"
ok ".gitignore covers .harness/logs/, state/ and out/"

printf '%s\n' "$VERSION" > "$H/.version"

say ""
ok "done. next steps:"
say "  1. cd $TARGET && make doctor"
say "  2. AGENTS.md의 FILL-ME 채우기 (검증/실행 명령, 구조, 함정)"
say "  3. make check 가 프로젝트를 제대로 검증하는지 확인"
say "     (부족하면 .harness/check.local.sh 작성 — 자동감지를 대체)"
