# Seed log

Date: 2026-12-04

## Scope and provenance

This repository is an independent optional development tool work stream for
`dart_monty` 0.160.0. The owner supplies this decision and points to
[dart_monty2 issue #915](https://github.com/runyaga/dart_monty2/issues/915).
No dependency points from `dart_monty` to this package.
No commit or push occurs during this seed.

The source checkout at `/Users/runyaga/dev/dart_monty2` supplies git objects
through read-only git commands. The source refs resolve to these commits.

| Ref | Commit |
| --- | --- |
| `origin/experiments/exp28-main` | `2ccf133e2392bfa4752bf3e7e461e658ecdfcd87` |
| `origin/experiments/exp27a-v2-main` | `27eea5bf29f2ff8ce3b6124dfecdcb66fa39c0a0` |

The package baseline is
`packages/monty_analysis@2ccf133e2392bfa4752bf3e7e461e658ecdfcd87`.
The literal rule and bridge come from
`packages/monty_analysis/lib/src/literal_check@27eea5bf29f2ff8ce3b6124dfecdcb66fa39c0a0`.
The native wrapper, both Cargo locks, toolchain, build script and manifest come
from `packages/monty_analysis/native/check_only@27eea5bf29f2ff8ce3b6124dfecdcb66fa39c0a0`.
The local build regenerates `assets.json` for its local executable.

The factory knowledge queries are `monty_analysis optional 0.160.0` and
`915 literal check hostgen`. No prior decision found for the current standalone
0.160.0 boundary. The relevant indexed memory has an mtime of 2026-12-04 and
contains older, conflicting 0.150.0 sequencing. It provides no commit-addressed
current standalone decision. The owner's explicit task controls this seed.

## Cross-ref merges

The comparison command is
`git -C /Users/runyaga/dev/dart_monty2 diff origin/experiments/exp27a-v2-main origin/experiments/exp28-main -- packages/monty_analysis`.
It exits 0. The complete diff is available during this session at
`/tmp/monty_analysis-source.diff`.

- `lib/src/hostgen/emit.py` stays byte-identical to exp28. The diff adds the
  port to the main types, runtime declarations, class exposure, async result
  handling and agreement probes. No exp27a-only literal checker dependency
  requires an emitter change.
- `plugin/lib/main.dart` starts from exp28 and restores the exp27a
  `PythonLiterals` import and registration, including package configuration,
  driver URI and native manifest URI. The rest of the plugin is identical
  across the refs. The resulting file also equals exp27a byte for byte.
- The literal checker and native directories return in full from exp27a.
  Exp28 removes these directories and supplies no replacement to merge.

## Standalone adjustments

- Root and plugin package versions are `0.160.0-dev.1`.
- Root `pubspec.yaml` has no `resolution: workspace`.
- `plugin/pubspec.yaml` keeps `monty_analysis: {path: ..}`, which already
  resolves to this repository root. Every existing dependency constraint stays
  unchanged. The root adds only the development test dependency `test: ^1.33.0`.
- Root and plugin dependency resolutions remain separate. Root resolves
  analyzer 14.7.0 within the inherited range. Plugin keeps analyzer 14.3.0
  and analysis_server_plugin 0.3.22. Both lockfiles are present.
- No Dart source imports a dart_monty2-internal path. The
  `package:dart_monty/` strings identify resolved runtime API elements and do
  not import runtime internals. Generated bindings reference consumer runtime
  APIs through the consumer library.
- `test/test_emit.py` originally reaches outside the package to
  `experiments/exp28/ci/lane_d_generate.py`. That script imports the emitter
  through `packages/monty_analysis` and reads the exp28 name fixture plus an
  unrelated exp19 XML stub at module import time. The local test uses
  `test/fixtures/lane_d_generate.py` with package-relative paths and the same
  generation job. The unused XML job and experiment CLI are absent.
- `test/fixtures/lane_d_names.pyi` and `native_lane_d_test.g.dart` come from
  `experiments/exp28@2ccf133e2392bfa4752bf3e7e461e658ecdfcd87` unchanged.
  The test still checks two hash seeds and compares to the original golden.
  Its formatting subprocess suppresses telemetry.
- Analyzer excludes `test/fixtures/**` because the generated golden is test
  data with a `part of` directive for an experiment library.
- README explains each tool, local development dependency setup, plugin setup,
  native provisioning and optional use. AGENTS records the requested rules.
- Git ignores local checker binaries, Cargo output, Dart and Python caches,
  coverage and the raw validation transcripts under `.seed-validation/`.

## Validation

Host tools report Dart 3.14.0 on macos_arm64, Python 3.14.5, Cargo 1.99.0,
and Darwin arm64. Each version command exits 0.

Every validation invocation appears below, including failed attempts and
repeated checks. The commands run at the repository root unless the directory
column says `plugin`. A temporary runner records command output and exits in
`.seed-validation/commands.jsonl`. That runner does not change command status.

| Directory | Command | Exit |
| --- | --- | --- |
| root | `dart pub get` | 1 |
| plugin | `dart pub get` | 1 |
| root | `python3 native/check_only/build.py --build` | 0 |
| root | `env DART_SUPPRESS_ANALYTICS=true dart pub get --offline` | 1 |
| root | `dart --suppress-analytics pub get --offline` | 0 |
| root | `python3 -m unittest discover -s test -p 'test_*.py' -v` | 1 |
| plugin | `dart --suppress-analytics pub get --offline` | 0 |
| root | `dart --suppress-analytics analyze --fatal-infos` | 0 |
| root | `dart --suppress-analytics test` | 0 |
| root | `dart --suppress-analytics format test/manifest_test.dart test/literal_offsets_test.dart test/native_checker_test.dart` | 0 |
| root | `python3 -m unittest discover -s test -p 'test_*.py' -v` | 0 |
| plugin | `dart --suppress-analytics analyze --fatal-infos` | 0 |
| root | `dart --suppress-analytics test` | 0 |
| root | `dart --suppress-analytics analyze --fatal-infos` | 0 |
| root | `dart --suppress-analytics format test/native_checker_test.dart` | 0 |
| root | `git diff --check` | 0 |
| root | `python3 -m unittest discover -s test -p 'test_*.py' -v` | 0 |
| root | `dart --suppress-analytics analyze --fatal-infos` | 0 |
| root | `dart --suppress-analytics test` | 0 |

The first online root `dart pub get` cannot reach pub.dev. Its exit also
includes a telemetry write restriction at
`/Users/runyaga/.dart-tool/dart-flutter-telemetry-session.json`.
The first plugin resolution obtains dependencies but exits 1 on that telemetry
write. `DART_SUPPRESS_ANALYTICS=true` does not prevent the same failure.
`--suppress-analytics` resolves the restriction. Offline resolution uses the
existing package cache and preserves all inherited constraints.

The first Python suite reaches its golden test but exits 1 because its
`dart format` subprocess hits the same telemetry restriction. Adding the
Dart global flag to the local fixture helper resolves it. A direct diagnostic
invocation of that helper also exits 1 on the same restriction.

The native build exits 0 and invokes these successful Cargo commands from
`native/check_only`, using absolute manifest and target paths in practice.

| Command | Exit |
| --- | --- |
| `cargo fetch --locked --manifest-path Cargo.toml` | 0 |
| `cargo fetch --locked --manifest-path comparison/Cargo.toml` | 0 |
| `cargo build --locked --release --target-dir target --message-format=json-render-diagnostics --manifest-path Cargo.toml` | 0 |

Both analyzer invocations report no issues. All seven Dart tests pass with
no native skip on this host. They check manifest freshness, escaped and
Unicode diagnostic mapping, clean checker results, type errors, global stubs,
and rejection of a mismatched native asset hash. A Python `raise` program
returns a clean check result without execution.

All five Python tests pass. The two hash-seed runs produce identical artifacts
and match the exp28 golden. The other emitter tests cover sync and async
callbacks, awaited container conversion and class exposure.

A byte comparison against git objects exits 0 and confirms 14 selected
hostgen, literal and native source files match their specified refs exactly.
The plugin comparison exits 0 and confirms the merge contains exactly the
restored exp27a registration. Fixture bytes match exp28 through the golden test.
`git diff --check` exits 0, though the new files remain untracked as requested.

An inspection of `experiments/exp27a/analysis_options.yaml` via `git show`
returns 128 because that path does not exist. The plugin setup example instead
comes from `experiments/exp27a/ci/verify.py` at the exp27a commit.
An initial local shell test-file creation attempt runs in `plugin` and reports
two absent `test/` paths. The files are then created at the repository root.
A shell glob lookup for telemetry sources exits 0 overall but reports an absent
`/opt/homebrew/share/dart*` glob. No source changes depend on that lookup.

Only macOS arm64 native behavior is exercised here. This seed does not run
consumer runtime tests against a published dart_monty 0.160.0 release.

## 2026-12-05 A5 hosted packages

Both packages target 0.160.0 with hosted dependencies and repository metadata.
The plugin uses an unpublished parent-path override for development.
Neither package depends on dart_monty.
The root exports the hostgen executable for global activation.
Archives exclude native sources, native assets, hooks, caches, tests, overrides, and lockfiles.
The root archive also contains the plugin's source and package documentation.
Pub applies ancestor ignore rules to nested packages, so excluding plugin/ hides its own publication files.

The owner must confirm the MIT license choice before publication.
The draft license text matches packages/dart_monty/LICENSE@65fbfebd1623d3f570b061a1cd8396c260fc2699 in dart_monty2.
The metadata uses the origin URL, https://github.com/runyaga/monty_analysis, and the requested 0.160.0 versions.
The repository needs public visibility before release, per the supplied handoff.

The knowledge search uses two queries: monty_analysis hosted packages native checker distribution, and monty_analysis license repository version 0.160.0.
The optional-tool and coordinated-release rules come from dart_monty2/docs/adr/NNNN-host-callable-declarations.md@65fbfebd1623d3f570b061a1cd8396c260fc2699.
No prior decision found for this repository's license.

| Directory | Command | Exit and result |
| --- | --- | --- |
| root | `dart --suppress-analytics pub get` | 0 |
| plugin | `dart --suppress-analytics pub get` | 0, parent-path override |
| root | `dart --suppress-analytics analyze` | 0, no issues |
| plugin | `dart --suppress-analytics analyze` | 0, no issues |
| root | `dart --suppress-analytics test` | 0, 8 pass, 1 native checker skip |
| plugin | `dart --suppress-analytics test` | 0, 36 pass |
| root | `python3 -m unittest discover -s test -p 'test_*.py' -v` | 0, 5 pass |
| root | `dart --suppress-analytics format tool/check_packages.dart` | 0 |
| root | `dart --suppress-analytics run tool/check_packages.dart` | 0, both package file sets pass |
| root worktree | `dart --suppress-analytics pub publish --dry-run` | 65, modified-file warning |
| plugin worktree | `dart --suppress-analytics pub publish --dry-run` | 65, modified-file and entrypoint-name warnings, override hint |
| staged root archive | `dart --suppress-analytics pub publish --dry-run` | 0, hosted resolution, no warnings |
| staged plugin archive | `dart --suppress-analytics pub publish --dry-run` | 69, hosted monty_analysis absent |
| root | `git diff --check` | 0 |

The package script stages pub's listed files outside Git and excludes overrides.
It checks metadata, hosted constraints, required assets, and resolved runtime dependencies for native hooks.
It accepts the plugin's hosted failure only when pub reports the absent monty_analysis package.
It prints dry-run statuses and tails, with full logs in the system temporary directory.

Root staged dry-run tail:

```text
Total compressed archive size: 25 KB.
The server may enforce additional checks.

Package has 0 warnings.
```

Plugin staged dry-run tail:

```text
Resolving dependencies...
Because monty_analysis_plugin depends on monty_analysis any which doesn't exist (could not find package monty_analysis at https://pub.dev), version solving failed.
```

The plugin declares `monty_analysis: ^0.160.0`. The root package must reach pub.dev first.
Hosted installed-consumer proof remains blocked by that missing package.
The plugin requires lib/main.dart as its analyzer entrypoint, despite pub's library-name warning.
The worktree remains uncommitted, as requested. No package publish or tag command runs.

Initial dry runs report missing licenses and metadata before package preparation.
An initial root ignore rule hides the nested plugin's files from its dry run.
The final rules retain nested source files and preserve both publication file sets.
The dependency resolver changes plugin/pubspec.lock during checks. Its tracked bytes remain unchanged in the final diff.

## 2026-12-05 A5 review corrections

The lockfile statement above is incorrect.
The existing plugin lockfile diff changes monty_analysis from 0.160.0-dev.1 to 0.160.0.
This change belongs in the proposed commit because the local override resolves the parent package at 0.160.0.
Both archives exclude lockfiles.
This task leaves all changes uncommitted.

The root archive excludes plugin/ through the root .pubignore.
The checker rejects any plugin path in the root archive.
Pub's root file list contains 16 entries and no plugin paths.
Pub applies ancestor ignores when the plugin belongs to the parent Git repository.
The plugin worktree check sets GIT_CEILING_DIRECTORIES to the parent package directory.
This boundary excludes ancestor ignores from the plugin check.
The README includes the equivalent plugin dry-run command.
An unscoped plugin dry run reports a hidden pubspec and missing package documents.

The plugin keeps lib/main.dart as its analyzer entrypoint.
The named library exports MontyPlugin and plugin from main.dart.
Its dry run exits 0 with zero warnings and one override hint.
The library-name warning clears.

The cached analysis_server_plugin 0.3.22 pubspec pins analyzer to 14.3.0 at line 14.
It accepts no other analyzer version from the declared major-version range.
The plugin constraint is >=14.3.0 <14.3.1.
An exact pin triggers pub's tight-constraint warning, while this range produces zero warnings.
The framework's exact dependency still selects analyzer 14.3.0.
The root tool retains its wider analyzer constraint.

The plugin README states that the plugin depends on monty_analysis.
Applications need no runtime dependency on the plugin or monty_analysis.
Applications using dart_monty keep that runtime dependency.
The root README splits the two reported long sentences.

Every checked dry run requires exit 0 and an explicit zero-warning summary.
Worktree validation failures produce FAILED and exit 65.
An absent hosted monty_analysis produces BLOCKED_ON_PUBLISH and exit 69 when no other validation fails.
Validation failures take precedence over publish blockers.
Archive checks report their own status without claiming package validation passes.
Regression tests cover warnings, missing summaries, override hints, dependency failures, and exit-code precedence.
The checker suppresses analytics in child processes to prevent sandbox telemetry errors during pub's analyzer check.

The knowledge searches use these queries:

- monty_analysis hosted package validation publish G6
- monty_analysis analyzer plugin dependency constraints

No prior decision found for package validation statuses or analyzer constraints.
The supplied handoff remains the authority for G6's zero-exit hosted dry runs.

| Directory | Command | Exit and result |
| --- | --- | --- |
| plugin | `dart --suppress-analytics pub get` | 0, parent override at 0.160.0 |
| root | `dart --suppress-analytics analyze` | 0, no issues |
| plugin | `dart --suppress-analytics analyze` | 0, no issues |
| root | `dart --suppress-analytics test` | 0, 12 pass, 1 native checker skip |
| plugin | `dart --suppress-analytics test` | 0, 36 pass |
| root | `python3 -m unittest discover -s test -p 'test_*.py' -v` | 0, 5 pass |
| root | `dart --suppress-analytics run tool/check_packages.dart` | 65, root worktree warning and hosted plugin blocker |
| root worktree | `dart --suppress-analytics pub publish --dry-run` | 65, 1 modified-file warning |
| plugin worktree | `GIT_CEILING_DIRECTORIES="$PWD/.." dart --suppress-analytics pub publish --dry-run` | 0, 0 warnings, 1 override hint |
| staged root archive | `dart --suppress-analytics pub publish --dry-run` | 0, 0 warnings |
| staged plugin archive | `dart --suppress-analytics pub publish --dry-run` | 69, BLOCKED_ON_PUBLISH |

The checker supplies DASH__SUPPRESS_ANALYTICS=true to all dry runs in this table.
Full checker output: /tmp/a5-review-check-packages.log.
Full dry-run logs: the system temporary directory, named a5-<package>-dry-run.log and a5-<package>-hosted-dry-run.log.

Root worktree dry-run tail:

```text
The server may enforce additional checks.

Package has 1 warning.
```

Plugin worktree dry-run tail:

```text
The server may enforce additional checks.

Package has 0 warnings and 1 hint.
```

Root hosted archive dry-run tail:

```text
The server may enforce additional checks.

Package has 0 warnings.
```

Plugin hosted archive dry-run tail:

```text
Resolving dependencies...

Because monty_analysis_plugin depends on monty_analysis any which doesn't exist (could not find package monty_analysis at https://pub.dev), version solving failed.
```

G6 remains blocked until hosted monty_analysis resolves and both hosted dry runs exit 0.
The root worktree warning requires a clean release checkout.
No commit, publish, or tag command runs.

## 2026-12-05 A1 first surface group

The first group covers free functions and flat module declaration data with required scalar parameters.
It covers positional-only, positional-or-keyword, keyword-only, sync and async declarations.
Scalar descriptors retain canonical runtime representations, including Uint8List bytes and empty-record None.
Top-level shapes need no callbacks. Typed callback holders retain Python names and docs.
`emit_scalar_registration` owns the pending H5 registration boundary.

The decision source is `dart_monty2/docs/adr/NNNN-host-callable-declarations.md@65fbfebd1623d3f570b061a1cd8396c260fc2699`.
The public-runtime fixture uses that checkout through a dev-only path dependency.
No runtime export is missing for this group.

Later groups cover value defaults, recipe defaults, variadics, containers, unions, optionals, Literal and nominal codecs.
Jobs with deferred surfaces, aliases or capability restrictions retain the experimental emitter path.
The first group returns immutable declaration-holder maps until H5 supplies checked registration.
This fixture proves declaration data and typed callback behavior. It does not prove interpreter dispatch.

Commands and final results:

- `dart --suppress-analytics pub get`: exit 0, `Got dependencies!`.
- `cd plugin && dart --suppress-analytics pub get`: exit 0, `Got dependencies!`.
- `python3 -m unittest discover -s test -p 'test_emit.py' -v`: exit 0, `Ran 16 tests`, `OK`.
- `dart --suppress-analytics analyze --fatal-infos`: exit 0, `No issues found!`.
- `dart --suppress-analytics test`: exit 0, `00:21 +8 ~1: All tests passed!`.
- `cd plugin && dart --suppress-analytics test`: exit 0, `00:01 +36: All tests passed!`.
- `dart --suppress-analytics format test/fixtures/runtime_consumer/bin/probe.dart`: exit 0, formatted the fixture.
- `python3 test/fixtures/runtime_consumer/verify.py`: exit 0, with the following command results inside the fixture.
  - `dart --suppress-analytics pub get`: `Got dependencies!`.
  - `dart --suppress-analytics analyze --fatal-infos`: `No issues found!`.
  - `dart --suppress-analytics compile kernel bin/probe.dart -o .dart_tool/probe.dill`: compilation succeeds.
  - `dart .dart_tool/probe.dill`: `PASS: runtime shapes, callbacks, modules, and sync Future rejection`.
  - `dart --suppress-analytics analyze --format machine bin/reject_future.dart`: expected exit 3 and exactly one error.
    The error is `ARGUMENT_TYPE_NOT_ASSIGNABLE` for `Future<int> Function(_$SurfaceIdentityArgs)` versus its sync callback type.
    The verifier reports `PASS: analyzer rejects generated sync callback returning Future<int>` and removes the negative source.
- `git diff --check`: exit 0, no output.

The root Dart suite skips one native checker test because its generated native asset is absent.
Initial Dart commands hit restricted telemetry writes and missing package configuration.
Dependency setup and `--suppress-analytics` resolve the analysis and test commands.
The descriptor fixture uses kernel execution to avoid runtime package build hooks.
A manual fixture descriptor needs explicit generic arguments, as the runtime validates canonical parameter representations.
Generated parameters already carry those arguments.
All generated kernels, package caches and lockfiles remain ignored.
No commit or edit to dart_monty2 occurs in this task.


## A1 group 1 review fixes (2026-12-05)

The emitter constructs HostSignature and HostParameters before callbacks.
The registration boundary receives signatures, product adapters, parameters, docs and async flags.
Module declarations retain their name, documentation and immutable function map.
Aliases retain Python names and use mapped Dart names on the scalar path.
Mixed scalar and deferred jobs require separate Dart libraries.
Invalid module names fail before output writes.
The scalar path rejects object with guidance to use typing.Any.
The ADR assigns HostTypes.any to Any and defines no object descriptor.

Decision sources:

- Factory knowledge: dart_monty2/docs/adr/NNNN-host-callable-declarations.md@46f6f5539bf715b36841fa933d4481d7ab0f8291.
- Checkout: dart_monty2/docs/adr/NNNN-host-callable-declarations.md@308a89d716e08833a3254222aa421437e7be4880:103-111,147-165,475,681-685,728-730.
- Public API: dart_monty2/packages/dart_monty/lib/dart_monty.dart@308a89d716e08833a3254222aa421437e7be4880:59-74.
- Runtime builders: packages/dart_monty/lib/src/protocol/declarations/host_signature.dart:20-27 and host_parameters.dart:42-48.

The ADR requires binder-produced functions for HostBindings.
The checkout exposes builders, but lacks bindSync, bindAsync, HostCall and HostRecovery.
The generated declaration holders remain temporary until H5 exports those contracts.
H5 callback and registration changes belong in emit_scalar_registration.

The Python unittest suite runs verify.py through a subprocess.
Missing Dart or dart_monty2 produces an explicit skip reason.
The fixture uses a relative dependency and accepts DART_MONTY2_PATH for another checkout.
The verifier restores its temporary pubspec_overrides.yaml after dependency resolution.
Eight negative checks cover int, void, MontyValue and BigInt in functions and class forms.

Commands and final results:

- `git -C ~/dev/monty_analysis-a1g2 show bd1190c --stat`: inspected group 2 overlap.
- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0. Tail: `Ran 22 tests in 3.879s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: exit 0. Tail: `PASS: analyzer rejects generated sync callback returning Future<BigInt> (class)`.
- `dart analyze --fatal-infos`: analysis reports `No issues found!`, then telemetry access fails with exit 1.
- `dart test`: exit 1 from restricted telemetry file access.
- `cd plugin && dart test`: exit 1 from restricted telemetry file access.
- `dart --suppress-analytics analyze --fatal-infos`: exit 0. Tail: `No issues found!`.
- `dart --suppress-analytics test`: exit 0. Tail: `00:16 +8 ~1: All tests passed!`.
- `cd plugin && dart --suppress-analytics test`: exit 0. Tail: `00:01 +36: All tests passed!`.
- `DART_MONTY2_PATH=/nonexistent python3 -m unittest discover -s test -p 'test_emit.py' -k public_runtime_consumer -v`: exit 0, `OK (skipped=1)` with the checkout requirement.
- `/usr/bin/env PATH=/usr/bin:/bin /usr/bin/python3 test/fixtures/runtime_consumer/verify.py`: exit 0, `SKIP: runtime consumer requires dart on PATH`.
- `dart --suppress-analytics format test/fixtures/runtime_consumer/bin/probe.dart`: exit 0.
- `git diff --check`: exit 0, no output.

The root Dart suite skips its native checker test because the generated native asset is absent.
Group 2 needs registration-entry conflict resolution and Any annotations in its object fixtures during rebase.
The module fixture exposes its immutable map through functions.
This task creates no commit and edits no dart_monty2 files.

## A1 group 1 Python name validation (2026-12-05)

The emitter rejects Python keyword module names and sandbox module names before emission.
Function validation rejects Python keywords after AST identifier normalization, including synchronous and asynchronous declarations.
Errors identify the invalid name and explain how to choose a valid name.
The existing Dart name checks remain in place.
Regression tests cover module option locations, normalized keyword function names and sandbox module names.

README.md contains no sentence with "inherited".
Line 108 contains the Python unittest command, so README.md remains unchanged.

Commands and output tails:

- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0.
  Tail: `Ran 25 tests in 3.194s`, `OK`.
- `dart --suppress-analytics analyze --fatal-infos`: exit 0.
  Tail: `Analyzing monty_analysis-a1...`, `No issues found!`.
- `dart --suppress-analytics test`: exit 0.
  Tail: `00:16 +12 ~1: All tests passed!`.
  The native checker test skips because its native asset is absent.
- `git diff --check`: exit 0, no output.

This task creates no commit and edits no dart_monty2 files.

## A1 group 1 round-3 review fixes (2026-12-05)

All four findings receive fixes.
Parameter validation checks normalized AST names against Python identifier and hard keyword rules before emission.
Regression cases cover positional, positional-only, keyword-only, variadic, defaulted, synchronous and asynchronous parameters.

Scalar routing classifies annotations without descriptor validation or context changes.
Deferred signatures accept object regardless of parameter order.
Scalar descriptor emission rejects object at the first parameter in source order.
Regression tests check both deferred orders, context preservation and the first scalar error location.

The registration emitter owns the temporary declaration holder interface.
A boundary regression checks that shape emission contains no holder interface when registration returns no lines.
Both scalar goldens reflect the interface's new position.

None callbacks use () and Future<()>.
The negative analyzer checks reject Future<()> for synchronous callbacks in functions and class forms.
A regression checks generated synchronous and asynchronous None callback signatures.

Decision sources:

- dart_monty2/docs/adr/NNNN-host-callable-declarations.md@706444b0768faa00f962f30a7de39e0850bc0fb1 defines None as () and Any as MontyValue.
- dart_monty2/packages/dart_monty/docs/concepts/host-functions.md@706444b0768faa00f962f30a7de39e0850bc0fb1 requires valid Python parameter names.

Commands and output tails:

- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0.
  Tail: `Ran 29 tests in 3.173s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: exit 0.
  Tail: `PASS: analyzer rejects generated sync callback returning Future<BigInt> (class)`.
  None checks report `Future<()>` in both forms.
- `dart --suppress-analytics analyze --fatal-infos`: exit 0.
  Tail: `Analyzing monty_analysis-a1...`, `No issues found!`.
- `dart --suppress-analytics test`: exit 0.
  Tail: `00:15 +12 ~1: All tests passed!`.
  The native checker test skips because its native asset is absent.
- `git diff --check`: exit 0, no output.

This task creates no commit and edits no dart_monty2 files.

## A1 group 1 round-4 review fixes (2026-12-05)

Scalar factory callback parameters use a $ prefix to avoid shadowing imported Dart and runtime identifiers.
Both free-function and module fixtures compile and call Map, List and HostType callbacks.
Both scalar goldens match the generated output.
The negative analyzer snippet starts on a new line after the generated code.
Sandbox module names remain reserved for jobs that register a module.
Regression tests allow every sandbox name for inline scalar and deferred jobs.

Commands and output tails:

- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0.
  Tail: `Ran 30 tests in 3.056s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: exit 0.
  Tail: `PASS: analyzer rejects generated sync callback returning Future<BigInt> (class)`.
  Output: `PASS: Map, List, and HostType callbacks compile and run in both factories`.
- `dart --suppress-analytics analyze --fatal-infos`: exit 0.
  Tail: `Analyzing monty_analysis-a1...`, `No issues found!`.
- `dart --suppress-analytics test`: exit 0.
  Tail: `00:15 +12 ~1: All tests passed!`.
  The native checker test skips because its native asset is absent.
- `git diff --check`: exit 0, no output.

An initial overlapping pair of consumer runs shared temporary files and caused one Python suite failure.
The Python suite and standalone consumer pass when run sequentially.

Generated scalar factory callers must use prefixed labels, such as $greet.
This task creates no commit and edits no dart_monty2 files.

## A1 group 1 identifier collision policy (2026-12-05)

The identifier helper escapes Dart words, Object members, uppercase names, primitive type names, and codec type tokens with $.
Scalar factory callback parameters always use $.
Invalid identifiers require an explicit ASCII alias.
Ambiguous names in one Dart scope fail with MONTY_NAME_COLLISION and an alias hint.
Python descriptors retain source names.

Identifier sites and rules:

- Argument fields, Python class fields, and class-form methods use the helper's escape policy.
- Scalar callback parameters use the helper's forced $ prefix.
- Deferred callbacks and variadic decoder locals reject generator local collisions.
- Class member adapters reject collisions with existing free functions before insertion.
- Argument classes, declarations, shapes, signatures, decoders, unions, module holders, hosts, and factories use private _$ names.
- The helper checks final top-level names within each job and across jobs sharing a library.
- Supplement codec, integer, default, and alias members use the helper and track recipe owners.
- Fixed named record labels carry no Python identifiers. Positional records carry no names.
- The emitter produces no typedef declarations. The unused exception constant name generator is absent.

Factory knowledge: no prior decision found for identifier collision policy.

The generative test builds one .pyi from SDK types, runtime type declarations, language words, and adversarial spellings.
The runtime source scan includes public declarations beyond the exported API.
Each of 569 names appears in functions and class form, with inline and module factories.
Each output passes dart analyze --fatal-infos through verify.py and the Python unittest suite.
The scalar goldens include String, runtime_type, and to_string.
The lane D golden regenerates without a content change.
Deferred identifier sites have Python regression checks.
The runtime analyzer probes cover scalar declarations.
The operator == spelling cannot appear as a Python identifier. An alias with that spelling fails validation.

Commands and output tails:

- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0.
  Tail: `Ran 34 tests in 8.462s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: exit 0.
  Tail: `PASS: analyzer rejects generated sync callback returning Future<BigInt> (class)`.
- `dart --suppress-analytics analyze --fatal-infos`: exit 0.
  Tail: `Analyzing monty_analysis-a1...`, `No issues found!`.
- `dart --suppress-analytics test`: exit 0.
  Tail: `+12 ~1: All tests passed!`.
  The native checker test skips because its native asset is absent.
- `git diff --check`: exit 0, no output.

No commit. No dart_monty2 edits.

## A1 group 1 deferred and annotation identifiers (2026-12-05)

Deferred host and class locals use the identifier helper's ASCII alias.
Class-form methods escape override, deprecated, and pragma with $.
Python descriptors retain their source names.

The identifier probe covers 571 scalar names and concrete interface implementations with all three core annotations.
The deferred probe covers an aliased café class in both forms and factory modes.
The current runtime lacks deferred metadata APIs.
The deferred probe analyzes generated class locals in isolation and omits unsupported metadata.

Commands and output tails:

- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0.
  Tail: `Ran 34 tests in 11.002s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: exit 0.
  Tail: `PASS: analyzer rejects generated sync callback returning Future<BigInt> (class)`.
  Output includes four `PASS: aliased non-ASCII deferred class` cases.
- `dart --suppress-analytics analyze --fatal-infos`: exit 0.
  Tail: `Analyzing monty_analysis-a1...`, `No issues found!`.
- `dart --suppress-analytics test`: exit 0.
  Tail: `00:19 +12 ~1: All tests passed!`.
  The native checker test skips because its native asset is absent.
- `git diff --check`: exit 0, no output.

No commit. No dart_monty2 edits.
## 2026-12-05 A1 second surface group

Group 2 lowers value defaults, recipe defaults, `*args` and `**kwargs` for scalar free functions and flat modules.
The emitter keeps group 1 declaration holders and the single `emit_scalar_registration` boundary for H5.
Variadic metadata uses element descriptors. Callback products use typed lists and maps.
Value defaults use canonical Dart representations, including BigInt, Uint8List, empty-record None and tagged Any values.
Numeric defaults follow runtime widening rules and preserve negative zero and infinite float literals.
Portable int overflow and mismatched literal defaults fail with source locations.

The decision source is `dart_monty2/docs/adr/NNNN-host-callable-declarations.md@65fbfebd1623d3f570b061a1cd8396c260fc2699`.
Two factory-knowledge searches return this contract for recipe identity and variadic element descriptors.
The runtime source agrees with those rules. This group needs no missing public export.

Ellipsis and mutable defaults require typed `HostDefault<T>` supplement fields.
Callers supply `HostDefault.recipe` markers with stable IDs, versions and synchronous creators.
Generated shapes preserve those markers without calling creators.
Recipe shapes accept supplements and need no callbacks. Declaration holders construct those shapes once per holder.
Supplement name collisions fail during generation.
The consumer fixture checks recipe identity, metadata and zero creator calls during declaration construction.
The Python unittest suite invokes the public-runtime verifier and its sync Future rejection control.
Both group 1 goldens stay byte-identical.

Commands and results:

- `dart --suppress-analytics format test/fixtures/runtime_consumer/bin/probe.dart`: exit 0, `Formatted 1 file`.
- `python3 -m unittest discover -s test -p 'test*.py' -v`: exit 0, `Ran 29 tests in 1.657s`, `OK`.
- `dart --suppress-analytics analyze --fatal-infos`: exit 0, `No issues found!`.
- `dart --suppress-analytics test`: exit 0, `00:19 +8 ~1: All tests passed!`.
- `cd plugin && dart --suppress-analytics test`: exit 0, `00:01 +36: All tests passed!`.
- `python3 test/fixtures/runtime_consumer/verify.py`: exit 0.
  - `dart --suppress-analytics pub get`: `Got dependencies!`.
  - `dart --suppress-analytics analyze --fatal-infos`: `No issues found!`.
  - `dart --suppress-analytics compile kernel bin/probe.dart -o .dart_tool/probe.dill`: kernel compilation succeeds.
  - `dart .dart_tool/probe.dill`: `PASS: defaults, recipe identity, and variadics`.
  - The same probe reports `PASS: runtime shapes, callbacks, modules, and sync Future rejection`.
  - The negative analyzer control reports one `ARGUMENT_TYPE_NOT_ASSIGNABLE` for `Future<int> Function(_$SurfaceIdentityArgs)`.
  - The verifier reports `PASS: analyzer rejects generated sync callback returning Future<int>`.
- `git diff --check`: exit 0, no output.

The root Dart suite skips one native checker test because its generated native asset is absent.
The fixture requires the dev-only sibling runtime path and Dart SDK.
H5 registration, interpreter dispatch, checkout evaluation and restore remain outside this compile proof.
Later A1 groups cover container annotations, Literal, nominal codecs, unions, optionals and broader class surfaces.
Jobs with those surfaces retain the experimental path, including their defaults and variadics.
No commit or edit to dart_monty2 occurs in this task.


## 2026-12-05 A1 group 2 default fixes

Tagged integer defaults use MontyInt through ±2^53, inclusive, and MontyBigInt beyond that range.
The boundary matches MontyInt._exactIntLimit and MontyBigInt in the sibling runtime's monty_value_scalars.dart.
Scalar defaults check literal compatibility before creating recipe supplements.
Incompatible literals fail with a source location and advice to change the literal or parameter annotation.
Ellipsis recipes and mutable Any recipes remain valid.
Regression tests cover both signs below, at, and above the integer boundary.
Regression tests reject mutable and nested recipe defaults for incompatible scalar annotations before supplement creation.
Existing goldens remain byte-identical.

Commands and output tails:

- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0.
  Tail: `Ran 50 tests in 16.597s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: exit 0.
  Tail: `PASS: analyzer rejects generated sync callback returning Future<BigInt> (class)`.
  Error diagnostics are expected negative controls.
- `dart --suppress-analytics analyze --fatal-infos`: exit 0.
  Tail: `Analyzing monty_analysis-a1g2...`, `No issues found!`.
- `dart --suppress-analytics test`: exit 0.
  Tail: `00:15 +12 ~1: All tests passed!`.
  The native checker test skips because its generated native binary is absent.
- `git diff --check`: exit 0, no output.

No staging, commit, or edit to dart_monty2 occurs in this task.

## 2026-12-05 A1 group 3: recursive runtime types

Recursive descriptors cover nullable values, explicit HostOptional annotations, single-base Literals, lists, sets, maps and fixed tuples.
Optional[T] and T | None produce nullable descriptors. HostOptional[T] produces an omittable descriptor without a default.
Ellipsis defaults retain the typed recipe supplement contract. Container defaults, including fixed tuples, use recipes.
None defaults produce null for nullable descriptors. Non-nullable declarations reject None with an annotation suggestion.
Mixed-base Literals and variadic tuples fail generation with the ADR constraint and supported shape suggestions.
Constraint checks also cover jobs containing deferred unions. Routing preserves declaration state.
Registration remains behind emit_scalar_registration. General unions and nominal codecs retain the deferred path for group 4.

Decision source: dart_monty2/docs/adr/NNNN-host-callable-declarations.md@706444b0768faa00f962f30a7de39e0850bc0fb1.
The public runtime exports every descriptor name this group needs.
The runtime consumer covers both free functions and modules, nested types, omission, explicit null and recipe identity.
Identifier probes compile nested descriptors across SDK, runtime and language names.
Negative analyzer probes reject Future callbacks for every new synchronous return category in both callback forms.

Handwritten diff: 470 added lines and 24 removed lines, excluding generated goldens and this entry.
Generated goldens: 430 added lines across types.g.dart and types_module.g.dart.

Acceptance command output tails:

- `python3 -m unittest discover -s test -p 'test*.py'`: `Ran 60 tests in 31.261s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: `PASS: analyzer rejects generated sync callback returning Future<HostOptional<int>> (class)`.
- `dart --suppress-analytics analyze --fatal-infos`: `Analyzing monty_analysis-a1g3...`, `No issues found!`.
- `dart --suppress-analytics test`: `00:17 +12 ~1: All tests passed!`.
- `git diff --check`: exit 0, no output.

Plugin dependency resolution supplies the packages required by root analysis.
The Dart suite skips one native checker test because its generated native asset is absent.
The consumer proves declaration construction and compilation. H5 registration, dispatch, checkout evaluation and restore need later integration proof.
No commit, staging operation or dart_monty2 edit occurs in this task.

## 2026-12-05 A1 group 3 review fixes

Nested nullable annotations emit one nullable descriptor and one None annotation arm.
Recursive defaults enforce scalar integer bounds and reject integer conversions that overflow float.
Parameter integer policies apply at every container depth. BigInt defaults retain arbitrary integer magnitude.
HostOptional[T] rejects ellipsis defaults. Its diagnostic directs callers to remove the default and preserve omission.
Required positional parameters after omittable parameters fail generation with an ordering or keyword-only suggestion.
Bare tuple annotations fail generation with tuple[()] and fixed-element suggestions.

Decision source: dart_monty2/docs/adr/NNNN-host-callable-declarations.md@706444b0768faa00f962f30a7de39e0850bc0fb1.
The ADR defines an omittable parameter without a default. This generator rejects defaults on that surface.
The runtime ordering rule lives in packages/dart_monty/lib/src/protocol/declarations/host_declaration_validation.dart.

Python regressions cover all five findings, numeric boundaries, BigInt policies and valid positional ordering.
The consumer fixture compiles nested nullable int and container descriptors for free functions and modules.
Its checks assert canonical annotations and reject nested integer bounds and float overflow.
Both type goldens match the generated output.

Acceptance command output tails, all exit 0:

- `python3 -m unittest discover -s test -p 'test*.py'`: `Ran 69 tests in 20.980s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: `PASS: analyzer rejects generated sync callback returning Future<HostOptional<int>> (class)`.
- `dart --suppress-analytics analyze --fatal-infos`: `Analyzing monty_analysis-a1g3...`, `No issues found!`.
- `dart --suppress-analytics test`: `00:16 +12 ~1: All tests passed!`.
- `git diff --check`: exit 0, no output.

One native checker test skips because its generated native asset is absent.
A concurrent standalone consumer run collided with the Python suite's temporary files. The standalone rerun passes alone.
No staging, commit or dart_monty2 edit occurs in this task.

## 2026-12-05 A1 group 4 unions and nominal codecs

General unions emit HostTypes.union descriptors and HostUnion callback types.
Python union syntax flattens nested arms in declaration order.
None arms produce one nullable wrapper and map to null.
Union defaults select the first arm whose recursive default validation succeeds.
Container defaults retain typed recipes. A default that matches no union arm fails generation.
Empty unions and malformed Optional annotations fail with repair hints.

Codec policies retain their type and member keys.
Codec supplements expose HostCodec<T, MontyValue> with HostTypes.any payload descriptors.
Local nominal identities use the job module and Python type name.
Imported identities use the dependency module and declared type name.
The qualified identity supplies codecId. Codec version is 1.
Nominal defaults require typed recipes. Nullable nominal parameters accept None defaults.
Explicit generic arguments preserve descriptor representations inside union arms and tuple elements.
Registration stays behind emit_scalar_registration. Identifier checks cover codec members and supplement collisions.

Decision source: dart_monty2/docs/adr/NNNN-host-callable-declarations.md@6a3dd7db7775a54bce009b930b7fede68965f8ff.
Runtime source: dart_monty2/packages/dart_monty/lib/src/protocol/declarations/host_type_kind.dart@308a89d716e08833a3254222aa421437e7be4880.
Runtime union construction rejects empty alternatives. Duplicate, overlapping and nested alternatives remain valid.
The fixture checks int/bool overlap, duplicate arms, nested unions, Literal arms and container unions against that runtime.
All required public names exist.

The experimental path remains necessary for classes without codec policies, overloads, decorated functions and capability restrictions.
Unsupported annotations such as Mapping and other top-level statements also retain that route.
Annotated type aliases and codec-only class declarations permit runtime routing.
Experimental removal requires a separate lowering slice for those remaining shapes.

Hand-written diff: 546 added lines and 36 removed lines, excluding generated goldens and this entry.
The 582 changed lines include the hand-written Dart consumer probe.
Goldens cover free functions and class-form module callbacks.
The consumer constructs descriptors, checks defaults and metadata, and calls typed callbacks.
Sync Future probes fail for both union and nominal returns in function and class forms.
H5 registration, runtime conversion, checkout dispatch and restore require later integration proof.

Acceptance output tails, all exit 0:

- `python3 -m unittest discover -s test -p 'test*.py'`: `Ran 79 tests in 34.301s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: `PASS: analyzer rejects generated sync callback returning Future<HostOptional<int>> (class)`.
- `dart --suppress-analytics analyze --fatal-infos`: `Analyzing monty_analysis-a1g4...`, `No issues found!`.
- `dart --suppress-analytics test`: `00:16 +12 ~1: All tests passed!`.
- `git diff --check`: exit 0, no output.

One native checker test skips because its generated native asset is absent.
Root and plugin dependency resolution supply the packages required by Dart analysis.
No staging, commit or dart_monty2 edit occurs in this task.

## 2026-12-05 A1 group 4 review fixes

Union defaults prefer an arm with the exact Python value kind, then fall back in declaration order.
The int/bool default selects HostUnion(1, true). The float/int default selects HostUnion(1, 1).
Regression cases cover exact kinds, Literal validation, duplicate arms and widening fallback.

Nominal identity resolution expands module import aliases and validates dependencies in one step.
Imports of left and right through models retain distinct identities and codec IDs.
Dotted imports require a dependency containing the declared symbol, including when dependencies is empty.
Regression cases cover plain imports, aliases, dotted modules, missing dependencies and missing symbols.

Union flattening rejects empty arms before flattening removes their structure.
Regression cases cover empty unions inside binary unions, lists, maps and imported Union aliases.
Only explicit TypeAlias declarations enter the local alias table.
Other top-level annotated assignments fail with a source location and repair instructions.
Regression cases cover module constants, bare annotated names and explicit alias spellings.
Existing golden comparisons pass without generated changes.

Decision source: dart_monty2/docs/adr/NNNN-host-callable-declarations.md@6a3dd7db7775a54bce009b930b7fede68965f8ff.

Acceptance output tails, all exit 0:

- `python3 -m unittest discover -s test -p 'test*.py'`: `Ran 82 tests in 24.906s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: `PASS: analyzer rejects generated sync callback returning Future<HostOptional<int>> (class)`.
- `dart --suppress-analytics analyze --fatal-infos`: `Analyzing monty_analysis-a1g4...`, `No issues found!`.
- `dart --suppress-analytics test`: `00:20 +12 ~1: All tests passed!`.

One native checker test skips because its generated native asset is absent.
An overlapping consumer run collided with shared temporary files. Both sequential reruns pass.
The diff contains only emit.py, test_emit.py and this appended LOG.md entry.

## 2026-12-05 A1 group 4 structural supplement detection

Descriptor metadata carries supplement use through unions, nullable types, containers, tuples and literals.
Const eligibility comes from descriptor metadata.
Default recipe detection uses Python values and Dart representations.
Supplement members carry explicit recipe registration.
These replace parameter and return substring checks, default marker prefix checks, and supplement member type prefix checks.

The runtime consumer compiles Literal['supplement.x'] parameters in unions and nested containers.
Its probes cover literal defaults, return descriptors and both function and class forms.
Unit regressions cover parameter and return supplement detection separately.
Existing goldens match without changes.

The runtime consumer targets dart_monty2 main at f80d1c8d8, including H5 (#991).
Acceptance output tails, all exit 0:

- `python3 -m unittest discover -s test -p 'test*.py'`: `Ran 83 tests in 24.895s`, `OK`.
- `python3 test/fixtures/runtime_consumer/verify.py`: `PASS: analyzer rejects generated sync callback returning Future<HostOptional<int>> (class)`.
- `dart --suppress-analytics analyze --fatal-infos`: `Analyzing monty_analysis-a1g4...`, `No issues found!`.
- `dart --suppress-analytics test`: `00:15 +12 ~1: All tests passed!`.

One native checker test skips because its generated native asset is absent.

## 2026-12-05 Packaging boundary and CI

Owner decisions: MIT license, version 0.160.0, and public repository `runyaga/monty_analysis`.
The plugin analyzer constraint is `>=14.3.0 <15.0.0`.
`analysis_server_plugin` pins analyzer exactly, so the plugin follows its pin within that range.
The default plugin registers binding checks. Both package archives exclude the deferred native literal checker.
The package gate checks Dart imports, package asset URIs, and relative asset resolutions against archive contents.
Hostgen accepts scalar modules without a supplement. Its CLI regression checks generation and freshness.

`tool/check_packages.dart --local-hosted` serves the staged tool archive through a temporary local hosted server.
The staged plugin resolves hosted dependencies through `PUB_HOSTED_URL` and an isolated cache.
The server proxies other package metadata to pub.dev. Its temporary archive and cache are removed after validation.
Worktree validation retains the normal hosted environment and warning checks.

CI runs root and plugin analysis and tests, Python tests, runtime consumers, and package checks.
The workflow accepts package exit 69 while the hosted tool remains unpublished. Other failures stop CI.
The SDK pin is 3.14.0, matching pubspec.yaml.
`runyaga/dart_monty2` is private. Its sibling checkout requires the `DART_MONTY2_TOKEN` secret.
CI sets `MONTY_ANALYSIS_REQUIRE_RUNTIME=1`, so missing runtime prerequisites fail instead of skip.

Validation tails:

- Root `dart analyze --fatal-infos`: `No issues found!`.
- Plugin `dart analyze --fatal-infos`: `No issues found!`.
- Root `dart test`: `+16 ~1: All tests passed!`. The deferred native checker test skips without native assets.
- Plugin `dart test`: `+36: All tests passed!`.
- Required-runtime Python unittest discovery: `Ran 70 tests`, `OK`.
- Required standalone runtime consumer: `PASS: analyzer rejects generated sync callback returning Future<HostOptional<int>> (class)`.
- Worktree package check: exit 65. Pub reports the modified hostgen file as a dirty-tree warning.
- Copied-tree package check: exit 69, `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.`
- Copied-tree local rehearsal: exit 0. Both hosted dry runs report zero warnings. The plugin fetches the staged archive.
- Workflow YAML parses. Its push and pull_request triggers and SDK pin pass the local assertions.

No staging, commit, publication, tag, or emitter edit occurs in this task.

## 2026-12-05 Packaging and CI reference fixes

The archive checker validates complete directive URIs and rejects interpolation.
Directives require exact file matches. Directory entries cannot satisfy imports.
Constant strings and prefixed identifiers resolve before asset validation.
Unknown, mutable, and parameter-dependent asset expressions fail validation.
The plugin names its five supported tool assets and treats unknown tool inputs as stale.
The CI wrapper accepts exit 69 only with BLOCKED_ON_PUBLISH on stdout, no FAILED marker, and empty stderr.

The local hosted rehearsal serves both package archives through an isolated cache.
Its consumer depends on the downloaded plugin and enables that plugin during analysis.
The analyzer state stays inside the temporary rehearsal directory.
The README states the limits of local rehearsal and distinguishes pub.dev resolution.
Regressions cover complete directives, constants, prefixed identifiers, directories, CI statuses, and an incompatible downloaded plugin.
The hosted-consumer regression proxies public dependencies to pub.dev and requires network access.

Validation commands use `dart --suppress-analytics` because the sandbox blocks telemetry writes in the home directory.
Output tails:

- Root `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Plugin `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Root `dart test`: exit 0, `+21 ~1: All tests passed!`.
- Plugin `dart test`: exit 0, `+38: All tests passed!`.
- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0, `Ran 70 tests in 40.021s`, `OK`.
- Worktree `dart run tool/check_packages.dart`: exit 65, `FAILED: package validation requires exit 0 and zero warnings.`
- Worktree `dart run tool/check_packages.dart --local-hosted`: exit 65, the same failure tail.
- Both worktree package checks report the modified README.md as one dirty-tree warning.
- Copied-tree package check without Git metadata: exit 69, `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.`
- Copied-tree local hosted check: exit 0, `PASSED: both packages pass every dry run with zero warnings.`
- Both local rehearsals: `Hosted plugin consumer analyze exit 0`, `No issues found!`.
- Both local rehearsals serve one staged archive download for each package.
- `bash -n tool/check_packages_ci.sh` and `git diff --check`: exit 0, no output.

The deferred native checker test skips because its native asset is absent.
No staging, commit, rebase, publication, or emitter edit occurs in this task.

## 2026-12-05 Literal archive asset policy

The archive checker requires string literal arguments for asset and path references.
Adjacent literals pass. Constants, interpolation, switches, and other expressions fail with file, line, and expression diagnostics.
Constant evaluation and shadow tracking are absent. Import and export checks retain exact archive file validation.
Relative archive references require inline literal URI roots, including installed package resolution.
Conservative asset provenance rejects unknown calls on asset values and aliases.
The plugin receives a fixed asset map. The host generator names each package asset with literal URI syntax.
Consumer file paths use explicit file URIs.
Regressions cover uninitialized local shadows, unchecked resolveUri calls, unknown URI producers, aliases, cascades, and path constructors.

Acceptance commands run from a copy without Git metadata or build caches.
The copy uses the plugin's local dependency override for analysis and tests.
Hosted dry runs use the staged archives without that override.
Commands use `dart --suppress-analytics` to avoid home-directory telemetry writes.
Output tails:

- Root `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Plugin `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Root `dart test`: exit 0, `+25 ~1: All tests passed!`.
- Plugin `dart test`: exit 0, `+38: All tests passed!`.
- `dart run tool/check_packages.dart`: exit 69, `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.`
- Both archive scans pass. Both worktree dry runs and the root hosted dry run report zero warnings.
- Worktree `python3 -m unittest discover -s test -p 'test*.py'`: exit 0, `Ran 84 tests`, `OK`.

The deferred native checker test skips because its native asset is absent.
The hosted plugin dry run requires monty_analysis on pub.dev.

## 2026-12-05: Literal package asset helper

Published package assets use `packageAssetFile` and `packageAssetDirectory` from `lib/src/package_asset.dart`.
Each asset call requires one string literal relative to the installed package lib directory.
The archive checker requires an exact file or a directory with archived children.
Direct file constructors, directory constructors, URI resolution, package resolution, and script access fail outside the helper.
Tear-offs fail with file and line diagnostics. Expression evaluation and asset provenance tracking are absent.
The helper also contains consumer workspace file operations. Hostgen and the plugin hash the helper as a tool input.
Regressions cover renamed tear-offs, directory reads, computed arguments, missing files, wrong entry types, and direct package resolution.
Hostgen CLI fixtures cover helper identity changes and compiled invocation.

Acceptance commands run from a copy without Git metadata, dependency caches, or build outputs.
The plugin uses its local dependency override for analysis and tests.
Hosted dry runs use staged package files without that override.
Commands use `dart --suppress-analytics`.
Output tails:

- Root `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Plugin `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Root `dart test --reporter expanded`: exit 0, `00:23 +23 ~1: All tests passed!`.
- Plugin `dart test --reporter expanded`: exit 0, `00:01 +38: All tests passed!`.
- `dart run tool/check_packages.dart`: exit 69, `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.`
- Both archive scans pass. Both worktree dry runs and the root hosted dry run report zero warnings.
- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0, `Ran 84 tests`, `OK (skipped=1)`.

The native checker Dart test skips because its asset is absent.
The hosted plugin dry run requires monty_analysis on pub.dev.

## 2026-12-06: Package asset contents without filesystem handles

`packageAssetFile` returns an opaque `PackageAsset` with file contents and no path, URI, or parent getter.
`packageAssetDirectory` is absent. Workspace file operations live in `lib/src/workspace_io.dart`.
Hostgen passes emitter contents to Python with `-c`. The emitter file stays unchanged.
Hostgen and the plugin hash workspace I/O as a tool input.
The archive checker rejects directory helpers, asset handle access, and asset-derived workspace paths or URI constructor arguments.
Regressions cover both directory counterexamples, asset-file parents, aliases, casts, cascades, and URI constructors.
A Dart analyzer fixture checks the opaque type's missing getters and workspace argument rejection.

Acceptance commands run from a copy without Git metadata, dependency caches, or build outputs.
The plugin uses its local dependency override for analysis and tests.
Hosted dry runs use staged package files without that override.
Commands use `dart --suppress-analytics`.
Output tails:

- Root `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Plugin `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Root `dart test --reporter expanded`: exit 0, `00:23 +26 ~1: All tests passed!`.
- Plugin `dart test --reporter expanded`: exit 0, `00:01 +38: All tests passed!`.
- `dart run tool/check_packages.dart`: exit 69, `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.`
- Both archive scans pass. Both worktree dry runs and the root hosted dry run report zero warnings.
- Clean-copy `python3 -m unittest discover -s test -p 'test*.py'`: exit 0, `Ran 84 tests`, `OK (skipped=1)`.

The native checker Dart test skips because its asset is absent.
The clean-copy Python runtime-consumer test skips because its external runtime checkout is absent.
The worktree Python suite reports one runtime-consumer failure from the local `dart_monty2` checkout: `InvalidHostDeclaration(unions.Token)`.
The hosted plugin dry run requires monty_analysis on pub.dev.

## 2026-12-06: Archive directive validation

The archive checker accepts SDK URIs, archived package files, declared hosted dependencies, and relative archive files.
Every other URI scheme fails. Relative paths stay inside their package archive.
Import, export, part, and part-of URIs require validation, including every conditional alternative.
Library declarations and named part-of declarations require no URI check. Unrecognized directives fail.
Regressions cover file URIs, missing part-of targets, missing conditional alternatives, undeclared dependencies, and valid directive forms.

Acceptance commands run from a copy without Git metadata, dependency caches, or build outputs.
The plugin uses its local dependency override for analysis and tests.
Hosted dry runs use staged package files without that override.
Commands use `dart --suppress-analytics`.
Output tails:

- Root `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Plugin `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Root `dart test --reporter expanded`: exit 0, `00:21 +29 ~1: All tests passed!`.
- Plugin `dart test --reporter expanded`: exit 0, `00:00 +38: All tests passed!`.
- `dart run tool/check_packages.dart`: exit 69, `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.`
- Both archive scans pass. Both worktree dry runs and the root hosted dry run report zero warnings.
- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0, `Ran 84 tests`, `OK (skipped=1)`.

The native checker Dart test skips because its asset is absent.
The Python runtime-consumer test skips because its external runtime checkout is absent.
The hosted plugin dry run requires monty_analysis on pub.dev.

## 2026-12-06: Literal asset paths and resolved hosted files

The asset helper and archive checker share `isValidPackageAssetPath` in `lib/src/package_asset.dart`.
Asset paths name files from the package root.
Hostgen and the plugin use root-relative paths for source files, the pubspec, and the executable.
The validator rejects percent signs, backslashes, dot segments, empty segments, absolute paths, and URI transformations.
The checker requires hosted directive targets to exist in the staged package configuration.
Staged `dart pub get` resolves dependency files for both package modes.
Default resolution uses a temporary override for the staged root package.
The override disappears before hosted publication checks.
Local hosted archives contain package files before dependency resolution creates caches.
Regressions cover encoded separators, traversal, backslashes, missing hosted files, directory targets, and package configuration roots.

Acceptance commands run from a copy without Git metadata, dependency caches, or build outputs.
The copy includes tracked native sources and the native asset manifest.
The plugin uses its local dependency override for analysis and tests.
Commands use `dart --suppress-analytics`.
Output tails:

- Root `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Plugin `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Root `dart test --reporter expanded`: exit 0, `00:26 +32 ~1: All tests passed!`.
- Plugin `dart test --reporter expanded`: exit 0, `00:01 +38: All tests passed!`.
- `dart run tool/check_packages.dart`: exit 69, `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.`
- Both archive scans pass. Both worktree dry runs and the root hosted dry run report zero warnings.
- `dart run tool/check_packages.dart --local-hosted`: exit 0, `PASSED: both packages pass every dry run with zero warnings.`
- The hosted consumer reports `No issues found!`. The server serves both package archives.
- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0, `Ran 84 tests`, `OK (skipped=1)`.

The native checker Dart test skips because its binary asset is absent.
The Python runtime-consumer test skips because its external runtime checkout is absent.
The default hosted plugin dry run requires monty_analysis on pub.dev.


## 2026-12-06: Archive toolchain checks

The default package check creates pub archives and extracts each archive into a clean directory.
An isolated consumer fetches each archive through the local hosted server with `dart pub get`.
Public library imports require `dart analyze --fatal-infos`.
A generated entrypoint imports every library under `lib/`, including `src/`.
The checker compiles that entrypoint to kernel and runs it to load every literal `packageAssetFile` path.
Every toolchain failure fails the check. CI invokes the default check.
The static pre-check rejects percent signs in directive URIs.
SDK directive names come from the running SDK's `lib/libraries.json`.
Both round 7 fixtures fail kernel compilation with the static pre-check disabled.
Asset regressions cover successful reads and missing files through the real helper.
`--local-hosted` also selects the local server for hosted publication dry runs.
README describes the default checks and the publication option.

Acceptance commands run from a fresh copy without Git metadata, dependency caches, or build outputs.
The plugin uses its local dependency override for analysis and tests.
Commands use `dart --suppress-analytics`.
Output tails:

- Root `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Root `dart test --reporter expanded`: exit 0, `00:27 +36 ~1: All tests passed!`.
- Plugin `dart analyze --fatal-infos`: exit 0, `No issues found!`.
- Plugin `dart test --reporter expanded`: exit 0, `00:00 +38: All tests passed!`.
- `dart run tool/check_packages.dart`: exit 69, `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.`
- Root archive toolchain: `PASSED (4 libraries, 7 assets)`.
- Plugin archive toolchain: `PASSED (2 libraries, 7 assets)`.
- Hosted plugin consumer: exit 0, `No issues found!`.
- `python3 -m unittest discover -s test -p 'test*.py'`: exit 0, `Ran 84 tests`, `OK (skipped=1)`.
- Dart formatting, shell syntax, and `git diff --check`: exit 0.

The full package check takes 29.7 seconds. The earlier successful run takes 50.5 seconds.
Both runs use isolated hosted caches. Network and analyzer startup affect elapsed time.
The native checker Dart test skips because its binary asset is absent.
The Python runtime-consumer test skips because its external runtime checkout is absent.
Only the pub.dev plugin dry run reports `BLOCKED_ON_PUBLISH`.
Both local archive checks pass. The hosted plugin dry run requires monty_analysis on pub.dev.

## 2026-12-06: Archive check failures in Git checkouts

The archive command sets the same Git ceiling as the worktree publication dry run.
The parent publish exclusion removes plugin files when archive creation can traverse the parent Git repository.
A direct probe produces a 29-byte empty archive without the ceiling and a 4336-byte archive with it.
The checker resolves missing package configurations with `dart pub get` before reading them.
Resolution failures name the package directory and the command to run.
Expected state, filesystem, and process failures print `FAILED` and return 65.
Every run keeps its logs in a unique `monty-package-reports-` directory.
Each package has separate worktree and hosted logs.
Staging, extraction, and local server paths already belong to unique temporary directories.
No prior decision found for these failures.

Both failures reproduce at commit 46c754a before edits.
Commands use `dart --suppress-analytics` because the sandbox blocks the default telemetry write.

- Clean worktree: `dart --suppress-analytics run tool/check_packages.dart`, exit 255.
  Tail: `monty_analysis_plugin worktree: PASSED (zero warnings).`, then `Bad state: monty_analysis_plugin archive lacks pubspec.yaml`.
- Fresh clone under `$TMPDIR`, after root `dart --suppress-analytics pub get` only: checker exit 255.
  Tail: `monty_analysis hosted: PASSED (zero warnings).`, then `PathNotFoundException` for `plugin/.dart_tool/package_config.json`.

Both fixed runs use `dart --suppress-analytics run tool/check_packages.dart` and return 69.
The fresh clone contains the uncommitted patch and receives only root `dart pub get` before the checker.
Both runs report these completion lines:

```text
monty_analysis archive toolchain PASSED (4 libraries, 7 assets).
monty_analysis_plugin archive toolchain PASSED (2 libraries, 7 assets).
Hosted plugin consumer analyze exit 0
Analyzing consumer...
No issues found!
Hosted plugin consumer: PASSED (zero warnings).
Local hosted rehearsal served 2 monty_analysis archive download(s).
Local hosted rehearsal served 2 monty_analysis_plugin archive download(s).
BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.
```

Regression tests cover parent publish exclusions, missing configurations, and failed resolution diagnostics.
The package-check test file passes 30 tests in 20 seconds.
`dart --suppress-analytics analyze --fatal-infos` returns 0 with `No issues found!`.
`dart --suppress-analytics test --reporter expanded` returns 0 with `00:30 +39 ~1: All tests passed!`.
`python3 -m unittest discover -s test -p 'test*.py'` runs 84 tests and returns 1.
The runtime consumer fails with `InvalidHostDeclaration(unions.Token): Unsupported annotation: unions.Token` against the external dart_monty2 checkout.
The unmodified fresh clone's Python suite returns 0 with 84 tests and one skip because its default runtime checkout is absent.
`git diff --check` returns 0.
No files are staged or committed.

## 2026-12-06: Codex review round 8 archive checks

The archive checker analyzes each installed package's complete `lib/` directory with `--fatal-infos`.
The installed package uses the consumer's resolved package map with absolute root URIs.
The compiler imports every library and the runtime loads each literal asset.
A regression archive contains an unused public-library import with severity `info` and fails analysis.
Encoded directive coverage reaches the compiler through a used import.
Unknown SDK directives fail installed-library analysis without the static precheck.

The checker refreshes root and plugin package configurations with `dart pub get` on every run.
Missing runtime dependencies and unregistered archives report the missing package name.
Regression tests cover stale configurations after pubspec and lockfile changes.

The entrypoint catches startup, configuration, process, filesystem, and cleanup failures.
Local server request, response-close, and stream errors remain within the failure boundary.
Exit codes are 0 for success, 64 for usage, 65 for failures, and 69 for blocked publication.
Startup tests cover denied localhost binds, filesystem errors, malformed configuration errors, and type errors.

Commands use `dart --suppress-analytics` because the sandbox blocks the default telemetry write.

| Command | Exit | Tail |
| --- | --- | --- |
| Root `dart analyze --fatal-infos` | 0 | `No issues found!` |
| Root `dart test --reporter expanded` | 0 | `00:26 +44 ~1: All tests passed!` |
| Plugin `dart analyze --fatal-infos` | 0 | `No issues found!` |
| Plugin `dart test --reporter expanded` | 0 | `00:01 +38: All tests passed!` |
| Worktree `dart run tool/check_packages.dart` | 69 | `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.` |
| Fresh clone `dart run tool/check_packages.dart` | 69 | `BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.` |
| `dart run tool/check_packages.dart --invalid` | 64 | `FAILED: Usage: dart run tool/check_packages.dart [--local-hosted]` |

The fresh clone contains the uncommitted patch and receives only root `dart pub get` before the checker.
Its plugin package configuration is absent before the checker starts.
Both package-check runs report these lines:

```text
monty_analysis archive toolchain PASSED (4 libraries, 7 assets).
monty_analysis_plugin archive toolchain PASSED (2 libraries, 7 assets).
Hosted plugin consumer analyze exit 0
```

`python3 -m unittest discover -s test -p 'test*.py'` returns 1 in the worktree after 84 tests.
The external runtime checkout rejects `unions.Token` with `InvalidHostDeclaration`.
The fresh clone's Python suite returns 0 with `Ran 84 tests` and `OK (skipped=1)`.
Its external runtime checkout is absent.
The root Dart suite skips the absent native checker binary.
`git diff --check` returns 0.
## 2026-12-05 H5 registration and synchronous runtime proof

The full work order exceeds 600 hand-written lines. This slice covers registration, experimental-path removal and synchronous runtime proof.
The decision source is `dart_monty2/docs/adr/NNNN-host-callable-declarations.md@6a3dd7db7775a54bce009b930b7fede68965f8ff`.
The runtime authority is `dart_monty2/packages/dart_monty/lib/src/protocol/declarations/host_signature.dart@f80d1c8d8e62675acf4db564474ccbf365228e60`.
The ADR requires async binding. This runtime exports `bindSync` without `bindAsync` or `HostRecovery`.

`emit_scalar_registration` binds handlers and returns `HostBindings` or `ExternalModule.declared`.
Callbacks receive `HostCall` and generated argument objects.
`emit_scalars` includes codec supplements and exposes each signature's actual shape.
`scalar_functions` lowers local aliases and private functions, and rejects unsupported module statements and unused re-export imports.
`Lowering.__init__` accepts dotted module paths, Dart keywords and leading underscores as Python module names.
Dart module identifiers use the identifier helper.
`hostgen.dart` handles modules without a supplement file.

Classes and decorators, including `@overload`, fail with source locations and instructions for hand-written declarations.
The experimental constructors, conversion emitter and `BindingSession` output have no remaining consumers.
The class fixtures and holder probes no longer represent supported output.
The retained scalar, default, container and union goldens use H5 registration.

The runtime fixture invokes hostgen through its CLI before analysis and compilation.
The fixture builds the locked worker under `.dart_tool/worker`, or uses `DART_MONTY_WORKER`.
Python invokes every function in two generated modules and their hand-written equivalents through real sessions.
The proof covers defaults, variadics, unions, nominal values, omission and equal-typed parameter order.
A separate session exercises generated free functions.
A compile failure proves that generated synchronous callbacks reject `Future<int>`.
Both process and FFI sessions pass.

Acceptance tails:

- `python3 -m unittest discover -s test -p 'test*.py'`: `Ran 86 tests in 6.348s`, `OK`.
- `MONTY_ANALYSIS_REQUIRE_RUNTIME=1 python3 test/fixtures/runtime_consumer/verify.py`: `PASS: generated and hand-written modules invoke every declared function`.
- The runtime verifier also prints `PASS: generated sync callback rejects Future<int>`.
- `dart --suppress-analytics analyze --fatal-infos`: `No issues found!`.
- `dart --suppress-analytics test`: `00:18 +12 ~1: All tests passed!`.
- `cd plugin && dart --suppress-analytics test`: `00:01 +36: All tests passed!`.

One Dart test skips because the optional native checker asset is absent.
No files in dart_monty2 changed. No files are staged or committed.

Remaining work: async binding and recovery require runtime APIs before the async proof can run.
F3 agreement probes and F4 literal container defaults remain open.
F6 still needs Unicode spelling and NFKC parity, plus complete identifier coverage.
F7 still needs full presentation and registered-name agreement checks for imports and aliases.
F8 still needs parameter-position checks for `HostOptional`.
F9 CLI generation, required-runtime failure and equal-typed parameter order checks are covered by this slice.
G6 remains open.

## 2026-12-05 H5 slice 2: construction safety

Hostgen rejects HostOptional outside whole non-variadic parameters and rejects duplicate normalized parameter names.
Async declarations fail with an actionable error naming the missing HostSignature.bindAsync method and HostRecovery type.
The checked runtime commit is 81c9d76e4.
Function and parameter names use the parser's NFKC spelling. Module spellings that need normalization fail with a correction.
Dotted modules include their parent declarations. Sandbox module roots remain reserved.
Container and tuple literals generate typed recipes from their source values, including nullable MontyValue tuple elements.
Agreement probes cover bool widening, both portable integer boundaries, positional-only calls, nullable values, defaults and containers.
Async agreement inputs fail at generation until the runtime exports the required APIs.
The verifier compares presentation names and manifest names with generated registration membership.
The restored identifier probe covers 592 spellings in both forms and both registration modes.
The construction probe captures successful emitter regressions and crosses annotations with parameter kinds and integer policies.
All 508 generated cases pass strict analysis and bind through HostBindings in real sessions.

Acceptance tails:

- `python3 -m unittest discover -s test -p 'test*.py'`: `Ran 91 tests`, `OK`.
- `MONTY_ANALYSIS_REQUIRE_RUNTIME=1 python3 test/fixtures/runtime_consumer/verify.py`: `PASS: 508 generated cases construct and bind in real sessions`.
- The verifier also reports `PASS: 592 adversarial identifier spellings with defaults and variadics in both forms and registration modes`.
- `dart --suppress-analytics analyze --fatal-infos`: `No issues found!`.
- `dart --suppress-analytics test`: `00:17 +12 ~1: All tests passed!`.
- `cd plugin && dart --suppress-analytics test`: `00:00 +36: All tests passed!`.

One Dart test skips because the optional native checker asset is absent.
No files are staged or committed. No source files in dart_monty2 changed.

## 2026-12-05 H5 review fixes: callable module exports

Generated modules export private functions through explicit all lists.
Parent modules export private child segments through the same mechanism.
Every dotted module segment rejects sandbox names, invalid identifiers and Python keywords.
Module functions and child segments reject __all__, which checkout replaces with export metadata.
Inline functions reject Python builtin names with instructions to rename them or use module registration.
The call probe exposes AssertionError resolving to the interpreter exception constructor instead of the inline callback.

The export rule follows dart_monty2/docs/adr/NNNN-host-callable-declarations.md@5df1534b00647406bf78b8394fd490a942cfbd48.
The ADR defines all as the ordered export list and null as the public-name policy.
Raw stubs, declaration artifacts and manifest declaredNames retain _hidden and pass membership checks.
The construction probe calls every declared function through its Python path and checks its result.
Calls use agreement_probes values, including supplied nominal payloads and declarations without parameters.
Generated cases cross private paths, dotted positions, sandbox names, registration modes and declaration forms.
Dependency snapshots preserve imported nominal fixtures after their source test directories expire.

The runtime checkout changes from 81c9d76e4 to f27f789aa during this run.
The latter rejects the existing nominal.Token descriptor before the expanded probe starts.
The initial runtime snapshot under /tmp supplies the diagnostic baseline without changes to dart_monty2.

Acceptance tails against the current runtime f27f789aa:

- `python3 -m unittest discover -s test -p 'test*.py'`: `Ran 94 tests in 6.057s`, `FAILED (failures=1)`.
- `MONTY_ANALYSIS_REQUIRE_RUNTIME=1 python3 test/fixtures/runtime_consumer/verify.py`: `InvalidHostDeclaration(nominal.Token): Unsupported annotation: nominal.Token`.
- `dart --suppress-analytics analyze --fatal-infos`: `No issues found!`.
- `dart --suppress-analytics test`: `00:16 +12 ~1: All tests passed!`.

Diagnostic tails with DART_MONTY2_PATH pointing to the initial runtime snapshot at 81c9d76e4:

- Python discovery: `Ran 94 tests in 31.001s`, `OK`.
- Required runtime verifier: `PASS: 739 generated cases construct, bind and call every declared function with checked results`.
- Identifier coverage: `PASS: 592 adversarial identifier spellings with defaults and variadics in both forms and registration modes`.
- Callback check: `PASS: generated sync callback rejects Future<int>`.

The diagnostic uses the worker binary built from the initial runtime during this run.
One Dart test skips because the optional native checker asset is absent.
Current-runtime acceptance remains blocked on the nominal annotation contract.
No files are staged or committed. No source files in dart_monty2 changed.


## 2026-12-06 H5 acceptance against H6 and the stub scanner

Runtime HEAD is 8d5e6de251a9eb7361eb478c1211411636b8ffbd.
The inspected commits are f27f789aa, 8d5e6de25 and 5df1534b0.
The ADR source is dart_monty2/docs/adr/NNNN-host-callable-declarations.md@5df1534b00647406bf78b8394fd490a942cfbd48.
The ADR specifies qualified nominal identities and shared binding, stub and hint declarations.
Its qualified nominal rule disagrees with H6's identifier-only constructor and frozen hint-name validation.
Runtime code and H6 tests control this restriction.

Hostgen rejects nominal codec annotations with source locations and instructions to use supported annotations and remove the codec.
It preserves qualified identities instead of silently changing their meaning.
Local, imported, dotted, nested and defaulted nominal shapes have rejection tests.
The runtime consumer uses string payloads for its create/read module.
Union fixtures contain supported union shapes and keep nominal shapes in rejection tests.
The failing unittest is ScalarDeclarationTest.test_public_runtime_consumer.
Its generated nominal.Token descriptor triggers the same InvalidHostDeclaration as verify.py.

Every captured supported case checks typing.get_type_hints on every declared function from Python.
Expected dictionaries derive from declared annotation ASTs and CPython types without contract execution.
Checks preserve builtin type objects, rendered composite hints, variadic element hints and unwrapped HostOptional hints.
The probe also checks construction, binding, calls and results for every declared function.
Raw, narrowed and bare outputs pass through public runtime sessions with manual stub scanning.

The #1004 regressions cover explicit aliases, type statements, adjacent literals, mixed literals, imports and keyword misuse.
Hostgen rejects type statements with instructions to use explicit TypeAlias annotations.
Soft-keyword alias targets rejected by the scanner receive rename instructions.
Normalized keyword imports and non-ASCII Python identifiers fail before output.
Dart aliases cannot repair rejected Python spelling.
The lane D fixture uses an ASCII Python parameter and retains its Dart alias check.
Stub presentations retain docstrings and replace implementation bodies with ellipses.
H6 generation checks reject annotation shadowing, None-only unions and Literal integers beyond 4300 decimal digits.
Private exports, dotted-segment checks, inline builtin rejection and complete call coverage remain in place.

Acceptance tails against 8d5e6de25:

- `python3 -m unittest discover -s test -p 'test*.py'`: `Ran 96 tests in 42.693s`, `OK`.
- `MONTY_ANALYSIS_REQUIRE_RUNTIME=1 python3 test/fixtures/runtime_consumer/verify.py`: `PASS: 2085 generated raw, narrowed and bare stubs pass runtime scanning`.
- The verifier reports `PASS: 695 generated cases construct, bind, call and check declared hints for every function`.
- The verifier reports `PASS: 592 adversarial identifier spellings with defaults and variadics in both forms and registration modes`.
- The verifier reports `PASS: generated sync callback rejects Future<int>`.
- `dart --suppress-analytics analyze --fatal-infos`: `No issues found!`.
- `dart --suppress-analytics test`: `00:16 +12 ~1: All tests passed!`.

One Dart test skips because the optional native checker asset is absent.
README documents the nominal and Python identifier restrictions.
Generated fixtures and manifests match the supported surface.
No files are staged or committed. No files in dart_monty2 are edited.

## Shadowed generated annotation names

Date: 2026-12-06

Runtime checkout is 8d5e6de251a9eb7361eb478c1211411636b8ffbd.
Runtime annotation roots end before the first `[` or ` | `.
The shadow check rejects roots present in the frozen local namespace.
It visits child descriptors, except Literal bases, and visits callable results.
A nonfinite float Literal also references `float`, regardless of its outer root.
The renderer emits `float("inf")`, `float("-inf")` and `float("nan")`.
The Literal constructor accepts infinities and rejects NaN.
Sources: packages/dart_monty/lib/src/protocol/declarations/host_declaration_validation.dart@8d5e6de251a9eb7361eb478c1211411636b8ffbd
and packages/dart_monty/lib/src/protocol/declarations/host_type_kind.dart@8d5e6de251a9eb7361eb478c1211411636b8ffbd.

Hostgen collects source and runtime annotation references after alias expansion.
References include container names, typing names, nullable None and the float call used for infinite Literals.
Function names, type aliases and conflicting import bindings receive source-located rejection errors with rename instructions.
Literal values retain their literal spelling in agreement calls, so infinity uses a numeric expression.
NaN Literals receive a generation error with instructions to use float.

The construction probe crosses all requested builtin function names with direct and aliased annotations.
Both registration modes and declaration forms receive these cases.
Accepted cases construct, bind, call every function and check declared hints in runtime sessions.
Finite float Literals and string values containing builtin names retain acceptance where the runtime permits them.
Positive and negative infinite Literals pass runtime calls and hint checks without shadowing.
Unit regressions cover nested types, typing names, alias bindings, import bindings, None and NaN.
Generated consumer fingerprints match the emitter.

Acceptance tails:

```text
$ python3 -m unittest discover -s test -p 'test*.py'
Ran 97 tests in 37.231s
OK

$ MONTY_ANALYSIS_REQUIRE_RUNTIME=1 python3 test/fixtures/runtime_consumer/verify.py
PASS: 2172 generated raw, narrowed and bare stubs pass runtime scanning
PASS: 724 generated cases construct, bind, call and check declared hints for every function
PASS: 592 adversarial identifier spellings with defaults and variadics in both forms and registration modes
PASS: generated sync callback rejects Future<int>

$ dart --suppress-analytics analyze --fatal-infos
Analyzing monty_analysis-h5...
No issues found!

$ dart --suppress-analytics test
00:17 +12 ~1: All tests passed!
```

The optional native checker asset is absent, so one Dart test skips.
No files are staged or committed. The dart_monty2 checkout remains untouched.

## 2026-12-06 H5 generated stub scanner agreement

The runtime scanner defines the acceptance boundary for generated stubs.
Source: `packages/dart_monty/lib/src/core/host_stub_symbols.dart@8d5e6de25` in `dart_monty2`.

The scanner accepts these forms:

- ASCII names, numeric tokens, operators, comments, whitespace and balanced delimiters.
- Plain, raw, Unicode and byte strings, including triple quotes and escapes.
- Adjacent strings of one literal kind and standalone ellipses.
- Function and class declarations, decorator lines and supported async headers.
- Named imports, dotted modules, import aliases and parenthesized from-import lists.
- Annotated, chained and augmented assignments with classified targets.
- Names, grouped targets, unpacked targets, starred targets, attributes and subscriptions as assignment targets.
- Type statements with one value and optional nonempty type parameters.
- Conditional, exception, loop and context-manager suites.
- Function bodies with accepted tokens, without statement classification.

The scanner rejects interpolation, assignment expressions, Unicode names, backslash continuations, global declarations and nonlocal declarations.
It rejects star imports, malformed delimiters, malformed strings, unknown tokens and unsupported statements outside functions.
Expression values and annotations receive token checks, without expression parsing.
Hostgen retains its narrower declaration and type rules.

`emit.py` checks every input AST node against an explicit allowlist.
Unknown node classes fail closed with a construct name and source location.
The check includes unused aliases, import modules, annotation expressions, defaults and function bodies.
The Python scanner port checks all three stub presentations before output.
Each written stub receives another scan from its saved text.

`construction_probe.py` generates 192 accepted and rejected scanner inputs.
The probe compares their results directly with the runtime scanner through `FrozenHostBindings.checkStubs`.
Twelve generation jobs cover accepted aliases, import modules and Unicode string content.
Thirty rejected inputs cross unsafe constructs with declaration, alias, default and docstring positions.
`verify.py` runs these probes through its existing construction check.
`test_emit.py` covers the matrix, unknown AST classes, rendering disagreements and scans of every presentation.
The generated consumer header and manifest contain the emitter fingerprint.

Acceptance tails on `dart_monty2` commit `8d5e6de25`:

```text
$ python3 -m unittest discover -s test -p 'test*.py'
Ran 102 tests in 42.271s
OK

$ MONTY_ANALYSIS_REQUIRE_RUNTIME=1 python3 test/fixtures/runtime_consumer/verify.py
PASS: 192 accepted and rejected scanner rule inputs agree with the Python port
PASS: 2208 generated raw, narrowed and bare stubs pass runtime scanning
PASS: 736 generated cases construct, bind, call and check declared hints for every function
PASS: 592 adversarial identifier spellings with defaults and variadics in both forms and registration modes
PASS: 12 scanner input jobs generate and 30 unsafe inputs fail before emission
PASS: generated sync callback rejects Future<int>

$ dart --suppress-analytics analyze --fatal-infos
Analyzing monty_analysis-h5...
No issues found!

$ dart --suppress-analytics test
00:16 +12 ~1: All tests passed!
```

The optional native checker asset is absent, so one Dart test skips.
No files are staged or committed.
No tracked files in `dart_monty2` change.


## 2026-12-06 H5 container default uniqueness after conversion

Hostgen rejects literal set elements and dict keys that collide after descriptor conversion.
The diagnostic names both values and suggests distinct values or integer-preserving annotations.
`encoded_default_key` models Monty scalar equality and recursive tuple encoding.
Python numeric equality preserves bool/int equality, signed zero and infinities.
Float annotations convert integers before the uniqueness check.
Union keys use the same arm selection as literal emission.
Union failures retain the collision diagnostic when every arm rejects the default.
A later union arm can preserve distinct keys.

Runtime default audit:

| Runtime check | Generation enforcement in `lib/src/hostgen/emit.py` |
| --- | --- |
| Default marker and descriptor representations agree | `scalar_default` and `literal_expression` emit matching Dart generics and values. |
| Scalar kinds, None, nullable values and recursive container contents match | `validate_default` checks each value. `literal_expression` emits the matching representation. |
| Portable integers stay within ±2^53 | `validate_numeric_default` checks every typed integer depth. BigInt policies emit `BigInt.parse`. |
| Integer-to-float coercion cannot overflow | `validate_numeric_default` checks conversion. `scalar_default` emits doubles. `float_default` preserves explicit infinities. |
| Literal values belong to their declared scalar type and value set | `validate_default` checks exact Python types and membership. `descriptor` validates the literal base. |
| Fixed tuples have matching lengths and element types | `validate_default` checks length and each element. `literal_expression` follows each descriptor. |
| Union tags select valid arms with matching values | `union_default_arm` validates an enumerated arm. `literal_expression` and `scalar_default` emit that tag. |
| Encoded sets and maps have distinct elements or keys | `validate_default_uniqueness` checks `encoded_default_key` results at every typed container depth. |
| Decoded sets and maps have distinct converted elements or keys | Encoded uniqueness and portable numeric bounds prevent further merges for generated literal defaults. |
| Bytes contain only byte values | Python bytes literals provide valid bytes. `scalar_default` and `tagged_default` emit those bytes. |
| Any values use tagged Monty representations | `tagged_default` recursively emits supported literals and rejects unsupported values. |
| Omittable values use absent or present wrappers | `validate_default` and `scalar_default` reject explicit HostOptional defaults. Omission uses the runtime wrapper. |
| Callable references belong to the checkout and match their shapes | `is_scalar_annotation` rejects callable annotations. Hostgen emits no callable literal defaults. |
| Nominal values satisfy codec types, metadata and payload conversion | `validate_default` rejects nominal literal defaults. Nominal defaults require caller-supplied typed recipes. |
| Recipes have nonempty IDs and nonnegative versions | `scalar_default` emits the function/parameter ID and version 1 for generated collection recipes. |
| Recipe creation and conversion complete without exceptions | Generated literal recipes contain only validated literal construction. Caller-supplied recipes and codecs remain runtime-checked. |

`_prepareDefaults` evaluates each marker once by identity, then stores the encode/decode result per parameter.
`HostExecutable.defaultValue` wraps evaluation and conversion failures in `InvalidHostDeclaration`.
Generation cannot prove arbitrary caller-supplied Dart recipes or codecs safe without executing their code.
The runtime checks those supplements for `= ...` defaults.
Generated literal tuples decode into separate lists, bytes into separate buffers, and unions into tagged objects.
Any values retain Monty equality. Portable scalar integers prevent additional numeric merges during decoding.

`construction_probe.py` crosses literal set and dict keys with every annotation shape in the existing matrix.
The cases include both integer policies and list, tuple, nullable and union wrappers.
The matrix covers positive and negative precision boundaries, mixed integer/float keys, nested tuples, bool/int equality and signed zero.
It covers infinities, overflow and non-colliding neighbours.
Python literal evaluation collapses True/1 and signed-zero duplicates before descriptor conversion, matching Python container semantics.
`test_emit.py` checks the matrix, collision diagnostics and a union arm that preserves keys.
The generated consumer header and manifest contain the emitter fingerprint.

Acceptance tails on `dart_monty2` main at `ff752bccdc2cf97027c96b8735d1ed8787ee0af9`:

```text
$ python3 -m unittest discover -s test -p 'test*.py'
Ran 105 tests in 48.316s
OK

$ MONTY_ANALYSIS_REQUIRE_RUNTIME=1 python3 test/fixtures/runtime_consumer/verify.py
PASS: 192 accepted and rejected scanner rule inputs agree with the Python port
PASS: 4851 generated raw, narrowed and bare stubs pass runtime scanning
PASS: 1617 generated cases construct, bind, call and check declared hints for every function
PASS: 592 adversarial identifier spellings with defaults and variadics in both forms and registration modes
PASS: 12 scanner input jobs generate and 30 unsafe inputs fail before emission
PASS: 880 literal container defaults construct and 580 invalid defaults fail generation
PASS: generated sync callback rejects Future<int>

$ dart --suppress-analytics analyze --fatal-infos
Analyzing monty_analysis-h5...
No issues found!

$ dart --suppress-analytics test
00:15 +12 ~1: All tests passed!
```

The optional native checker asset is absent, so one Dart test skips.
No files are staged or committed.
No tracked files in `dart_monty2` change.
Its existing untracked `packages/dart_monty_core/` directory remains untouched.


## 2026-12-06 A4 runtime and checker agreement

The standalone tool compares generated and hand-written registrations in real runtime sessions.
Runtime proof stays outside hostgen's production API.
The fixture covers all five parameter kinds, defaults, documentation, converted arguments and hints.
The runner compares frozen declarations, rendered stubs, hint contents and 39 agreement probes on both registrations.
Model differences stop incompatible probe calls.
Runtime exceptions use exit 2 and never count as mutation detection.
Named model differences and async declaration rejections use exit 1.
Each restored control regenerates its bindings and executes every probe.
Temporary mutation sources and generated artifacts stay under `.dart_tool`.
The unittest consumer invokes `verify.py`, which requires the complete mutation proof.

Decision source: `dart_monty2/docs/adr/NNNN-host-callable-declarations.md@8d5e6de251a9eb7361eb478c1211411636b8ffbd`.
No prior runner-specific decision found.
Runtime source: `dart_monty2@0733ec9d3`.
The ADR describes async declarations, but this runtime exports only `bindSync`.
Both async controls prove named rejection rather than successful async execution.
The runtime checkout has no tracked changes.
Its existing untracked `packages/dart_monty_core/` directory remains untouched.

Hand-written source count: 460 added lines, including tests and excluding fixtures and LOG.md.
The count includes blank lines in the three new source files and one assertion in `test/test_emit.py`.

An initial concurrent verifier attempt exits 253 after two processes write the same kernel output.
The serial required-runtime acceptance run below exits 0.

### Standalone agreement proof

`python3 tool/runtime_agreement.py --prove` exits 0.

```text
RUN clean exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN pyi.name.mutated exit=1
MODEL DIFFERENCE agreement.sample.declarations.agreement.renamed: generated={"name":"agreement.renamed","docs":"Describe bound arguments.","shape":{"async":false,"return":{"kind":"string","annotation":"str","representation":"String","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"overloads":[],"parameters":[{"name":"value","kind":"positionalOnly","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"7"}},{"name":"other","kind":"positionalOrKeyword","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"2"}},{"name":"items","kind":"varArgs","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":null},{"name":"flag","kind":"keywordOnly","type":{"kind":"boolean","annotation":"bool","representation":"bool","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"false"}},{"name":"options","kind":"varKeywords","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":null}]}} manual=null
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample: generated=null manual={"name":"agreement.sample","docs":"Describe bound arguments.","shape":{"async":false,"return":{"kind":"string","annotation":"str","representation":"String","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"overloads":[],"parameters":[{"name":"value","kind":"positionalOnly","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"7"}},{"name":"other","kind":"positionalOrKeyword","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"2"}},{"name":"items","kind":"varArgs","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":null},{"name":"flag","kind":"keywordOnly","type":{"kind":"boolean","annotation":"bool","representation":"bool","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"false"}},{"name":"options","kind":"varKeywords","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":null}]}}
MODEL DIFFERENCE agreement.sample.stubs.agreement: generated="from typing import Any, Callable, Literal, Optional, Union, overload\ndef renamed(value: int = ..., /, other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..." manual="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., /, other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..."
MODEL DIFFERENCE agreement.sample.hints.agreement.renamed: generated="MontyString({'value': <class 'int'>, 'other': <class 'int'>, 'items': <class 'int'>, 'flag': <class 'bool'>, 'options': <class 'int'>, 'return': <class 'str'>})" manual=null
MODEL DIFFERENCE agreement.sample.hints.agreement.sample: generated=null manual="MontyString({'value': <class 'int'>, 'other': <class 'int'>, 'items': <class 'int'>, 'flag': <class 'bool'>, 'options': <class 'int'>, 'return': <class 'str'>})"
RUN pyi.name.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN pyi.kind.mutated exit=1
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[0].kind: generated="positionalOrKeyword" manual="positionalOnly"
MODEL DIFFERENCE agreement.sample.stubs.agreement: generated="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..." manual="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., /, other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..."
RUN pyi.kind.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN pyi.type.mutated exit=1
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[1].type.kind: generated="floatValue" manual="intValue"
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[1].type.annotation: generated="float" manual="int"
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[1].type.representation: generated="double" manual="int"
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[1].default.value: generated="2.0" manual="2"
MODEL DIFFERENCE agreement.sample.stubs.agreement: generated="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., /, other: float = ..., *items: int, flag: bool = ..., **options: int) -> str: ..." manual="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., /, other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..."
MODEL DIFFERENCE agreement.sample.hints.agreement.sample: generated="MontyString({'value': <class 'int'>, 'other': <class 'float'>, 'items': <class 'int'>, 'flag': <class 'bool'>, 'options': <class 'int'>, 'return': <class 'str'>})" manual="MontyString({'value': <class 'int'>, 'other': <class 'int'>, 'items': <class 'int'>, 'flag': <class 'bool'>, 'options': <class 'int'>, 'return': <class 'str'>})"
RUN pyi.type.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN pyi.default.mutated exit=1
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[0].default.value: generated="8" manual="7"
RUN pyi.default.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN pyi.async.mutated exit=1
GENERATION REJECTION agreement.sample: /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/agreement-40ocum2m/contract.pyi:1:1: MONTY_UNSUPPORTED_SOURCE async declarations require bindAsync and HostRecovery, absent from the dart_monty public API. Use a synchronous def until the runtime exports both names
RUN pyi.async.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN manual.name.mutated exit=1
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample: generated={"name":"agreement.sample","docs":"Describe bound arguments.","shape":{"async":false,"return":{"kind":"string","annotation":"str","representation":"String","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"overloads":[],"parameters":[{"name":"value","kind":"positionalOnly","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"7"}},{"name":"other","kind":"positionalOrKeyword","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"2"}},{"name":"items","kind":"varArgs","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":null},{"name":"flag","kind":"keywordOnly","type":{"kind":"boolean","annotation":"bool","representation":"bool","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"false"}},{"name":"options","kind":"varKeywords","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":null}]}} manual=null
MODEL DIFFERENCE agreement.sample.declarations.agreement.renamed: generated=null manual={"name":"agreement.renamed","docs":"Describe bound arguments.","shape":{"async":false,"return":{"kind":"string","annotation":"str","representation":"String","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"overloads":[],"parameters":[{"name":"value","kind":"positionalOnly","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"7"}},{"name":"other","kind":"positionalOrKeyword","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"2"}},{"name":"items","kind":"varArgs","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":null},{"name":"flag","kind":"keywordOnly","type":{"kind":"boolean","annotation":"bool","representation":"bool","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":{"value":"false"}},{"name":"options","kind":"varKeywords","type":{"kind":"intValue","annotation":"int","representation":"int","arguments":[],"literals":[],"qualifiedName":null,"codecId":null,"codecVersion":null,"callable":null},"default":null}]}}
MODEL DIFFERENCE agreement.sample.stubs.agreement: generated="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., /, other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..." manual="from typing import Any, Callable, Literal, Optional, Union, overload\ndef renamed(value: int = ..., /, other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..."
MODEL DIFFERENCE agreement.sample.hints.agreement.sample: generated="MontyString({'value': <class 'int'>, 'other': <class 'int'>, 'items': <class 'int'>, 'flag': <class 'bool'>, 'options': <class 'int'>, 'return': <class 'str'>})" manual=null
MODEL DIFFERENCE agreement.sample.hints.agreement.renamed: generated=null manual="MontyString({'value': <class 'int'>, 'other': <class 'int'>, 'items': <class 'int'>, 'flag': <class 'bool'>, 'options': <class 'int'>, 'return': <class 'str'>})"
RUN manual.name.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN manual.kind.mutated exit=1
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[0].kind: generated="positionalOnly" manual="positionalOrKeyword"
MODEL DIFFERENCE agreement.sample.stubs.agreement: generated="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., /, other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..." manual="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..."
RUN manual.kind.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN manual.type.mutated exit=1
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[1].type.kind: generated="intValue" manual="floatValue"
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[1].type.annotation: generated="int" manual="float"
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[1].type.representation: generated="int" manual="double"
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[1].default.value: generated="2" manual="2.0"
MODEL DIFFERENCE agreement.sample.stubs.agreement: generated="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., /, other: int = ..., *items: int, flag: bool = ..., **options: int) -> str: ..." manual="from typing import Any, Callable, Literal, Optional, Union, overload\ndef sample(value: int = ..., /, other: float = ..., *items: int, flag: bool = ..., **options: int) -> str: ..."
MODEL DIFFERENCE agreement.sample.hints.agreement.sample: generated="MontyString({'value': <class 'int'>, 'other': <class 'int'>, 'items': <class 'int'>, 'flag': <class 'bool'>, 'options': <class 'int'>, 'return': <class 'str'>})" manual="MontyString({'value': <class 'int'>, 'other': <class 'float'>, 'items': <class 'int'>, 'flag': <class 'bool'>, 'options': <class 'int'>, 'return': <class 'str'>})"
RUN manual.type.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN manual.default.mutated exit=1
MODEL DIFFERENCE agreement.sample.declarations.agreement.sample.shape.parameters[0].default.value: generated="7" manual="8"
RUN manual.default.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
RUN manual.async.mutated exit=1
DECLARATION REJECTION agreement.sample.async: bindAsync is absent from the runtime API
Compiling /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/agreement-40ocum2m/observer.dart to kernel file /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/agreement-40ocum2m/observer.dill.
.dart_tool/agreement-40ocum2m/observer.dart:51:6: Error: The method 'bindAsync' isn't defined for the type 'HostSignature<((((int, int), List<int>), bool), Map<String, int>), String>'.
 - 'HostSignature' is from 'package:dart_monty/src/protocol/declarations/host_default.dart' ('../../../../dart_monty2/packages/dart_monty/lib/src/protocol/declarations/host_default.dart').
 - 'List' is from 'dart:core'.
 - 'Map' is from 'dart:core'.
Try correcting the name to the name of an existing method, or defining a method named 'bindAsync'.
    .bindAsync('sample', (_, args) {
     ^^^^^^^^^
Bad state: Generating kernel failed!
RUN manual.async.restored exit=0
PASS: agreement.sample frozen model, 39 binding probes, rendered stubs and get_type_hints
PASS: clean, ten field mutations and ten restored runs
```

`python3 -m unittest discover -s test -p 'test*.py'` exits 0.

```text
.............................................................................................................
----------------------------------------------------------------------
Ran 109 tests in 144.356s

OK
```

`MONTY_ANALYSIS_REQUIRE_RUNTIME=1 python3 test/fixtures/runtime_consumer/verify.py` exits 0.

```text
PASS: clean, ten field mutations and ten restored runs
$ dart --suppress-analytics analyze --fatal-infos /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/construction-wmw0ykh7
Analyzing construction-wmw0ykh7...
No issues found!
$ dart --suppress-analytics compile kernel /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/construction-wmw0ykh7/main.dart -o /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/construction-wmw0ykh7/probe.dill
Compiling /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/construction-wmw0ykh7/main.dart to kernel file /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/construction-wmw0ykh7/probe.dill.
$ dart /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/construction-wmw0ykh7/probe.dill
PASS: 192 accepted and rejected scanner rule inputs agree with the Python port
PASS: 4851 generated raw, narrowed and bare stubs pass runtime scanning
PASS: 1617 generated cases construct, bind, call and check declared hints for every function
PASS: 591 adversarial identifier spellings with defaults and variadics in both forms and registration modes
PASS: 12 scanner input jobs generate and 30 unsafe inputs fail before emission
PASS: 880 literal container defaults construct and 580 invalid defaults fail generation
PASS: generated sync callback rejects Future<int>
```

`dart --suppress-analytics analyze --fatal-infos` exits 0.

```text
Analyzing monty_analysis-a4...
No issues found!
```

`dart --suppress-analytics test` exits 0.

```text
00:00 +9 ~1: test/hostgen_cli_test.dart: inline workflow freshness
00:00 +10 ~1: test/hostgen_cli_test.dart: inline workflow freshness
00:09 +11 ~1: test/hostgen_cli_test.dart: file workflow freshness
00:20 +12 ~1: All tests passed!
```

The generated observer also passes `dart --suppress-analytics analyze --fatal-infos` with the consumer package configuration.
The optional native checker asset is absent, so one Dart test skips.
No files are staged or committed.


## 2026-12-06 A4 review fixes

Defaults, literals and probe results retain runtime types and recursive values.
Expected rejections retain exception types and full messages.
Each model difference carries a structured path.
Mutation proof requires the exact changed field, including its parameter index.
Async proof accepts one compiler error or the exact generator rejection.
Failed runtime probes report runtime failures and skip comparison.
Variadic probes cover zero, one and three items, plus zero, one and two extra keywords.
Extra keyword names avoid declared parameters.
The hand-written truncation mutation requires a result difference and a clean restored control.
Regression tests cover each finding.
The generated probe fixture and manifest match the emitter.

`python3 -m unittest discover -s test -p 'test*.py'` exits 0.

```text
.....................................................................................................................
----------------------------------------------------------------------
Ran 117 tests in 85.955s

OK
```

`MONTY_ANALYSIS_REQUIRE_RUNTIME=1 python3 test/fixtures/runtime_consumer/verify.py` exits 0.

```text
$ dart /Users/runyaga/dev/monty_analysis-a4/test/fixtures/runtime_consumer/.dart_tool/construction-gf8jgi1v/probe.dill
PASS: 192 accepted and rejected scanner rule inputs agree with the Python port
PASS: 4851 generated raw, narrowed and bare stubs pass runtime scanning
PASS: 1617 generated cases construct, bind, call and check declared hints for every function
PASS: 591 adversarial identifier spellings with defaults and variadics in both forms and registration modes
PASS: 12 scanner input jobs generate and 30 unsafe inputs fail before emission
PASS: 880 literal container defaults construct and 580 invalid defaults fail generation
PASS: generated sync callback rejects Future<int>
```

`python3 tool/runtime_agreement.py --prove` exits 0.

```text
RUN manual.truncate-items.restored exit=0
PASS: agreement.sample frozen model, 45 binding probes, rendered stubs and get_type_hints
PASS: clean, ten field mutations, truncation mutation and eleven restored runs
```

`dart --suppress-analytics analyze --fatal-infos` exits 0.

```text
Analyzing monty_analysis-a4...
No issues found!
```

`dart --suppress-analytics test` exits 0.

```text
00:00 +9 ~1: test/hostgen_cli_test.dart: inline workflow freshness
00:00 +10 ~1: test/hostgen_cli_test.dart: inline workflow freshness
00:07 +11 ~1: test/hostgen_cli_test.dart: file workflow freshness
00:15 +12 ~1: All tests passed!
```

The focused regression suite passes all 12 tests after the final literal-type assertion.
The generated observer passes Dart analysis with fatal infos.
The optional native checker asset is absent, so one Dart test skips.
No files are staged or committed.
# Route 1 async implementation

2026-12-07: The working tree starts clean. The implementation follows `docs/design/ROUTE1-ASYNC.md`.
The runtime checkout exports `bindAsync` without recovery at `563d6e6f3`.
The indexed ADR describes recovery and is stale for this slice.
Source: `dart_monty2/docs/adr/NNNN-host-callable-declarations.md@af69f2249b370359420f32c1f31397235352d446`.

Problem: focused unittest imports fail because this Python resolves another `test` package.
The focused command uses `PYTHONPATH=test` and top-level module names.

Problem: the supplement regression uses a literal list default, which needs no supplement.
The regression uses an ellipsis default to exercise the supplement branch.
Problem: root and plugin package caches are absent. The plugin's sibling runtime path also does not exist.
Package preparation uses the supplied runtime checkout without editing its files or tracked pubspecs.

Milestone: steps 1 through 5 pass 12 focused Python tests.
The command covers async emission, supplement shapes, probe markers and exact mutation paths.
Command: `PYTHONPATH=test python3 -m unittest test_emit.EmitTest.test_sync_handler_rejects_future_signature test_emit.EmitTest.test_async_emission_in_inline_and_module_forms test_emit.EmitTest.test_async_shape_with_supplement test_emit.H5RegistrationTest.test_agreement_probes_follow_runtime_conversion test_runtime_agreement.AgreementTest`.
Output: `Ran 12 tests in 0.007s`, then `OK`.

Problem: plugin dependency resolution cannot reach pub.dev. The next attempt uses cached packages with `--offline`.
Problem: root analysis runs before plugin package preparation and reports 564 missing-dependency issues.
The acceptance analysis will run after package preparation.

Problem: cached plugin resolution selects analyzer_testing 0.4.5 and exposes six existing API deprecations.
Plugin preparation will use its declared baseline, analyzer_testing 0.4.1.
Problem: both analyses report the absent sibling runtime path in `plugin/pubspec.yaml`.
The allowed files exclude that pubspec, and the sibling path lies outside writable roots.
The owner receives a request to supply the sibling link or authorize the pubspec change.

Problem: seven root Dart tests cannot bind their local rehearsal HTTP server.
The sandbox returns `SocketException: Failed to create server socket`, errno 1, for `127.0.0.1`.
These tests belong to `test/check_packages_test.dart`, outside the allowed files.
Problem: plugin `dart test` also rejects the absent sibling runtime path during automatic dependency resolution.

Problem: the new Any advice fixture returns null, but `HostTypes.any` uses `MontyValue`.
The fixture uses a throwing async callback so its result type satisfies the declaration.

Milestone: both async advice regressions pass through the direct cached test runner.
Output: `00:02 +2: All tests passed!`.

Milestone: the runtime worker builds from the supplied checkout in the fixture cache.
Output: `Finished release profile [optimized] target(s) in 4m 09s`.
Problem: the verifier's first pub resolution cannot reach pub.dev.
A fixture lock from offline resolution supplies cached packages for the next run.

Problem: fixture analysis validates its stale sibling path despite the runtime override.
The allowed consumer pubspec uses the runtime version constraint, and `verify.py` supplies the selected checkout override.
Milestone: the consumer bindings, agreement probes and manifest regenerate with the async function.

Milestone: the runtime consumer passes fatal-info analysis and compiles its Dart probe.
Output: `PASS: generated and hand-written modules invoke every declared function`.
The shared script awaits the async call in generated and manual modules.

Milestone: the agreement proof detects both async mutations at the exact async model path.
Output: `PASS: clean, ten field mutations, truncation mutation and eleven restored runs`.
Both `pyi.async.mutated` and `manual.async.mutated` exit 1 with `MODEL DIFFERENCE`.
Their path is `["declarations",0,"shape","async"]`.

Milestone: `python3 test/fixtures/runtime_consumer/verify.py` exits 0 against the supplied runtime.
Its construction proof passes 1636 generated cases and 4908 rendered stubs.
All async inline and module cases pass runtime calls and declared-hint checks.
The sync callback negative control also passes.
Milestone: all 13 agreement unit and observer regressions pass, including resolved async values and conversion errors.
Output: `Ran 13 tests in 5.650s`, then `OK`.

Milestone: the full plugin suite passes through the cached direct test runner.
Command: `dart --packages=.dart_tool/package_config.json /Users/runyaga/.pub-cache/hosted/pub.dev/test-1.33.0/bin/test.dart`.
Output: `01:35 +284 ~2: All tests passed!`.
The two skipped tests retain their existing runtime-contract reasons.
Problem: exact Dart acceptance chains still exit 2 at the absent plugin pubspec path.
Root `dart test` runs separately and reports `00:44 +37 ~1 -7: Some tests failed.`.
All seven failures have the local HTTP socket denial recorded above.

Milestone: all 30 changed files match the allowed paths.
The runtime checkout remains clean under `git status --short`.
No commit or push occurs.
The root native-checker bridge test retains its absent-build skip.


Milestone: the full Python acceptance command exits 0.
Output: Ran 121 tests in 64.832s, then OK.

## Route 1 acceptance evidence

python3 -m unittest discover -s test -p 'test*.py'
Exit: 0

```text
----------------------------------------------------------------------
Ran 121 tests in 64.832s

OK
```

python3 test/fixtures/runtime_consumer/verify.py
Exit: 0

```text
PASS: 192 accepted and rejected scanner rule inputs agree with the Python port
PASS: 4908 generated raw, narrowed and bare stubs pass runtime scanning
PASS: 1636 generated cases construct, bind, call and check declared hints for every function
PASS: 607 adversarial identifier spellings with defaults and variadics in both forms and registration modes
PASS: 12 scanner input jobs generate and 30 unsafe inputs fail before emission
PASS: 880 literal container defaults construct and 580 invalid defaults fail generation
PASS: generated sync callback rejects Future<int>
```

dart analyze --fatal-infos && dart test
Exit: 2

```text
Analyzing ma-route1...

warning - plugin/pubspec.yaml:18:11 - The path '../../dart_monty2/packages/dart_monty' doesn't exist. Try creating the referenced path or using a path that exists. - path_does_not_exist

1 issue found.
```

plugin/: dart analyze --fatal-infos && dart test
Exit: 2

```text
Analyzing plugin...

warning - pubspec.yaml:18:11 - The path '../../dart_monty2/packages/dart_monty' doesn't exist. Try creating the referenced path or using a path that exists. - path_does_not_exist

1 issue found.
```

Async mutation evidence:

```text
RUN pyi.async.mutated exit=1
MODEL DIFFERENCE {"path":["declarations",0,"shape","async"],"generated":true,"manual":false}
RUN manual.async.mutated exit=1
MODEL DIFFERENCE {"path":["declarations",0,"shape","async"],"generated":false,"manual":true}
```

Changed files:

```text
LOG.md
README.md
lib/src/hostgen/emit.py
plugin/lib/src/binding_collision.dart
plugin/lib/src/invalid_declaration.dart
plugin/lib/src/invalid_stub.dart
plugin/lib/src/unproven_binding.dart
plugin/test/advice_agreement_test.dart
plugin/test/collision_agreement_test.dart
plugin/test/declaration_agreement_test.dart
plugin/test/stub_agreement_test.dart
test/fixtures/runtime_consumer/agreement/generated.dart.txt
test/fixtures/runtime_consumer/bin/probe.dart
test/fixtures/runtime_consumer/bin/probe.g.dart
test/fixtures/runtime_consumer/construction_probe.py
test/fixtures/runtime_consumer/hostgen.manifest.json
test/fixtures/runtime_consumer/hostgen/bin/probe/free.agreement.json
test/fixtures/runtime_consumer/hostgen/bin/probe/nominal.agreement.json
test/fixtures/runtime_consumer/hostgen/bin/probe/runtime.agreement.json
test/fixtures/runtime_consumer/hostgen/bin/probe/runtime.bare.pyi
test/fixtures/runtime_consumer/hostgen/bin/probe/runtime.declarations.json
test/fixtures/runtime_consumer/hostgen/bin/probe/runtime.narrowed.pyi
test/fixtures/runtime_consumer/hostgen/bin/probe/runtime.raw.pyi
test/fixtures/runtime_consumer/pubspec.yaml
test/fixtures/runtime_consumer/runtime.pyi
test/fixtures/runtime_consumer/verify.py
test/test_emit.py
test/test_runtime_agreement.py
tool/agreement_observer.dart.txt
tool/runtime_agreement.py
```

Unverified: exact Dart acceptance requires the sibling runtime path and local HTTP socket access.
The optional native-checker bridge and two runtime result-contract tests retain their existing skips.
