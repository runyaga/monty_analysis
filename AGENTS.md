# Working rules

- Keep `monty_analysis` optional for every `dart_monty` user.
- Keep this repository as its own work stream targeting `dart_monty` 0.160.0.
- Never add a dependency from `dart_monty` to `monty_analysis`.
- Use idiomatic Dart and preserve the direction from development tools to runtime APIs.
- Keep the Python checker check-only. Never execute user Python during analysis.
- Delegates do not commit or push. The coordinating agent follows the owner's explicit instructions on commits and pushes.
- Run Dart analysis and the relevant Dart and Python tests for code changes.
- Keep generated native binaries, caches, and build outputs out of git.

## Writing prose

These rules cover all prose for a person: chat, commits, PRs, docs, comments, plans and issue replies. Code follows its own syntax.

**Short and plain.** Write like Hemingway. One idea per sentence, 20 words or fewer. Common words, active verbs. No filler: "very", "really", "simply", "just", "actually".

**Literal.** Say what you mean. Write "a parameter worth varying", not "a dial worth turning".

**I, not we.** Write "I" in your own voice. "We" means a project's contributors.

**Sentence shape.** Make the subject a thing, not an action: "Nothing restores a deleted attachment". A relative clause's head noun is its subject: "fields missing from the record", not "a field the record lacks". Use one negation per clause. Write plain, checkable headings. Use no em dashes, semicolons, rhetorical questions or sales words.

**Say it and stop.** State what the thing does. Back a claim with `file:line` or a command and its output.

**No history.** Comments, docs, CHANGELOG entries and issue replies state the present rule. They carry no dates, "added by", "previously" or backstory. Rationale goes in the commit message or PR. Plans and notes are records and keep their dates.

**By artifact.**

- Issue reply: the decision, the reason in one or two sentences, the commands, the one next risk. Call a bug a bug.
- Ticket: the problem, its cost and the facts in the code. No design.
- Docs: what the thing is and does, for experienced developers.
- Comments: one line, present tense, what the code does. Write more only for a constraint that looks safe to remove.
- Commits and PRs: what changed and why.

**Check.** Read the prose apart from the code. Cut "was", "had been", "would otherwise", "-ing" subjects, em dashes and semicolons.
