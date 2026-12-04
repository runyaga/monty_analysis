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
