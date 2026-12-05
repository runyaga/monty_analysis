# monty_analysis

Optional development tools for `dart_monty` host bindings and Python literals.
This repository is its own work stream and targets the `dart_monty` 0.160.0
release, as directed in [dart_monty2 issue #915](https://github.com/runyaga/dart_monty2/issues/915).
The package version is `0.160.0-dev.1` while this seed is under development.

`dart_monty` never depends on `monty_analysis`. Applications that use
`dart_monty` do not need this package, its analyzer dependencies, Python,
or the native checker unless they choose these development tools.

## Tools

- `hostgen` reads `@PythonStubs` declarations or `.pyi` files and generates
  typed Dart host bindings, Python signature presentations, and declaration
  and agreement artifacts. It records input and output hashes in
  `hostgen.manifest.json`.
- `hostgen --check` checks the manifest for stale bindings. It does not
  require Python and does not regenerate files.
- The analyzer plugin reports stale generated bindings and raw registrations
  that use names from generated declarations.
- The optional Python literal rule checks non-interpolated string literals
  passed to `dart_monty` methods named `feedRun`, `feedStart`, or `feed`.
  It uses a native check-only process and maps Python diagnostics back to
  Dart source positions. It does not execute the Python program.
- `native/check_only/build.py` builds the pinned Monty 1.7.0 checker and
  records its hash in `assets.json`. The comparison lock pins Monty 1.5.0.
  The default build produces only the 1.7.0 executable.

## Add it to a dart_monty application

For a checkout next to this repository, add this development dependency to
its `pubspec.yaml`. Keep `dart_monty` in the application's runtime dependencies.

```yaml
dev_dependencies:
  monty_analysis:
    path: ../monty_analysis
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
The supplement file provides any codecs or policies the declaration needs.

```yaml
dart_monty:
  hostgen:
    tools:
      stubs: stubs/tools.pyi
      library: lib/tools.dart
      supplement: lib/tools.dart
      integers: int
```

## Enable analyzer checks

For sibling checkouts, add the plugin to the application's
`analysis_options.yaml`. The plugin has a separate dependency resolution.

```yaml
plugins:
  monty_analysis_plugin:
    path: ../monty_analysis/plugin
```

Python literal checking is off by default. To opt in, first build the
checker from this repository root with Rust 1.99.0 and Cargo available.

```sh
python3 native/check_only/build.py --build
```

Then add this configuration beside `plugins` in the application's options.

```yaml
monty_analysis:
  check_python_literals: true
  # Optional Python declarations visible to the checked program
  global_stub: |
    def scale(value: int) -> int: ...
```

`modules` maps Python module names to stub source strings. `prelude` supplies
additional checker context. Missing or mismatched native assets produce a
setup diagnostic. Native binaries are local build outputs and stay out of git.
The inherited build manifest lists macOS arm64, Linux arm64 and x64, and
Windows x64. This seed's build runs on macOS arm64 only.

## Work on this package

```sh
dart pub get
(cd plugin && dart pub get)
dart analyze --fatal-infos
(cd plugin && dart analyze --fatal-infos)
python3 native/check_only/build.py --build
dart test
python3 -m unittest discover -s test -p 'test_*.py' -v
```

The native bridge test requires a local checker build and reports a skip
when that asset is absent. The Python golden test invokes `dart format`.
For an offline environment, add `--offline` to `dart pub get`. If telemetry
cannot write to the user's home directory, put `--suppress-analytics` directly
after `dart`.

See [LOG.md](LOG.md) for source revisions, merge decisions, and command results.
