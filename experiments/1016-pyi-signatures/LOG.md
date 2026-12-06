# Gate B experiment log

Append entries only. Times use UTC. This is an experiment record, not an adopted design.

## 2026-12-06: scope and first probe

I read ANALYSIS.md and issue-1016-decisions.md from the supplied briefs directory.
The scope is structured signature extraction and explicit binary installation without Dart build hooks.
The runtime release remains on Monty 1.6.0. The primary checker remains on Monty 1.7.0.

Factory searches: `1016 Monty signature extraction check_only` and `host callable declarations optional tooling distribution hooks`.
The optional tooling rule comes from `dart_monty2/docs/adr/NNNN-host-callable-declarations.md@9cc2171cf9eac4821f059e79299277234ca2853f`.
The indexed date is 2026-12-05. No prior decision found that adopts option B or specifies a signature export API.
The supplied owner decisions permit advisory diagnostics for unprovable safety.

Monty 1.7.0 is `46a2daa8a6273216bd3969d23576bfcfa998b460`.
Monty 1.6.0 is `3f89dcbf82071896efb5e3ded507db4191e8d829`.
All upstream reads use `git -C /Users/runyaga/dev/monty show <tag>:<path>`.
The upstream repository remains untouched.

The first 1.7.0 probe resolves parameter and return annotations through ty's `SemanticModel`.
The standalone database copies Monty's private database setup. It uses Monty's vendored typeshed.
No Python interpreter or Monty evaluator runs. Defaults remain source expressions.
`staticmethod` and `classmethod` produce unresolved-reference diagnostics and Unknown callable displays.

The first Rust compile found two local API usage errors. The corrected build passes.
The first Dart pub commands resolved crypto but failed on a sandboxed telemetry file write.
`dart --suppress-analytics` avoids that write. Dart analysis reports `No issues found!`.
The first 1.6.0 build cannot create Cargo's checkout under the read-only home cache.
The comparison uses a writable temporary Cargo home with a copied Git database instead.

## 2026-12-06: completed probes

The 1.6.0 offline resolver rejects unseeded yanked transitive versions.
The existing comparison lock seeds its resolution. The saved comparison16 lock builds successfully.
The signature database needs one version conditional for `python_environment`.
Five signature tests pass on each Monty version, including invalid defaults and the no-execution fixture.
The surface records match between versions for functions, diagnostics, unsupported spans, and status.

The loopback HTTP integration test fails at socket binding with `PermissionError: Operation not permitted`.
The installer tests use local files here. The optional HTTP test remains runnable through `INSTALL_TEST_HTTP=1`.
No HTTP success is claimed.
Local provisioning, permissions, hash checks, offline cache, pin checks, stdin, and exit-code forwarding pass.
The tests pass for Dart source and for an AOT launcher compiled from a clean package copy.
The clean dependency graph contains only check_only_install and crypto 3.0.8, with zero hook directories.

The native 1.7.0 asset hash is refreshed after the build. The binary remains ignored.
The existing Dart native checker test passes: `+1: All tests passed!`.
Scoped Dart analysis reports `No issues found!`.
Initial whole-tree analysis lacks root dependencies. The Dart test command resolves those dependencies.
Whole-tree analysis then reports 56 issues from unresolved imports in the separate plugin package.
The prototype's package analysis and scoped repository analysis pass.

The final worker sizes are 22,066,080 bytes for 1.7.0 and 19,682,256 bytes for 1.6.0.
Twenty fresh-process samples per worker use warm filesystem caches.
Extraction medians are 11.72 ms for 1.7.0 and 12.59 ms for 1.6.0.
The AOT launcher's local empty-cache sample takes 501.24 ms. Its cached median is 117.20 ms.
Raw samples, hashes, structured outputs, checks, and numbered upstream excerpts are under evidence/.
FINDINGS.md distinguishes upstream API gaps from limits of the prototype.

## 2026-12-06: review corrections F1 through F10

I read the review summary and full response from `/Users/runyaga/dev/dm2-wt/out/agy-1016-p8b/`.
The edits remain within the allowed paths. This entry appends to the experiment log.

Factory searches: `check-only installer manifest checksum Monty pin` and `pyi signatures 1.6.0 experiment 1016`.
No prior installer decision found.
The owner record adopts option B and keeps Monty 1.6.0 for 0.160.
Source: `memory/~/.claude/projects/-Users-runyaga-dev/memory/project_dm2_1016_in_research.md@mtime (2026-12-06T09:54:23.321695+00:00)`.
The indexed memory has no Git commit. FINDINGS.md cites that limit and replaces its stale adoption claim.

- F1: `.pubignore` excludes experiments. The package gate rejects experiments in archives.
- F2: `.gitignore` excludes comparison16 Cargo outputs. `git check-ignore` matches its release binary.
- F3: the installer rejects absent or malformed checksum, version, and revision fields before cache access or launch.
- F3: accepted version and revision pairs match the pinned 1.6.0 and 1.7.0 builds.
- F3: the trusted manifest binds pins to the executable checksum. Worker response checks remain a separate check after launch.
- F4: the worker and output streams share a timeout. Early input closure preserves stdout and exit status.
- F4: tests cover blocked input and an inherited output pipe. Timeout failures retain captured stdout.
- F5: PEP 695 aliases participate in annotation resolution. A generic alias fixture passes on both versions.
- F6: separate source and clean-copy AOT installer transcripts record two passing tests each.
- F7: linkage transcripts cover both binaries. The 1.6.0 build also links CoreFoundation. Neither lists Python libraries.
- F8: the reproduction block resolves Dart dependencies offline, stages the native asset, and builds the clean AOT launcher.
- F9: checker16 uses its pinned crate archive hash. Signature responses include checker_source_hash.
- F9: source-provenance.txt records the derivation. The 1.5.0 and 1.6.0 type_check.rs files have identical hashes.
- F10: FINDINGS.md names the unresolved-import to import-not-found diagnostic drift and its version-specific interpretation.

Both locked offline release builds pass. The 1.6.0 build uses `/private/tmp/1016-cargo-home`.
Six signature tests pass per version. Both installer tests pass through each launcher.
Scoped Dart analysis reports `No issues found!`. The native Dart test passes without skipping.
Rust formatting and `git diff --check` pass.
The full Dart suite reports 38 passes and seven socket-permission failures in check_packages_test.dart.
The publish dry run lists no experiments, then exits 69 because pub.dev is unreachable.
HTTP installation and the local hosted package gate still lack runnable socket access in this sandbox.
The refreshed metrics and signature JSON evidence describe the rebuilt executables.
No generated binary, cache, or build output enters git. All edits remain uncommitted.

## 2026-12-06: carbon review corrections F1 through F7

I read `summary.md` and `response.md` from `/Users/runyaga/dev/dm2-wt/out/agy-1016-p8b2/`.
All repository edits stay within the owner's allowed paths. All edits remain uncommitted.

Factory searches: `check-only source hash provenance`, `hook-free package graph`, and `1016 pyi signatures check_only_install`.
No prior decision found for source hashing or installer graph checks.
The existing code and `tool/check_packages.dart` supply the behavior under review.

The regression transcripts precede the fixes:

- `evidence/review-red-signatures.txt` records missing unsupported spans and the inconsistent source hash.
- `evidence/review-red-installer.txt` records lost stderr for empty stdout, invalid JSON, and absent response pins.
- `evidence/review-red-paths.txt` records the missing filesystem path resolver.
- `evidence/review-red-hooks.txt` records accepted hooks metadata, hook directories, symlinked hooks, and native build package names.

F1 emits unsupported byte spans for function and class type parameters, class arguments, class decorators, and annotated fields.
The unsupported-parts test checks their exact source slices and partial status on both versions.
Function decorators retain their source expressions. Nested class methods remain available in partial results.

F2 documents the `classmethod` receiver bug and cites `evidence/surface-1.6.0.json:601-604`.
The surface test asserts the observed `Self@create` binding for `cls` on both versions.

F3 writes worker stderr before JSON decoding and pin validation.
Regression cases check diagnostic presence and ordering before the launcher's own error.

F4 resolves filesystem paths with `package:path` and `Uri.file`.
The Dart path test covers both Windows drive separators, UNC paths, relative paths, spaces, POSIX paths, and HTTPS URLs.
The tests run on macOS. They establish path conversion, not Windows process execution.

F5 parameterizes installer acceptance by Monty version and its revision.
Both source and clean-copy AOT launchers provision and launch the actual 1.6.0 binary.
Their tests also check offline cache reuse, stdin diagnostics, exit codes, and rejection paths.

F6 matches the package gate's pubspec hooks, root hook directory, and native build package checks.
The standalone graph scan checks every resolved package and follows root hook symlinks.
The installer uses `yaml` for the same pubspec parsing semantics as the package gate.
The fixture test covers a clean package and each rejected surface.

F7 computes the source digest from embedded wrapper sources and the selected crate manifest and lock.
The same ordered input rule covers 1.6.0 and 1.7.0, including the copied database and signature extractor.
FINDINGS.md and source-provenance.txt define the exact input and reproduction command.
The signature tests recompute the digest and check both signature and diagnostic responses.
The legacy 1.5.0 comparison retains its separate source hash rule.

Both locked offline release builds pass. Eight signature tests pass per version.
Two installer tests pass per version through each launcher. The clean-copy AOT build passes.
The Dart path test and hook graph fixture test pass. The resolved installer graph passes its scan.
Scoped Dart analysis reports `No issues found!`. Rust formatting and `git diff --check` pass.
The refreshed JSON evidence, metrics, asset digest, and source-provenance transcript describe the rebuilt binaries.
Generated binaries and caches stay ignored.

The native bridge test fails against the refreshed asset with `Bad state: invalid checker response`.
`lib/src/literal_check/driver.dart:9` pins the old source digest. The owner's allowed paths exclude this file.
That consumer needs a hash-contract update before it accepts these rebuilt workers.
`evidence/review-native-dart-test.txt` records the failure. FINDINGS.md names this remaining integration risk.
HTTP transfer and installation on other operating systems retain their documented evidence limits.

## 2026-12-06: final carbon review fixes F1 through F6

I read `/Users/runyaga/dev/dm2-wt/out/agy-1016-p8b3/summary.md` and `response.md`.
The red tests precede each code fix. All edits remain uncommitted.
Factory queries: `1016 pyi signatures class assignments` and `check_only_install worker timeout stdout`.
No prior decision found for these fixes. Existing code and tests define the current behavior.

F1 updates the Dart driver source hash after the final Rust source change.
The staged 1.7.0 asset passes `test/native_checker_test.dart` without skips.
`evidence/final-red-native-dart.txt` and `evidence/final-native-dart.txt` record the red and green runs.

F2 treats a file URI authority as a Windows path context.
The path test covers relative slash and backslash paths against a UNC manifest URI.
`evidence/final-red-paths.txt` and `evidence/final-paths.txt` record the red and green runs.

F3 emits unsupported spans for class assignments and class aliases, including nested class members.
The fixture checks exact spans for attributes, slots, method aliases, and PEP 695 aliases.
The output retains the method record and reports partial status.
Module assignments and PEP 695 aliases remain resolution inputs. Annotated assignments retain their unsupported spans.
`evidence/final-red-signatures.txt` records the missing spans before the fix.
Nine signature tests pass on each rebuilt worker.
`evidence/final-signatures-1.6.0.txt` and `evidence/final-signatures-1.7.0.txt` record those runs.

F4 and F5 replace FINDINGS.md transcript links with current commands, output, and exit codes.
Both installer tests select the requested version and revision, including fake-worker lifecycle checks.
Both versions pass both installer tests through the source and clean-copy AOT launchers.
The four `evidence/final-installer-*` and `evidence/final-aot-*` transcripts record those runs.
The reproduction block includes the 1.6.0 AOT invocation.
`evidence/final-clean-consumer.txt` records offline resolution, all eight resolved packages, and AOT compilation.
The JSON outputs, source digests, binary digests, linkage transcript, and metrics describe the rebuilt artifacts.

F6 validates response schema and Monty pins before timeout stdout reaches the caller.
The timeout cases reject malformed JSON, missing pins, wrong versions, and wrong revisions with empty stdout.
Valid timeout responses retain stdout. Worker stderr precedes launcher errors.
`evidence/final-red-installer.txt` records the unvalidated output before the fix.
The source and AOT installer transcripts record the passing regression cases for both versions.

Scoped Dart analysis passes. Whole-tree analysis reports 56 issues from unresolved plugin package imports.
The full Dart suite reports 38 passes and seven loopback socket-permission failures, with no skips.
The publish dry run excludes experiments and exits 69 because pub.dev is unreachable.
The `final-analysis`, `final-whole-analysis`, `final-dart-suite`, and `final-publish-dry-run` transcripts record these results.
Rust formatting, Dart formatting, and `git diff --check` pass.
Generated binaries and caches stay ignored. HTTP transfer and other operating systems retain their documented evidence limits.
The primary asset and driver target 1.7.0. Production work for the 0.160 pin still requires 1.6.0 selection.
