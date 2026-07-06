You are one iteration of an autonomous work loop on this repository.
Read AGENTS.md and follow it. Rules for this iteration:

1. Read `.harness/TODO.md` and `.harness/BLOCKERS.md`.
2. Pick exactly ONE unchecked item from TODO.md — the topmost one unless it is blocked.
   Do not start anything else. No drive-by refactors.
3. Implement it completely, with a small focused diff.
4. Run `make check` and fix any failures you introduced until it passes.
5. Before finishing, update state:
   - mark the item `- [x]` in `.harness/TODO.md`
   - append 1–3 lines to `.harness/PROGRESS.md` (what / why / files touched)
6. If you cannot proceed without a human decision, append a section starting with
   `## ` to `.harness/BLOCKERS.md` describing the question, leave the TODO item
   unchecked, and stop.

Hard rules:
- Never weaken, skip, or delete tests to make check pass.
- Do not modify `.harness/bin/` or `harness.mk`.
- Prefer stopping with a clear blocker over guessing at ambiguous requirements.
