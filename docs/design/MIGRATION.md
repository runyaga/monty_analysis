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
Under that outcome, every monty_analysis rule loses its input:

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
| Do not add `.pyi` class lowering | Hostgen rejects classes (`lib/src/hostgen/emit.py:701`). Lowering would target `HostClass.declared`, which becomes internal. |
| Retire `monty_invalid_declaration` | It checks builder calls, which users can no longer write. |
| Retire `monty_unproven_binding` and `monty_raw_registration` | They inspect builder descriptors and `HostBindings` contents. The contract owns declared shapes. |

Retiring a rule removes its code, tests, fixtures and agreement tests in one PR.

## Changes that wait on the contract schema

The schema draft is `docs-draft/declaration-contract.md` on dart_monty2 branch
`docs/1016-d2-contract`. It is under review and is not a build target.

- **Hostgen output stage.** Hostgen emits the loadable contract and typed
  adapters instead of builder calls. The adapter representation is open.
- **Rule implementation.** The ADR allows one implementation of each
  declaration rule, shared with the runtime. emit.py's copies go once that
  implementation exists. The extraction prototype uses `native/check_only`.
  Which component owns the rules is open.
- **Freshness.** The manifest records the contract's content identity and
  version. `hostgen --check` compares them without Python.
- **Linter PRs 9 and 10.** Both read declarations from the contract artifact.
- **`monty_binding_collision`.** Declared names come from the contract.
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
