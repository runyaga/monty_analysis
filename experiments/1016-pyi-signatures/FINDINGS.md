# Gate B findings

The prototype extracts signature records without executing Python on Monty 1.6.0 and 1.7.0.
An explicit Dart installer runs the prebuilt binary without build hooks.
The complete option B gate remains open. Resolved types need a supported structural export API.

## Versions and scope

| Result | Monty version | Revision |
| --- | --- | --- |
| Primary extractor and installer tests | 1.7.0 | `46a2daa8a6273216bd3969d23576bfcfa998b460` |
| Differential extractor tests | 1.6.0 | `3f89dcbf82071896efb5e3ded507db4191e8d829` |

The 0.160 runtime pin stays on 1.6.0. This prototype needs no runtime pin change.
The 1.6.0 build uses `native/check_only/comparison16/Cargo.toml` and its own lockfile.
The primary build retains 1.7.0. The existing 1.5.0 comparison retains its diagnostic command.

The optional tooling rule comes from `dart_monty2/docs/adr/NNNN-host-callable-declarations.md@9cc2171cf9eac4821f059e79299277234ca2853f`.
That indexed decision carries the date 2026-12-05.
The owner record adopts option B and retains Monty 1.6.0 for 0.160.
Source: `memory/~/.claude/projects/-Users-runyaga-dev/memory/project_dm2_1016_in_research.md@mtime (2026-12-06T09:54:23.321695+00:00)`.
That memory entry has no indexed Git commit. No prior decision found defining the signature export API.
The supplied brief and spike decisions define this experiment's scope.

## Extraction

`monty-check-only signatures FILE.pyi` emits one JSON object.
The existing stdin diagnostic protocol remains available without arguments.
Exit codes are 0 for extraction, 1 for partial extraction, and 2 for setup, parser, or internal failures.
An extracted status describes traversal completion. It proves no Dart bridge safety property.

The command uses the Ruff parser and ty type resolver used by Monty's checker.
It copies Monty's private in-memory database setup and uses Monty's vendored typeshed.
It calls parser, database, inference, and diagnostic APIs. It calls no Python interpreter or Monty evaluator.
The database holds the input at `/signature_input.pyi`. It loads no adjacent application files.

Each function record contains its qualified name, byte span, decorators, async flag, parameters, and return annotation.
Each parameter contains its name, kind, original annotation, resolved annotation, binding type, and optional default record.
The binding type distinguishes `*args: float` from the local `tuple[float, ...]` value.
A missing default is null. An explicit `None` or `...` retains its source expression.
Defaults carry `status: unevaluated` and an inferred type. They contain no executable recipe or materialized value.
`checker_source_hash` identifies the embedded wrapper sources and the selected crate's dependency pins for 1.6.0 and 1.7.0.
SHA-256 consumes these raw files in this exact order, without separators:

1. `native/check_only/src/main.rs`
2. `native/check_only/src/signature_db.rs`
3. `native/check_only/src/signatures.rs`
4. The selected crate's `Cargo.toml`
5. The selected crate's `Cargo.lock`

The selected crate is `native/check_only` for 1.7.0 and `native/check_only/comparison16` for 1.6.0.
Rust embeds these bytes with `include_bytes!`. Both signature and diagnostic responses use the computed hash.
The hash includes the copied database source and extraction code. Dependency locks identify upstream revisions and crate checksums.
The hash excludes dependency source bytes, compiler inputs, and executable bytes. It does not prove a reproducible build.
The legacy 1.5.0 comparison retains its `type_check.rs` hash and has no signature command.
[evidence/source-provenance.txt](evidence/source-provenance.txt) records the input rule and digests.
The installer digest identifies the executable.
The input content digest identifies the input bytes. Qualified names are source labels, not stable nominal identities.

| Surface | Both 1.6.0 and 1.7.0 |
| --- | --- |
| Positional-only, positional-or-keyword, variadic, keyword-only, keyword variadic | Separate ordered kind records |
| Defaults | Exact expressions, presence, and inferred types |
| Invalid default | `invalid-parameter-default` diagnostic |
| `Literal["fast", "safe"]` | Resolved Literal display |
| `Optional[int]`, `Union[int, str]`, `int \| None` | Normalized union displays |
| Lists, dicts, sets, tuples | Resolved nested container displays |
| Imported typing names and local alias | `Alias` expands to `dict[str, list[int \| None]]` |
| Two overloads | Two declaration records, final callable display includes both overloads |
| Class instance methods | Qualified names, receiver binding types, and method signatures |
| Forward return annotation `"Client"` | Resolves to `Client` |
| Async function | Async flag, annotated return, and coroutine callable display |
| `staticmethod`, `classmethod` | Unresolved builtin diagnostics, Unknown callable displays, incorrect `cls` binding |
| Missing dependency | Unknown type and diagnostics |
| `Any` | Preserved as Any, without a safety proof |
| PEP 695 aliases, including `Items[T]` | Accepted declarations, alias names retained in resolved displays |
| Conditional declaration | Explicit unsupported span, partial status |

`@classmethod` mis-infers `cls` as the instance receiver `Self@create`, rather than `type[Client]`.
[evidence/surface-1.6.0.json:601-604](evidence/surface-1.6.0.json#L601-L604) records this bug.
The 1.7.0 surface output has the same binding. The surface test asserts this known limitation.

The surface fixture has 11 declarations, including two overload arms and four class methods.
The functions, diagnostics, unsupported list, and status match exactly between the two versions.
This corpus establishes 1.6.0 feasibility. It does not establish parity across all Python typing constructs.

`no_execution.pyi` contains a side-effecting default followed by a top-level raise.
Both binaries extract its declaration without creating `/tmp/1016-pyi-executed`.
This probe exercises non-execution of defaults and module statements.

## Upstream gaps and prototype limits

Monty's public checker exports diagnostics, imports, source files, and checker context.
It exposes no resolved declaration query or public database handle.
Sources: `crates/monty-type-checking/src/lib.rs@46a2daa8a6273216bd3969d23576bfcfa998b460` and `crates/monty-type-checking/src/type_check.rs@46a2daa8a6273216bd3969d23576bfcfa998b460`.
The same boundary exists at `crates/monty-type-checking/src/lib.rs@3f89dcbf82071896efb5e3ded507db4191e8d829`.

`MemoryDb` is private. The snapshot is a workaround, not a supported Monty extension API.
The 1.6.0 adaptation omits the 1.7.0 `python_environment` settings field.
Sources: `crates/monty-type-checking/src/db.rs@46a2daa8a6273216bd3969d23576bfcfa998b460` and `crates/monty-type-checking/src/db.rs@3f89dcbf82071896efb5e3ded507db4191e8d829`.

The checker pins Ruff/ty 0.0.21 in 1.7.0 and 0.0.14 in 1.6.0.
The snapshot directly depends on those matching crates.
Sources: `Cargo.toml@46a2daa8a6273216bd3969d23576bfcfa998b460` and `Cargo.toml@3f89dcbf82071896efb5e3ded507db4191e8d829`.

Monty's trimmed builtins stub contains decorator uses but no `staticmethod` or `classmethod` class definitions.
The observed unresolved-reference diagnostics agree with that source.
Sources: `crates/monty-typeshed/vendor/typeshed/stdlib/builtins.pyi@46a2daa8a6273216bd3969d23576bfcfa998b460` and `crates/monty-typeshed/vendor/typeshed/stdlib/builtins.pyi@3f89dcbf82071896efb5e3ded507db4191e8d829`.
[evidence/upstream.txt](evidence/upstream.txt) records numbered `git show` excerpts and the missing-definition searches.
The upstream repository receives no edits.

The JSON structures signatures, but resolved types remain explicitly tagged ty display strings.
A generator must not parse those strings as a stable type algebra.
Defaults retain source expressions. The prototype supplies no portable literal-value encoding or default identity model.
Overload records retain source order. The prototype supplies no structural overload-set identity or receiver-mode contract.
The command exports direct function and class-method syntax, not module export closure, inherited members, or a module graph.
Function and class type parameters, class bases, class keywords, class decorators, and annotated fields emit unsupported spans.
Their presence forces partial status. Function decorators retain their source expressions in function records.
The unsupported-parts fixture checks exact byte spans and retained methods on both versions.
Properties, re-exports, exposure metadata, and Habit-specific forms have no acceptance evidence here.
PEP 695 aliases participate in function annotation resolution. The command emits no separate alias records.
Diagnostic IDs come directly from the pinned ty version. Schema 1 does not normalize those IDs.
For the missing import in `refusals.pyi`, 1.6.0 emits `unresolved-import` and 1.7.0 emits `import-not-found`.
See [1.6.0 refusals](evidence/refusals-1.6.0.json) and [1.7.0 refusals](evidence/refusals-1.7.0.json).
Consumers must interpret IDs with `checker_version` and `checker_revision`.
Those are prototype limits. They are not claims that Monty cannot understand each form internally.
Neither the signature output nor the installer proves Dart callback compatibility, total conversion, or registration safety.

## Hookless installation

The standalone package is `tool/check_only_install`.
The package depends on `crypto`, `path`, and `yaml`.
`path` resolves filesystem paths, including Windows drive letters and UNC paths.
`yaml` reads dependency pubspecs with the package gate's parser.
The graph check rejects pubspec `hooks`, root `hook/` directories, and `native_assets*` or `native_toolchain*` package names.
Directory checks follow symlinks. The scan covers every resolved package in `package_config.json`.
[evidence/review-green-dart.txt](evidence/review-green-dart.txt) records the complete resolved graph and path checks.
A clean package copy resolves offline, passes that scan, and compiles to an executable.
The compiled launcher provisions a local prebuilt and runs its signature and stdin diagnostic commands.
The installer requires neither Rust nor Python. The producer build uses Rust.

The manifest selects the host platform, binary location, SHA-256, Monty version, and Monty revision.
Before execution, the installer requires valid SHA-256, version, and revision fields.
Version and revision must match its supported 1.6.0 or 1.7.0 pair.
The trusted manifest binds those pins to the binary digest. Response checks confirm the worker's reported pin.
The cache key contains the platform and full digest. Every launch verifies the cached bytes.
Tests cover installation, executable permissions, reuse after source removal, corruption, wrong hashes, missing hashes, and missing platforms.
Tests also cover response pin checks, stdin forwarding, and worker exit codes 0 and 1.
The source and clean-copy AOT launchers provision and launch the 1.6.0 and 1.7.0 binaries.
[evidence/review-green-installer-1.6.0.txt](evidence/review-green-installer-1.6.0.txt) records source launcher acceptance for 1.6.0.
[evidence/review-green-aot-1.6.0.txt](evidence/review-green-aot-1.6.0.txt) records AOT launcher acceptance for 1.6.0.
The stderr tests cover empty stdout, malformed JSON, and missing response pins.
Worker stderr precedes JSON decoding and response validation, including timeout failures.
The worker and output streams share a 30-second timeout, including blocked input and inherited output pipes.
`CHECK_ONLY_WORKER_TIMEOUT_MS` accepts a positive override in milliseconds.
An early input closure retains worker stdout. A timeout kills the worker and retains captured output.
Installer failures return 2.

The downloader accepts HTTPS and refuses redirects. Loopback HTTP supports development tests.
This sandbox rejects loopback socket binding. HTTP transfer and remote release publication remain unproven.
Only macOS arm64 has installation evidence. Linux, Windows, and macOS x64 have no install evidence here.
The native asset manifest still has null hashes for Linux and Windows. macOS x64 has no entry.
Trusted manifest distribution remains necessary. A matching checksum alone does not authenticate a release.

## Size and timing

Measurements use stripped release executables on macOS arm64.
Each extraction sample starts a fresh process. Filesystem caches remain warm.
Twenty samples per binary include reading the fixture, database setup, resolution, and JSON output.

| Monty | Binary bytes | Gzip bytes | Median extraction | Min–max |
| --- | ---: | ---: | ---: | ---: |
| 1.7.0 | 22,148,640 | 8,057,940 | 16.96 ms | 14.74–19.58 ms |
| 1.6.0 | 19,781,344 | 7,251,468 | 18.64 ms | 16.25–21.51 ms |

The standalone AOT installer occupies 6,618,496 bytes.
Its first local install into an empty cache takes 424.09 ms in one sample.
Its cached launch median is 148.89 ms across 20 samples, including hashing and the worker invocation.
These are local host measurements, not cold-machine or network-download measurements.
[evidence/metrics.json](evidence/metrics.json) contains hashes, raw samples, and measurement methods.
Both binaries link system `libiconv` and `libSystem`. The 1.6.0 binary also links `CoreFoundation`. Neither linkage transcript lists a Python runtime library.
[evidence/binary-linkage.txt](evidence/binary-linkage.txt) records `file` and `otool -L` for each binary.

## Checks and reproduction

Eight Python signature tests pass per version. Two installer tests pass per version through each launcher.
[evidence/installer-test.txt](evidence/installer-test.txt) records the Dart source run.
[evidence/installer-aot-test.txt](evidence/installer-aot-test.txt) records the clean-copy AOT run.
[evidence/clean-consumer.txt](evidence/clean-consumer.txt) records offline resolution, hook scanning, and AOT compilation.
The existing Dart native checker test fails against the refreshed 1.7.0 asset.
`lib/src/literal_check/driver.dart:9` pins the old source hash and rejects the new response hash.
The allowed paths exclude that driver. Its hash contract needs a follow-up change before native driver use.
[evidence/review-native-dart-test.txt](evidence/review-native-dart-test.txt) records the failure.
Scoped Dart analysis reports `No issues found!` for `lib bin test tool/check_only_install tool/check_packages.dart`.
Whole-tree analysis reports 56 issues from unresolved plugin package imports. The plugin package lacks resolved dependencies here.
The full Dart suite reports 38 passes and seven failures from denied loopback socket binding.
The publish dry run lists no `experiments/` files, then exits 69 because pub.dev is unreachable.
[evidence/publish-dry-run.txt](evidence/publish-dry-run.txt) records the archive listing and network failure.
The package gate rejects `experiments/` paths in archives.
No plugin source changes belong to this prototype.

```sh
cargo build --offline --locked --release --manifest-path native/check_only/Cargo.toml \
  --target-dir native/check_only/target
cargo build --offline --locked --release --manifest-path native/check_only/comparison16/Cargo.toml \
  --target-dir native/check_only/comparison16/target
python3 native/check_only/build.py --stage
dart --suppress-analytics pub get --offline
(cd tool/check_only_install && dart --suppress-analytics pub get --offline)
python3 experiments/1016-pyi-signatures/test_signatures.py \
  native/check_only/target/release/monty-check-only 1.7.0
python3 experiments/1016-pyi-signatures/test_signatures.py \
  native/check_only/comparison16/target/release/monty-check-only 1.6.0
python3 tool/check_only_install/test/install_test.py native/check_only/target/release/monty-check-only
python3 tool/check_only_install/test/install_test.py \
  native/check_only/comparison16/target/release/monty-check-only 1.6.0
(cd tool/check_only_install && dart --suppress-analytics run test/asset_path_test.dart)
python3 tool/check_only_install/test/hook_graph_test.py
clean_installer=$(mktemp -d /tmp/1016-installer.XXXXXX)
cp tool/check_only_install/pubspec.yaml tool/check_only_install/pubspec.lock "$clean_installer/"
cp -R tool/check_only_install/bin tool/check_only_install/test "$clean_installer/"
(cd "$clean_installer" && dart --suppress-analytics pub get --offline && \
  dart --suppress-analytics run test/hook_graph.dart && \
  dart --suppress-analytics compile exe bin/check_only_install.dart -o /tmp/1016-clean-installer)
INSTALLER_EXE=/tmp/1016-clean-installer python3 tool/check_only_install/test/install_test.py \
  native/check_only/target/release/monty-check-only
dart --suppress-analytics analyze lib bin test tool/check_only_install tool/check_packages.dart
dart --suppress-analytics test test/native_checker_test.dart
file native/check_only/target/release/monty-check-only native/check_only/comparison16/target/release/monty-check-only
otool -L native/check_only/target/release/monty-check-only
otool -L native/check_only/comparison16/target/release/monty-check-only
python3 experiments/1016-pyi-signatures/collect_evidence.py
```

Offline Cargo builds require cached dependencies and a writable Cargo home.
`build.py --stage` copies the host release executable and refreshes the selected asset digest before Dart tests.
The shell block targets macOS arm64, the measured host. `otool` is a macOS tool.
For a read-only Cargo home, use a writable `CARGO_HOME` seeded with the same cached dependencies.
The source hash can be reproduced for either selected crate:

```sh
cat native/check_only/src/main.rs native/check_only/src/signature_db.rs \
  native/check_only/src/signatures.rs native/check_only/comparison16/Cargo.toml \
  native/check_only/comparison16/Cargo.lock | shasum -a 256
```

Use `native/check_only/Cargo.toml` and `native/check_only/Cargo.lock` for 1.7.0.
The signature test recomputes this digest from the checkout and compares it with the worker response.

The installer README contains launch, AOT compilation, dependency scan, and optional HTTP test commands.
`collect_evidence.py` expects both release binaries, the selected asset, and `/tmp/1016-clean-installer`.
Generated executables, caches, and build outputs stay outside git. All edits remain uncommitted.
