# Analyzer rules for monty_analysis

## Scope and evidence

This design targets dart_monty 0.160.0 and preserves the owner's option B direction after that release.
Every proposed rule below describes intended behavior, rather than implemented behavior.
`dm2/` means the read-only checkout at `/Users/runyaga/dev/dart_monty2/`.
Runtime citations refer to commit `ee3a4c0f06be70d51d81f2d7910d6e4cae2be8e3`.
Local citations refer to this worktree at `bf7c13b`.

Factory knowledge supplies this earlier decision:
`dart_monty2/docs/adr/NNNN-host-callable-declarations.md@ee3a4c0f06be70d51d81f2d7910d6e4cae2be8e3`.
The ADR describes shared declaration data and optional generation.
Its construction-time rejection model appears at `dm2/docs/adr/NNNN-host-callable-declarations.md:49`.
That model conflicts with the owner's no-runtime-error target in this task.
The task controls this design.
The search also returns owner memories with `@mtime` identifiers, rather than commit identifiers.
Those memories describe option B and a deferred native checker.
They provide context, rather than versioned acceptance evidence.
No prior decision found for these individual analyzer rule boundaries.

The named path `dm2/packages/dart_monty/lib/src/protocol/declarations/python_rules.dart` is absent.
This design cites the declaration validators that exist.

Owner requirements set these boundaries:

- `.pyi` owns generated declarations. Hand-written `HostSignature` declarations remain supported.
- `.pyi` consumers run generation and mandatory `dart run monty_analysis:hostgen --check`.
- Other consumers keep monty_analysis optional. Runtime dependencies never point toward this package.
- Option B uses Monty's declarations and generated typed Dart adapters.
- Generated types may use BigInt, Literal enums, tuple records, and sealed union classes.
- Proven bindings prevent declaration, binding, and conversion errors before execution.
- Recipes, codecs, dynamic registration, and `Any` receive advice rather than rejection.
- Invalid Python argument values fall outside the guarantee.
- Advisory conversion failures and colliding Set or Map keys raise Python TypeError while the session survives.
- Callback exceptions reach Python as Python exceptions.
- The default installation contains no native assets.
- Any native tool supplies offline prebuilts for macOS arm64 and Windows x64.

Optional analysis cannot establish a universal runtime guarantee.
The generator, Dart compiler, and runtime boundary each need independent acceptance evidence.
Silence from the plugin means no proven violation within its checked scope.

## Candidate decisions

Each row gives one decision and its reason.
The sections below supply behavioral evidence and acceptance tests.

| Candidate | Decision | Reason |
| --- | --- | --- |
| a. Manual declaration validation | Keep | The supported secondary path bypasses `.pyi` validation. |
| b. Duplicate declarations and stub collisions | Keep | Separate valid declarations can collide within one checkout. |
| c. Embedded Python calls against scoped signatures | Defer | Scope recovery and a matching Python checker need proof before useful diagnostics. |
| d. Manual stub grammar | Keep | Hand-written stub strings bypass hostgen's scanner checks. |
| e. Dart callback type agreement | Drop | Typed binders and generated callback parameters give this job to Dart analysis. |
| f. Exact freshness and regeneration fix | Keep | Mandatory `hostgen --check` needs matching editor feedback and repair. |
| g. Unprovable Dart shapes | Keep | Advice identifies the boundary of the compile-time guarantee. |
| h. Native Python literal checker | Defer | A separate opt-in package preserves installation and release boundaries. |

Hostgen validates HostOptional placement and annotation shadowing at `lib/src/hostgen/emit.py:657` and `lib/src/hostgen/emit.py:1226`.
It checks positional defaults at `lib/src/hostgen/emit.py:1117`.
It ports the scanner grammar at `lib/src/hostgen/emit.py:55`.
The plugin registers freshness and raw-registration warnings at `plugin/lib/main.dart:47` and `plugin/lib/main.dart:58`.

## Shared analysis model

Use resolved Dart elements to recognize runtime APIs, including import prefixes and aliases.
Do not recognize constructors through their spelling alone.
Follow immutable local declarations, literal collections, and generated metadata with verified hashes.
Bound traversal by node count and reference depth.
Stop at mutable state, arbitrary calls, unresolved elements, and unsupported control flow.
Represent each field as known, invalid, or unknown, with its source span.
Unknown fields never become assumed defaults or empty collections.
Independent known violations remain reportable beside unknown fields.

Keep declaration facts separate from checkout membership and Python source scope.
Cache package facts by source content, manifest inputs, runtime version, and analyzer configuration.
Invalidate facts when imported declarations, stubs, configuration, or generated outputs change.
Suppress dependent diagnostics when stale output or an invalid declaration removes their evidence.
Skip generated files as report locations. Attribute generated facts to their hand-written owners.

Use warnings for proven violations and informational diagnostics for unknown proof boundaries.
Only freshness belongs to the mandatory `.pyi` gate.
Advice never changes generated acceptance or runtime registration.
Production analysis never imports private runtime libraries or executes user Dart or Python.
Use a bounded Dart model for the supported manual subset, backed by runtime agreement tests.
After option B, prefer versioned declaration metadata over another Python declaration validator.

## a. Manual declarations

Proposed diagnostic: `monty_invalid_declaration`.
Report a proven invalid callable or parameter name, duplicate parameter, invalid kind order, or invalid default.
Also cover repeated variadics, required positional parameters after defaults, and unsupported omission placement.
Check known descriptor representations and annotation shadowing only when their full context is available.
Do not rerun these checks on `.pyi` output.

Example setup uses `final s = HostSignature.empty().returns(HostTypes.string)`.
Fail: `s.bindSync('bad-name', (_, _) => 'ok')`.
Pass: `s.bindSync('good_name', (_, _) => 'ok')`.
The callable name check appears at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_signature.dart:28`.

Parameter name, ordering, and variadic checks appear at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_declaration_validation.dart:12`.
Default representation checks appear at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_declaration_validation.dart:113`.
Literal membership and tuple length checks appear at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_default_validation.dart:49` and `dm2/packages/dart_monty/lib/src/protocol/declarations/host_default_validation.dart:104`.
Annotation shadowing checks appear at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_declaration_validation.dart:435`.

Arbitrary builders, recipes, codecs, and callback bodies remain unknown.
Never evaluate them to infer values or conversions.
Report known structural errors independently. Route uncertain value checks to rule g.
Use Dart's type checker for ordinary assignment errors, without duplicate plugin reports.

Agreement corpus: valid and invalid names, kinds, defaults, omission, descriptor types, and shadowed hints.
Run the actual runtime constructors and validator entry points on trusted fixtures.
Run the analyzer rule on equivalent Dart expressions from the same fixture records.
Compare acceptance, field identity, and violation category for every supported static case.
Assert explicit abstention for opaque expressions. Never count abstention as agreement.

## b. Declarations and stub collisions

Proposed diagnostic: `monty_binding_collision`.
Report duplicate qualified symbols within one resolved `HostBindings` and its associated manual stubs.
Include functions, modules, class slots, receiver views, and known module factory paths.
Report both source locations, including identical text that claims a declared slot.

Example setup uses `f = s.bindSync('fetch', handler)` and `g = s.bindSync('save', handler)`.
Fail: `HostBindings(functions: [f, f])`.
Pass: `HostBindings(functions: [f, g])`.
The duplicate function check appears at `dm2/packages/dart_monty/lib/src/core/host_bindings.dart:32`.

With declared `fetch`, manual `def fetch(): ...` fails and manual `def helper(): ...` passes.
The stub collision check appears at `dm2/packages/dart_monty/lib/src/core/host_bindings.dart:148`.
Class, module, and factory checks appear at `dm2/packages/dart_monty/lib/src/core/host_bindings.dart:526` and `dm2/packages/dart_monty/lib/src/core/host_bindings.dart:601`.

Trace manual stubs only when a checkout or configuration visibly connects them to those bindings.
Separate `HostBindings` values never share a presumed namespace.
Never execute factories or flatten unknown spreads into empty lists.
A known duplicate in a partial list remains provable.
An unknown factory result or dynamic registration receives rule g advice.
Unclassifiable stub text receives rule d before collision analysis.

Agreement corpus: duplicates, nested modules, classes, receivers, factory paths, and unrelated symbols.
Runtime fixtures construct bindings and configure their stub projections through supported checkout APIs.
Analyzer fixtures receive the same namespace records and compare conflict paths and categories.
Include separate checkouts, equal stub text, unknown spreads, and dynamic maps as negative controls.

## d. Manual stub grammar

Proposed diagnostic: `monty_invalid_stub`.
Report constant manual stub text that the runtime scanner refuses in a proven declared checkout.
Cover global stubs and known `ExternalModule.stubs` attached to that checkout.
This rule checks scanner acceptance, rather than Python syntax or call compatibility.

Fail: `from tools import *` in a manual stub beside a declared binding.
Pass: `from tools import helper` in that same stub context.
The star-import refusal appears at `dm2/packages/dart_monty/lib/src/core/host_stub_symbols.dart:478`.
Scanner errors carry offsets at `dm2/packages/dart_monty/lib/src/core/host_stub_symbols.dart:19`.
The runtime invokes this scanner only with occupied declaration slots at `dm2/packages/dart_monty/lib/src/core/host_bindings.dart:148`.

Decode constant Dart strings and map Python offsets back to Dart spans.
Skip interpolated values, opaque files, and checkouts without proven declared slots.
Unknown text receives advice when the association is known.
Do not reject valid Python merely because a general Python parser disagrees with this scanner.

Agreement corpus: prefixes, Unicode, CRLF, continuations, imports, nested classes, decorators, and unsupported bindings.
Feed every case through a real runtime checkout and the Dart scanner model.
Use a reserved declaration to ensure runtime scanning occurs.
Separate grammar refusal from collision, and compare refusal categories and source offsets.
Also run hostgen's Python scanner on this corpus to detect drift among all three consumers.
The Python scanner entry appears at `lib/src/hostgen/emit.py:303`.

## f. Freshness and regeneration

Keep `monty_stale_binding`. Its present declaration appears at `plugin/lib/main.dart:58`.
Report missing or invalid manifests, owner changes, and changed or missing hashed inputs or outputs.
Fail: change `sample.pyi` after generation without updating its manifest.
Pass: regenerate successfully, then receive exit code zero from `hostgen --check`.
The CLI check appears at `lib/src/hostgen/hostgen.dart:141`.

There is no corresponding runtime validator. This rule mirrors the generation check exactly.
Both consumers already call `staleManifest` at `plugin/lib/main.dart:141` and `lib/src/hostgen/hostgen.dart:147`.
Hash normalization appears at `lib/src/hostgen/manifest.dart:5`.
Owner and input/output comparisons appear at `lib/src/hostgen/manifest.dart:23`.
Tool assets and optional inputs appear at `lib/src/hostgen/hostgen.dart:115` and `lib/src/hostgen/hostgen.dart:134`.
Supplement and dependency inputs appear at `lib/src/hostgen/hostgen.dart:323`.
Generated output inventory appears at `lib/src/hostgen/hostgen.dart:354`.

Share owner discovery, asset inventory, path normalization, and freshness evaluation between the CLI and plugin.
Hash owners, `.pyi` sources, supplements, dependencies, configuration, lockfile, authoring support, and all recorded outputs.
Include tool sources and package metadata. Preserve optional absent inputs and CRLF normalization.
Treat declared-name metadata as authoritative only after freshness succeeds.
Apply the same manifest validation policy in both consumers, including corrupt schemas and paths.
Do not imply that freshness proves semantic correctness or authenticates a manually rewritten manifest.
Scope missing-manifest reports to configured or annotated hostgen consumers.

Compare identical filesystem snapshots. Unsaved overlays get a pending-change indication, separate from the authoritative saved-file result.
Never claim CLI agreement across different snapshots.
Watch non-Dart inputs and tool assets, rather than relying on Dart node visits alone.

Quick fix title: `Regenerate Monty bindings`.
The fix invokes hostgen in an isolated package mirror using an argument list and the installed tool version.
Hostgen starts its emitter at `lib/src/hostgen/hostgen.dart:342`.
Return generated Dart, stubs, metadata, and manifest replacements as one previewable edit.
Never regenerate inside a diagnostic visitor or mutate the user's package while computing fix candidates.
Require saved inputs and unchanged source hashes before applying the edit.
Discard failed or outdated results. Preserve user files outside the generator output inventory.
The fix runs generation followed by `--check` in the mirror before offering edits.
Missing Python produces an actionable fix failure. It never makes a stale manifest fresh.
Python source remains parse-only input to the emitter, whose parser call appears at `lib/src/hostgen/emit.py:337`.

Agreement corpus: mutate every input, tool asset, owner, optional file, manifest field, and output individually.
Compare CLI exit status and stale reasons with plugin diagnostics on each saved snapshot.
Include Windows paths, CRLF, missing files, corrupt manifests, and removed configuration.
The fix test applies all edits, reruns the real CLI check, and expects no freshness diagnostic.
Also prove failure isolation, input races, new outputs, and repeated regeneration without further edits.

## g. Unprovable shapes

Proposed diagnostic: `monty_unproven_binding`, informational and non-blocking.
Report recipes, custom codecs, dynamic registrations, and `Any` at hand-written declaration or binding use sites.
Also report collection conversions without a proof that distinct keys remain distinct.
Explain the unknown field and the affected callable once per boundary.
Keep `monty_raw_registration` as a focused instance of this advice.
Limit it to a proven binding scope, rather than the package-wide declared-name list.
The present package-wide comparison appears at `plugin/lib/main.dart:246`.

Advisory example: `HostDefault<int>.recipe(id: 'count', version: 1, create: readCount)`.
Passing example: `const HostDefault<int>.value(1)` with a matching integer descriptor.
Recipes retain creators at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_default.dart:30`.
Their creators run during default preparation at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_executable.dart:67`.
Declaration validation skips recipe values at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_declaration_validation.dart:129`.
Codec conversion calls user code at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_conversion.dart:385` and `dm2/packages/dart_monty/lib/src/protocol/declarations/host_conversion.dart:585`.

This advice marks missing proof. It does not predict failure or execute a recipe, codec, or callback.
Nested unknown shapes retain their paths. Known safe generated facts suppress duplicate advice only with fresh metadata.
Do not treat Dart callback assignability as proof of value ranges, key uniqueness, or codec laws.
Allow normal per-site analyzer suppression. Suppression never expands the guarantee.

The current runtime maps argument conversion failures to TypeError at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_conversion.dart:61`.
It maps result conversion failures to HostCallbackContractError at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_conversion.dart:33`.
Encoded Set and Map collisions fail at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_conversion.dart:448` and `dm2/packages/dart_monty/lib/src/protocol/declarations/host_conversion.dart:477`.
The owner's TypeError and session-survival target therefore needs runtime work beyond these optional rules.

Agreement corpus: safe constants, opaque recipes, lawful and failing codecs, Any values, and colliding collections.
Analyzer fixtures compare advice and abstention, rather than runtime acceptance for opaque values.
Trusted runtime fixtures exercise conversions and assert Python TypeError, callback exception delivery, and subsequent session success.
Record current runtime mismatches as unmet target cases. Do not weaken assertions to match HostCallbackContractError.

## Dropped and deferred rules

Rule e needs compiler fixtures, rather than a new diagnostic.
`bindSync` accepts a typed callback at `dm2/packages/dart_monty/lib/src/protocol/declarations/host_signature.dart:23`.
Hostgen emits typed callback parameters at `lib/src/hostgen/emit.py:1058`.
Test a wrong return type and a matching return type through ordinary Dart analysis.
After B, cover BigInt, Literal enums, tuple records, sealed unions, omission, and async through generated consumer fixtures.
Dynamic callbacks remain rule g advice. Do not infer safety from casts.

Rule c waits for an opt-in checker and reliable checkout-to-source association.
Use only known literal sources and exact declared stubs for that checkout.
Distinguish undeclared host names from Python locals, imports, builtins, and dynamically supplied globals.
Abstain on unknown scope, indirect calls, dynamic imports, and unknown argument unpacking.
Later tests cover missing and excess arguments, duplicate keywords, keyword-only parameters, and positional-only names with `**kwargs`.
The runtime binder routes these arguments at `dm2/packages/dart_monty/lib/src/core/host_argument_binder.dart:149` and `dm2/packages/dart_monty/lib/src/core/host_argument_binder.dart:195`.

Rule h stays outside the default plugin and package dependency graph.
The existing literal rule requires explicit configuration at `lib/src/literal_check/rule.dart:53`.
Its driver checks native asset hashes at `lib/src/literal_check/driver.dart:21`.
Its pinned checker version is 1.7.0 at `lib/src/literal_check/driver.dart:26`.
Do not presume agreement with the owner's runtime pin from a shared product name.
Require matching checker semantics, a check-only entry point, and separate package publication before adoption.
Test both required offline platforms with networking disabled and no compiler installed.
Missing assets produce one setup diagnostic, never a clean result.
Analysis must never execute the supplied Python source.

## PR order and proof

Each PR contains 400 to 600 hand-written changed lines, including tests and prose.
Generated fixtures and binaries do not count toward that budget. Binaries remain outside git.
Split any oversized corpus or scanner work into another PR with its own passing slice.
Each implementation PR runs Dart analysis and the relevant Dart and Python tests.

| PR | Timing | Scope | What it proves |
| --- | --- | --- | --- |
| 1 | Before B | Shared freshness inventory, 450 to 550 lines | CLI and plugin agree on every mutated saved input. |
| 2 | Before B | Regeneration fix, 450 to 600 lines | One previewed edit restores `--check`, with race and failure isolation. |
| 3 | Before B | Resolved manual facts and rule a structure, 450 to 600 lines | Known names and parameter shapes match runtime acceptance. |
| 4 | Before B | Rule a defaults and annotations, 450 to 600 lines | Constant values match validators, while opaque values cause abstention. |
| 5 | Before B | Rule b known binding namespaces, 400 to 550 lines | Duplicates stay local to one binding scope. |
| 6 | Before B | Rule d lexical model, 400 to 600 lines | Prefixes, offsets, and lexical refusals match the scanner corpus. |
| 7 | Before B | Rule d binding grammar and rule b stub joins, 450 to 600 lines | Scanner decisions and qualified collision paths match runtime checkouts. |
| 8 | Before B | Rule g manual use sites and scoped raw warnings, 400 to 550 lines | Unknown shapes get advice without declaration rejection. |
| 9 | After B | Versioned declaration metadata integration, 450 to 600 lines | Fresh Monty contracts replace generated HostSignature assumptions. |
| 10 | After B | Generated compiler and conversion fixtures, 450 to 600 lines | Precise Dart types prevent mismatches and unknown conversions retain advice. |

PRs 3 through 8 cover the supported manual path without depending on generated declaration internals.
Keep their extraction adapters narrow so B changes metadata decoding rather than diagnostic policy.
PR 9 waits for B's versioned declaration artifact and source mapping contract.
PR 10 waits for its generated type and callback surface.
Runtime TypeError and session-survival acceptance remains a separate prerequisite for claiming the owner's guarantee.
Rules c and h have no scheduled implementation PR until their checker and scope prerequisites hold.

## Owner questions

Each question accepts a one-line answer. Defaults keep the design actionable.

1. Are warnings for proven violations and informational advice the desired default severities?
2. Does the regeneration fix cover only the owning library, or every job in its package? Default: every package job.
3. Does B retain source spans and proof-boundary metadata in its contract artifact? Default: require both before PR 9.
