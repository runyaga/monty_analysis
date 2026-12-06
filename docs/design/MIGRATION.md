# monty_analysis under the `.pyi` declaration contract

## Scope

This plan adapts monty_analysis to the accepted #1016 decision,
`dm2/docs/adr/NNNN-pyi-declaration-contract.md` at dart_monty2 `e8f0c18e7`.
`dm2/` means the read-only checkout at `/Users/runyaga/dev/dart_monty2/`.
Local citations refer to monty_analysis `ab6d724`.
Nothing in this plan is implemented before review.

## Simplest change first

The 0.160 declarations plan weighs shipping 0.160 with raw APIs only, with
declarations internal and the contract after 0.160.
Under that outcome, this is the smallest monty_analysis change:

1. Do not release monty_analysis for 0.160.
   Hostgen output calls `HostTypes` and the declaration builders
   (`lib/src/hostgen/emit.py:553` to `lib/src/hostgen/emit.py:607`).
   Those calls stop compiling when #1024 makes the builders internal.
   A release would ship a generator whose output cannot build.
2. Leave main as it is. Hold every change below until the 0.160 plan review
   and the owner decide the public declaration route.
3. Close G6 as not applicable to 0.160.
   Its first condition compares generated and hand-written consumers of the
   public builders. Neither consumer exists after #1024.

The cost of this option is one STATE note and one #915 comment.
Everything after this section applies only if 0.160 ships a public declaration
route, or applies after 0.160.

## Changes that follow from the accepted ADR

These do not depend on the contract schema.

| Change | Reason |
| --- | --- |
| Drop `.pyi` class lowering onto `HostBindings.classes` | It targets `HostClass.declared`, which becomes internal. |
| Retire `monty_invalid_declaration` | It checks builder calls (`plugin/lib/src/invalid_declaration.dart`). Users can no longer write them. |
| Retire `monty_unproven_binding` | Its advice targets builder descriptors, recipes and codecs (`plugin/lib/src/unproven_binding.dart`). The contract owns these shapes. |
| Narrow `monty_binding_collision` | Builder-side duplicate checks lose their input. The stub-versus-declaration check needs the declared names, which come from the contract. |
| Keep `monty_invalid_stub` | Raw `ExternalModule` stays public with `stubs`, and the runtime scanner still refuses bad stub text. |
| Keep `monty_raw_registration` as an open question | Raw `ExternalFunction` stays public. With no public declaration route the rule fires on every registration and carries no information. |
| Keep `monty_stale_binding` and the regenerate fix | `hostgen --check` stays mandatory for `.pyi` consumers. |
| Remove emit.py's declaration rule copies | The ADR allows one implementation of each declaration rule, shared with the runtime. |

`monty_raw_registration` and `monty_unproven_binding` share one rule class.
Retiring one keeps the other's code path.

Retiring a rule removes its code, tests and fixtures in one PR per rule.
The agreement tests against dart_monty validators go with the rule.

## Changes that wait on the contract schema

The schema draft is `docs-draft/declaration-contract.md` on dart_monty2 branch
`docs/1016-d2-contract`. It is under review and is not a build target.

- **Hostgen output stage.** Hostgen emits the loadable contract and typed
  adapters instead of builder calls. The adapter types follow the lossless
  adapter prototype on `exp/1016-adapter-types`.
- **Rule implementation.** Hostgen calls the single declaration-rule
  implementation instead of emit.py's copies. The extraction prototype uses
  `native/check_only`. Which component owns the rules is open.
- **Freshness.** The manifest records the contract's content identity and
  version. `hostgen --check` compares them without Python.
- **Linter PRs 9 and 10.** Both read declarations from the contract artifact.
- **Collision rule input.** Declared names come from the contract.
- **Stub rule input.** `monty_invalid_stub` reads `typeCheckStubs` and
  `externalModules` from `HostBindings` (`plugin/lib/src/invalid_stub.dart:173`).
  The disposition of `HostBindings` is open design work in the ADR.

## Release gates

G6 condition 1 needs public builders and does not survive #1024.
Condition 2, `hostgen --check` without Python, carries over to the contract
manifest.
Condition 3, `pub publish --dry-run`, is moot while the owner keeps
monty_analysis off pub.dev.

## Questions for review

1. Is skipping the 0.160 release of monty_analysis the simplest correct
   outcome if 0.160 ships raw APIs only?
2. Should the three builder-only rule retirements land now, or wait with the
   rest so main keeps one consistent state until the owner decides?
3. Should `monty_raw_registration` be removed when no public declaration
   route exists?
4. Is anything in this plan larger than the ADR requires?
