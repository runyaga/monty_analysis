# Route 1, slice 1: async declarations

Route 1 keeps the dart_monty declaration builders public. hostgen reads a
`.pyi` and emits Dart that calls them. This slice adds `async def` support and
repairs the async agreement proof. Classes are a later slice.

## Facts

- dart_monty main exports `HostSignature.bindAsync(String name,
  Future<R> Function(HostCall, A) handler, {String? docstring})`
  (`packages/dart_monty/lib/src/protocol/declarations/host_signature.dart:43`).
  No `HostRecovery` type exists on main, and `bindAsync` takes none.
- hostgen refuses `async def` with a diagnostic that names `bindAsync` and
  `HostRecovery` as missing (`lib/src/hostgen/emit.py:709`).
- The agreement proof (`tool/runtime_agreement.py`) expects that refusal: the
  `pyi.async` mutation passes through the generation diagnostic, and the
  `manual.async` mutation passes through a compiler error that says
  `bindAsync` is undefined (`tool/runtime_agreement.py:117`, `:131`, `:150`).
- Against dart_monty main, `manual.async` now fails the proof. Its mutation
  turns `.bindSync(` into `.bindAsync(` but keeps the synchronous handler, so
  the observer fails to compile (exit 2).

## Change

`emit.py` already types async callbacks and `...Host` methods as `Future<R>`
(`lib/src/hostgen/emit.py:1058`, `:1082`, `:1141`). What is missing:

1. `emit.py`: delete the async refusal (`:709`). Registration emits
   `.bindAsync(` for an async entry and `.bindSync(` otherwise (`:1075`).
   The emitted `...Shape` for an async function must report `isAsync: true`.
   `HostSignature.shape` is always synchronous and `ExternalFunction` has no
   public shape getter, so emit `HostCallableShape(parameters: ..., result:
   ..., isAsync: true)` from the signature's shape.
2. Async probes observe the resolved value or the raised error, not a pending
   future. `agreement_probes` (`emit.py:1326`) marks a probe as async and
   leaves the call text unprefixed. Each consumer adds `await` in one place:
   `tool/agreement_observer.dart.txt:188` builds `agreement.<call>`, and
   `construction_probe.py:426` to `:429` builds `<module>.<call>`, so the
   `await` goes before the qualified call, never inside it and never twice.
3. `tool/runtime_agreement.py`: async is a field difference like the others.
   The `manual.async` mutation becomes `.bindSync('sample', (_, args) {` to
   `.bindAsync('sample', (_, args) async {`. Detection for `async` uses the
   `MODEL DIFFERENCE` path check at `['declarations', 0, 'shape', 'async']`.
   Delete `ASYNC_GENERATION_DIAGNOSTIC`, `async_rejection_only` and the two
   rejection branches. The adapter `test/fixtures/runtime_consumer/agreement/generated.dart.txt`
   must compile against both a sync and an async generated parameter, for
   example by building the adapter from the callback's declared result type.
4. `test/test_runtime_agreement.py`: replace the async rejection assertions
   and the `async_rejection_only` calls with the difference-path expectation.
5. `test/test_emit.py`: replace the refusal assertions (`:130`, `:136`,
   `:1092`) with emission tests for an async function, inline and module forms.
6. Runtime consumer fixture: add one async function. `verify.py:59` and
   `construction_probe.py` (`:280`, `:407`, `:429`, `:451`) accept
   `ast.AsyncFunctionDef` and await async calls in their Python assertions.
   `test/fixtures/runtime_consumer/bin/probe.dart` supplies the new
   `Future<R>` callback, binds the manual counterpart with `bindAsync`, and
   its script awaits the call.
7. Analyzer plugin: every rule that recognises `bindSync` also recognises
   `bindAsync` (`plugin/lib/src/binding_collision.dart:153`,
   `invalid_declaration.dart:68`, `:133`, `invalid_stub.dart:86`,
   `unproven_binding.dart:187`, `:219`), with one test per rule. At
   `unproven_binding.dart:229` the receiver-descriptor branch excludes
   `bindAsync` as it excludes `bindSync`, so a callback argument is never read
   as a receiver type.
8. README lines 77 to 80 describe sync and async registration. Regenerate the
   fixtures and the manifest.

## Acceptance

Against a dart_monty2 checkout at `origin/main`:

- `python3 -m unittest discover -s test -p 'test*.py'`
- `python3 test/fixtures/runtime_consumer/verify.py` prints the PASS line for
  clean, ten field mutations, truncation and eleven restored runs
- `dart analyze --fatal-infos` and `dart test`, in the root and in `plugin/`

## Out of scope

Classes, the "generated code only" marking of the builders in dart_monty, and
any dart_monty change.
