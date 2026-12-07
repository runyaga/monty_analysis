# monty_analysis

Optional development tools for `dart_monty` host bindings.
This repository is its own work stream and targets the `dart_monty` 0.160.0
release, as directed in [dart_monty2 issue #915](https://github.com/runyaga/dart_monty2/issues/915).
The package version is `0.160.0`. Dart 3.14 or later is required.

`dart_monty` never depends on `monty_analysis`.
Applications can use `dart_monty` without these development tools.
These tools bring their own analyzer dependencies.
Generation requires Python, while freshness checks do not.

## Tools

- `hostgen` reads `@PythonStubs` declarations or `.pyi` files.
  It generates typed Dart host bindings, Python signature presentations, and declaration and agreement artifacts.
  It records input and output hashes in
  `hostgen.manifest.json`.
- `hostgen --check` checks the manifest for stale bindings. It does not
  require Python and does not regenerate files.
- The analyzer plugin reports stale generated bindings and raw registrations
  that use names from generated declarations.

The hosted package excludes native checker assets and build tools.
The native literal checker is outside the 0.160.0 release scope.
Default installation needs no native assets or build hooks.

## Add it to a dart_monty application

Add this development dependency to your application's `pubspec.yaml`.
Keep `dart_monty` in the application's runtime dependencies.

```yaml
dev_dependencies:
  monty_analysis: ^0.160.0
```

Run these commands from the application directory.

```sh
dart pub get
dart run monty_analysis:hostgen
dart run monty_analysis:hostgen --check
```

Generation requires Python 3.10 or later on `PATH`. `HOSTGEN_PYTHON` selects
another Python executable. Commit generated bindings in the consumer so
runtime use and freshness checks do not need Python.

Freshness covers annotated sources, `.pyi` files, supplements, dependency
stubs, pubspec options, and the installed generator's code and package identity.
The manifest hashes generated Dart, all signature presentations, declaration
artifacts, agreement probes, and the conversion policy file.
`--check` returns exit code 1 for changed or missing files and invalid manifests.
Schema 1 manifests require regeneration.
The plugin checks annotated declarations and libraries configured through
`dart_monty.hostgen`, including file workflows without annotations.

For a file-based declaration, configure `dart_monty.hostgen` in the
application's `pubspec.yaml`. The named library imports the applicable
`dart_monty` host APIs and declares its generated file with a `part` directive.
The supplement file provides typed default recipes and policies required by the declaration.

```yaml
dart_monty:
  hostgen:
    tools:
      stubs: stubs/tools.pyi
      library: lib/tools.dart
      supplement: lib/tools.dart
      integers: int
```

Generated free-function factories return `HostBindings`.
Generated module factories return `ExternalModule.declared` values for `HostBindings(modules:)`.
Each callback receives `HostCall` and its generated argument object.
Registration uses `HostSignature.bindSync` for `def` and `HostSignature.bindAsync` for `async def`.
Async callbacks and generated host methods return `Future<R>`.
Both binders preserve Python names and docstrings.
Classes, decorators, re-exports and annotated module values require hand-written declarations.
Nominal codec annotations fail generation because the runtime cannot resolve their declared hints.
Python identifiers must normalize to ASCII for runtime stub scanning.

## Enable analyzer checks

Add the hosted plugin to the application's `analysis_options.yaml`:

```yaml
plugins:
  monty_analysis_plugin: ^0.160.0
```

Restart the Dart Analysis Server, then run `dart analyze`.
The plugin resolves dependencies separately from the application.
See the [plugin README](https://github.com/runyaga/monty_analysis/tree/main/plugin) for details.

## Global command

```sh
dart pub global activate monty_analysis 0.160.0
hostgen
hostgen --check
```

Run `hostgen` from the consumer directory. Generation requires Python 3.10 or later.
Freshness checks do not require Python.

## Work on this package

```sh
dart pub get
(cd plugin && dart pub get)
dart analyze --fatal-infos
(cd plugin && dart analyze --fatal-infos)
dart test
(cd plugin && dart test)
dart run tool/check_packages.dart
python3 -m unittest discover -s test -p 'test_*.py' -v
```

The native bridge test requires a local checker build and reports a skip
when that asset is absent. The Python golden test invokes `dart format`.
The runtime fixture builds the checkout’s locked native worker under `.dart_tool/worker`.
`DART_MONTY_WORKER` selects an existing matching worker.
For an offline environment, add `--offline` to `dart pub get`. If telemetry
cannot write to the user's home directory, put `--suppress-analytics` directly
after `dart`.

The plugin's local `pubspec_overrides.yaml` selects the parent checkout for development.
Published archives exclude overrides and use hosted dependencies.
The package check validates pub archives, metadata, and resolved runtime dependencies.
Static checks reject percent signs in directive URIs and unknown SDK libraries from the running SDK's library list.
Each archive enters a clean directory and an isolated local hosted server.
A consumer fetches each package with `dart pub get` and analyzes imports of every public library with `--fatal-infos`.
A kernel entrypoint imports every library under `lib/`, including `src/`, and loads literal asset paths through `packageAssetFile`.
The checker compiles and runs that entrypoint. Each toolchain failure fails the check.
The hosted plugin consumer also enables the plugin in `analysis_options.yaml` and requires clean analysis.
CI runs these checks by default.

The checker prints each dry-run status and output tail. Publish `monty_analysis` before `monty_analysis_plugin`.
Every dry run requires exit 0 and zero warnings.
An absent hosted tool produces `BLOCKED_ON_PUBLISH` and exit 69 after the local toolchain checks pass.
Other dry-run failures produce `FAILED` and exit 65, including worktree warnings.
`dart run tool/check_packages.dart --local-hosted` also uses the local server for hosted publication dry runs.
The server proxies other packages to pub.dev. The local checks prove neither publication nor availability on pub.dev.

The root archive excludes `plugin/`.
Pub also applies this exclusion to plugin dry runs inside the repository.
The checker uses `GIT_CEILING_DIRECTORIES` for the plugin's worktree check to prevent ancestor ignore rules.

```sh
dart pub publish --dry-run
(cd plugin && GIT_CEILING_DIRECTORIES="$PWD/.." dart pub publish --dry-run)
```
