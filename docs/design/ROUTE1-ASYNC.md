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

1. `emit.py`: accept `AsyncFunctionDef` at module level. For an async
   function, the callback parameter type is `Future<R> Function(HostCall, Args)`
   and registration emits `.bindAsync(name, (call, value) => cb(call, Args(...)))`.
   The `abstract interface class ...Host` method returns `Future<R>`.
   Delete the async refusal.
2. `tool/runtime_agreement.py`: async is a field difference like the others.
   The `manual.async` mutation becomes `.bindSync('sample', (_, args) {` to
   `.bindAsync('sample', (_, args) async {`. Detection for `async` uses the
   same `MODEL DIFFERENCE` path check as the other fields, at
   `['declarations', 0, 'shape', 'async']`. Delete `ASYNC_GENERATION_DIAGNOSTIC`,
   `async_rejection_only` and the two rejection branches.
3. Tests: replace the refusal assertions (`test/test_emit.py:130`, `:136`,
   `:1092`) with emission tests for an async function, inline and module forms.
   The runtime consumer fixture gains one async function so `verify.py` runs it
   end to end through a real worker.
4. README line 79 and the regenerated fixtures and manifest follow the change.

## Acceptance

Against a dart_monty2 checkout at `origin/main`:

- `python3 -m unittest discover -s test -p 'test*.py'`
- `python3 test/fixtures/runtime_consumer/verify.py` prints the PASS line for
  clean, ten field mutations, truncation and eleven restored runs
- `dart analyze --fatal-infos` and `dart test`, in the root and in `plugin/`

## Out of scope

Classes, the "generated code only" marking of the builders in dart_monty, and
any dart_monty change.
