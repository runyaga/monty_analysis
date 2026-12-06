# monty_analysis under the `.pyi` declaration contract

## Scope

This plan adapts monty_analysis to the accepted #1016 decision,
`docs/adr/NNNN-pyi-declaration-contract.md` at dart_monty2 `e8f0c18e7`.
Local citations refer to monty_analysis `ab6d724`.
Runtime citations refer to dart_monty2 `origin/main` at `a3c2c2d12`.
Nothing in this plan is implemented before review.

## Simplest change first

The 0.160 declarations plan weighs shipping 0.160 with raw APIs only, with
declarations internal and the contract after 0.160.
Under that outcome, every rule registered in `plugin/lib/main.dart` loses its input:

- Hostgen output calls `HostTypes` (`lib/src/hostgen/emit.py:553` to
  `lib/src/hostgen/emit.py:610`) and the declaration builders
  (`lib/src/hostgen/emit.py:968` to `lib/src/hostgen/emit.py:1156`).
  That output stops compiling when #1024 makes them internal.
- `monty_invalid_declaration`, `monty_binding_collision` and
  `monty_unproven_binding` inspect builder calls and `HostBindings` contents.
- `monty_invalid_stub` checks stubs only in checkouts with declared bindings
  (`plugin/lib/src/invalid_stub.dart:79`). The runtime scans manual stubs only
  when declarations exist (`packages/dart_monty/lib/src/core/host_bindings.dart:132`).
- `monty_raw_registration` reports raw `ExternalFunction` values inside
  `HostBindings` or `ExternalModule.declared`
  (`plugin/lib/src/unproven_binding.dart:176`, `plugin/lib/src/unproven_binding.dart:206`).
- `monty_stale_binding` and the regenerate fix check hostgen output.

`monty_python_literals` (`lib/src/literal_check/rule.dart:12`) inspects raw
feed calls, but the plugin does not register it. It is the deferred native
checker in `docs/design/LINTER.md`.

The smallest change is:

1. Do not release monty_analysis for 0.160.
2. Pin the dart_monty2 checkout in `.github/workflows/ci.yml` to a commit
   before #1024. The checkout has no `ref`, so CI compiles against
   dart_monty2 main and fails once the builders become internal.
3. Close G6 as not applicable to 0.160 on #915.

Everything after this section applies only if 0.160 ships a public declaration
route, or applies after 0.160.

## Changes that follow from the accepted ADR

| Change | Reason |
| --- | --- |
| Do not lower `.pyi` classes onto `HostClass.declared` | Hostgen rejects classes (`lib/src/hostgen/emit.py:701`). `HostClass.declared` becomes internal. The contract route for declared classes is open. |
| Retire `monty_invalid_declaration` | It checks builder calls, which users can no longer write. |

Retiring the rule removes its code, tests, fixtures and agreement tests in one PR.

## Changes that wait on the contract schema

The schema draft is `docs-draft/declaration-contract.md` on dart_monty2 branch
`docs/1016-d2-contract`. It is under review and is not a build target.

- **Hostgen output stage.** Hostgen emits the loadable contract and typed
  adapters instead of builder calls. The adapter representation is open.
- **Rule implementation.** The ADR requires one implementation of each
  declaration rule, shared with the runtime, and Monty owns Python
  declaration semantics. emit.py's copies go once that implementation exists.
  The extraction prototype uses `native/check_only`, which pins Monty at
  revision `46a2daa` (`native/check_only/Cargo.toml:13`). That pin must match
  the 1.6.0 runtime pin.
- **Freshness.** `hostgen --check` keeps hashing `.pyi` inputs, Dart inputs
  and generated adapters without Python. Whether the contract's own version
  and content identity join the manifest depends on the schema.
- **Linter PRs 9 and 10.** Both read declarations from the contract artifact.
- **`monty_binding_collision`.** Declared names come from the contract. Its
  checkout side reads the same open routes as `monty_invalid_stub`.
- **`monty_unproven_binding` and `monty_raw_registration`.** The ADR requires
  advisories for recipes, codecs, dynamic registrations and `Any`. These rules
  carry over to whatever public registration route replaces `HostBindings`.
- **`monty_invalid_stub`.** It reads `hostBindings`, `typeCheckStubs` and
  `externalModules` from `Monty.checkout`, `Monty.withSession` and
  `SessionConfig` (`plugin/lib/src/invalid_stub.dart:162`). The public
  checkout route and the disposition of `HostBindings` are open in the ADR.

## Release gates

G6 condition 1 compares generated and hand-written consumers of the public
builders. Neither consumer exists after #1024.
Condition 2, `hostgen --check` without Python, carries over to the contract
manifest.
Condition 3 is a hosted `pub publish --dry-run`. The owner declined a pub.dev
release for 0.160. Whether the dry run still gates is open.

## Questions for review

1. Is pinning CI and skipping the 0.160 release the simplest correct outcome
   if 0.160 ships raw APIs only?
2. Should the rule retirements land now, or wait with the rest so main keeps
   one consistent state until the owner decides?
3. Is anything in this plan larger than the ADR requires?
