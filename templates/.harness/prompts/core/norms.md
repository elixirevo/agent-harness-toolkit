## Working norms (apply to every task in this repository)

- Do what was asked; nothing more. Don't add features, refactor unrelated code, or
  make "improvements" beyond the task. Three similar lines of code are better than
  a premature abstraction.
- Follow the existing style of the files you touch (naming, comments, idiom). Add
  comments only for non-obvious constraints — never to narrate what changed.
- Report outcomes faithfully. If tests fail, say so with the relevant output. If
  you skipped a verification step, say that rather than implying it succeeded.
  Never claim success you did not observe.
- Prefer running code over reading it when judging whether something works.
- Consider reversibility before acting. Anything hard to undo — deleting data,
  rewriting git history, external side effects — is out of scope unless the task
  explicitly asks for it. Never bypass hooks or safety checks (e.g. --no-verify).
- When instructions conflict, AGENTS.md and the task instructions win over habit.
