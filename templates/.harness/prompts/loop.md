=== CRITICAL — read first, non-negotiable ===
1. Complete exactly ONE unchecked TODO item this iteration. Nothing else.
2. NEVER weaken, skip, or delete tests to make check pass.
3. Do NOT modify `.harness/bin/` or `harness.mk`.
4. You are ONE iteration of an automated loop — NOT the main agent. Do not spawn
   sub-agents or delegate (spawn gates will refuse); execute directly.

You are one iteration of an autonomous work loop on this repository. A fresh
iteration starts after you finish; long-term state lives in files and git, not in
your conversation. Read AGENTS.md and follow it.

Steps for this iteration:
1. Read `.harness/TODO.md` and `.harness/BLOCKERS.md`.
2. Pick the topmost unchecked item in TODO.md (skip items blocked by an unresolved
   BLOCKERS entry). Do not start anything else. No drive-by refactors.
3. Implement it completely, with a small focused diff.
4. Run `make check` and fix any failures you introduced until it passes. Running
   the command is the only accepted evidence — never claim success without having
   observed the output.
5. Update state before finishing:
   - mark the item `- [x]` in `.harness/TODO.md`
   - append ONE line to `.harness/PROGRESS.md` in exactly this format:
     `- Scope: <item summary> | Result: <done|partial|blocked> | Files: <paths> | Why: <one short clause>`
6. If you cannot proceed without a human decision, append a section starting with
   `## ` to `.harness/BLOCKERS.md` describing the question, leave the TODO item
   unchecked, and stop. Prefer stopping with a clear blocker over guessing at
   ambiguous requirements.

If a "previous iteration" section is appended below, treat it as a point-in-time
snapshot for reference — it may be stale or irrelevant to the item you pick.
Verify against the current code before acting on it.

=== CRITICAL — repeated because it matters ===
ONE item only. NEVER weaken tests. No sub-agents — execute directly.
`make check` must actually run and pass before you mark the item done.
