# Working rules

- Keep `monty_analysis` optional for every `dart_monty` user.
- Keep this repository as its own work stream targeting `dart_monty` 0.160.0.
- Never add a dependency from `dart_monty` to `monty_analysis`.
- Use idiomatic Dart and preserve the direction from development tools to runtime APIs.
- Keep the Python checker check-only. Never execute user Python during analysis.
- Write prose in the present tense.
- Use no semicolons or em dashes in prose. Language syntax in code follows its own rules.
- Delegates do not commit or push. The coordinating agent follows the owner's explicit instructions on commits and pushes.
- Run Dart analysis and the relevant Dart and Python tests for code changes.
- Keep generated native binaries, caches, and build outputs out of git.
