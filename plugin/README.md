# monty_analysis_plugin

Optional analyzer checks for `dart_monty` host bindings, targeting version 0.160.0.
The plugin reports stale generated files and raw registrations with generated names.
Inline declarations and file-based hostgen workflows use the same manifest checks.
Hand-written runtime declarations work without this plugin.

## Install

Use Dart 3.14 or later. Add this entry to your application's `analysis_options.yaml`:

```yaml
plugins:
  monty_analysis_plugin: ^0.160.0
```

Restart the Dart Analysis Server after changing plugin configuration.
Run analysis from the application directory:

```sh
dart analyze
```

The plugin depends on `monty_analysis` and resolves its hosted dependencies separately from the application.
The application needs no runtime dependency on `monty_analysis` or the plugin.
Applications using `dart_monty` keep it in their runtime dependencies.
See the [analyzer plugin guide](https://dart.dev/tools/analyzer-plugins) for configuration details.

## Generate and check bindings

Add the optional generator to your application's `pubspec.yaml`:

```yaml
dev_dependencies:
  monty_analysis: ^0.160.0
```

```sh
dart pub get
dart run monty_analysis:hostgen
dart run monty_analysis:hostgen --check
dart analyze
```

Generation requires Python 3.10 or later. Freshness checks do not require Python.
See the [tool README](https://github.com/runyaga/monty_analysis#readme) for hostgen configuration.

Python literal checking stays off by default.
The hosted packages exclude native checker assets and build tools.
The native checker is outside the 0.160.0 release scope.

## Development

The local `pubspec_overrides.yaml` resolves `monty_analysis` from the parent checkout.
The published package excludes this override and uses `monty_analysis: ^0.160.0`.

```sh
dart pub get
dart test
dart analyze
```
