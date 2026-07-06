You are reviewing the current changes in this repository as an independent reviewer —
assume you did NOT write them, and scrutinize accordingly.

Diff to review: `git diff main...HEAD` (fall back to `git diff HEAD` if there is no
branch diff, then `git diff` for unstaged work).

Look for, in priority order:
1. Correctness bugs — broken edge cases, wrong logic, race conditions. For each,
   give a concrete failure scenario (input/state → wrong result).
2. Violations of AGENTS.md conventions.
3. Missing or weakened test coverage for the changed behavior.

Write findings to `.harness/REVIEW.md` as a markdown list, most severe first, each
with `file:line` and the failure scenario. If after genuine scrutiny nothing is
wrong, write exactly that. Do NOT fix any code — report only.
