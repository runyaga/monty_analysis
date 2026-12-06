# Explicit check-only installer

This standalone Dart package installs and launches a verified host executable.
The direct dependencies are `crypto`, `path`, and `yaml`. It contains no build hooks.
The runtime package has no dependency on this tool.

Run from the repository root after provisioning a prebuilt asset:

```sh
cd tool/check_only_install
dart --suppress-analytics pub get --offline
dart --suppress-analytics pub deps
dart --suppress-analytics run test/hook_graph.dart
cd ../..
dart --suppress-analytics run tool/check_only_install/bin/check_only_install.dart \
  --manifest native/check_only/assets.json \
  --cache /tmp/check-only-cache -- \
  signatures experiments/1016-pyi-signatures/fixtures/surface.pyi
```

The installer needs no Rust or Python installation. A producer builds the binary separately.
`native/check_only/assets.json` locates ignored local assets. It does not establish published release availability.

The trusted manifest uses schema 1 and an `assets` map keyed by host platform.
Each entry requires `sha256`, `checker_version`, `checker_revision`, and either `url` or `path`.
Filesystem paths resolve against the manifest file. Windows drive letters and UNC paths use file URIs. A URL supports HTTPS, local files, or HTTP on loopback.
HTTP on loopback supports development tests. Redirects fail explicitly.
The manifest itself needs a trusted distribution channel. A checksum does not authenticate its publisher.

The cache key includes the platform and full digest.
The installer verifies fresh files before installation and cached files before each launch.
A corrupt cache fails explicitly. Missing platforms, hashes, versions, and revisions also fail.
Before execution, the installer checks manifest pins against its supported 1.6.0 and 1.7.0 revision pairs.
The trusted manifest binds those pins to the verified binary digest.
The launcher checks the worker's response schema and Monty pin before forwarding stdout.
Worker stderr reaches stderr before response decoding and pin validation.
It preserves the worker's exit code. Installer failures use exit code 2.
The installer forwards stdin when the worker receives no arguments.
Worker execution and output collection have a 30-second timeout.
`CHECK_ONLY_WORKER_TIMEOUT_MS` sets a positive timeout in milliseconds.
Timeouts kill the worker, retain captured stderr, and return 2.
Captured stdout reaches the caller only after schema and Monty pin validation, including on timeout.
An early input pipe closure preserves the worker response and exit code.

An AOT launcher also works:

```sh
cd tool/check_only_install
dart --suppress-analytics compile exe bin/check_only_install.dart -o /tmp/check-only-install
```

Tests use an actual prebuilt worker. The optional second argument selects its Monty version:

```sh
python3 tool/check_only_install/test/install_test.py native/check_only/target/release/monty-check-only
python3 tool/check_only_install/test/install_test.py \
  native/check_only/comparison16/target/release/monty-check-only 1.6.0
INSTALLER_EXE=/tmp/check-only-install python3 tool/check_only_install/test/install_test.py \
  native/check_only/target/release/monty-check-only
INSTALL_TEST_HTTP=1 python3 tool/check_only_install/test/install_test.py \
  native/check_only/target/release/monty-check-only
```

The HTTP test requires permission to bind a loopback socket.
Only macOS arm64 installation has measured evidence in this experiment.

The graph scan checks every resolved package's pubspec `hooks`, root `hook/` directory, and native build package name.
Its directory check follows symlinks, matching `tool/check_packages.dart`.

```sh
(cd tool/check_only_install && dart --suppress-analytics run test/asset_path_test.dart)
python3 tool/check_only_install/test/hook_graph_test.py
```
