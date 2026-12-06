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
