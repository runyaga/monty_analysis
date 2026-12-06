import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:isolate';

import 'package:analyzer/file_system/file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:monty_analysis/src/hostgen/freshness.dart';
import 'package:monty_analysis/src/package_asset.dart';

final class RegenerationFailure implements Exception {
  RegenerationFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef HostgenRunner = Future<void> Function(String directory, bool check);

final class BindingReplacement {
  BindingReplacement(this.path, this.before, this.after);
  final String path;
  final String? before;
  final String after;
}

final class Regeneration {
  Regeneration(this.root, this.provider, this.assets, {this.runner});
  final String root;
  final ResourceProvider provider;
  final Map<String, String Function()> assets;
  final HostgenRunner? runner;
  Map<String, String?>? _original;
  final inputStamps = <String, int>{};

  FreshnessInventory inventory(ResourceProvider source) =>
      FreshnessInventory(source, root, assets);

  String absolute(String path) {
    if (!isValidPackageAssetPath(path)) {
      throw RegenerationFailure(
        'Hostgen path must stay inside the package: $path',
      );
    }
    var current = root;
    for (final segment in path.split('/')) {
      current = provider.pathContext.join(current, segment);
      if (io.FileSystemEntity.isLinkSync(current)) {
        throw RegenerationFailure(
          'Hostgen requires regular package files: $path',
        );
      }
    }
    return current;
  }

  Map<String, String?> snapshot(ResourceProvider source) {
    final paths = <String>{};
    void walk(Folder folder) {
      if (!folder.exists) return;
      for (final child in folder.getChildren()) {
        final path = source.pathContext.relative(child.path, from: root);
        absolute(normalizedPath(path));
        if (child is Folder) {
          walk(child);
        } else if (path.endsWith('.dart')) {
          paths.add(normalizedPath(path));
        }
      }
    }

    for (final name in ['bin', 'lib']) {
      walk(source.getFolder(absolute(name)));
    }
    final current = inventory(source);
    paths.addAll({
      ...current.inputs.where((path) => !path.startsWith('@monty_analysis/')),
      ...current.outputs,
      'hostgen.manifest.json',
    });
    return {
      for (final path in paths.toList()..sort())
        path: source.getFile(absolute(path)).exists
            ? source.getFile(absolute(path)).readAsStringSync()
            : null,
      for (final entry in assets.entries) entry.key: entry.value(),
    };
  }

  void validate() {
    final original = _original;
    if (original == null) throw StateError('Regeneration has no snapshot');
    for (final source in [provider, PhysicalResourceProvider.INSTANCE]) {
      final current = snapshot(source);
      if (current.length != original.length ||
          original.entries.any((entry) => current[entry.key] != entry.value)) {
        throw RegenerationFailure(
          'Save all hostgen inputs and request Regenerate Monty bindings again.',
        );
      }
    }
  }

  Future<List<BindingReplacement>> compute() async {
    _original = snapshot(provider);
    inputStamps.clear();
    for (final path in _original!.keys) {
      if (path.startsWith('@monty_analysis/')) continue;
      final saved = PhysicalResourceProvider.INSTANCE.getFile(absolute(path));
      if (saved.exists) inputStamps[path] = saved.modificationStamp;
    }
    validate();
    final outputs = {...inventory(provider).outputs, 'hostgen.manifest.json'};
    final mirror = io.Directory.systemTemp.createTempSync('monty-regenerate-');
    try {
      for (final entry in _original!.entries) {
        if (entry.key.startsWith('@monty_analysis/') || entry.value == null) {
          continue;
        }
        final target = io.File('${mirror.path}/${entry.key}');
        target.parent.createSync(recursive: true);
        target.writeAsStringSync(entry.value!);
      }
      final run = runner ?? await installedRunner();
      await run(mirror.path, false);
      await run(mirror.path, true);
      validate();
      final replacements = <BindingReplacement>[];
      for (final path in outputs.toList()..sort()) {
        final target = io.File('${mirror.path}/$path');
        if (!target.existsSync()) {
          throw RegenerationFailure('Hostgen did not produce $path');
        }
        final after = target.readAsStringSync();
        if (after != _original![path]) {
          replacements.add(BindingReplacement(path, _original![path], after));
        }
      }
      return replacements;
    } on io.ProcessException catch (error) {
      throw RegenerationFailure(
        'Hostgen could not start. Install Python 3 and Dart on PATH, '
        'or set HOSTGEN_PYTHON to Python 3. $error',
      );
    } finally {
      mirror.deleteSync(recursive: true);
    }
  }
}

Future<HostgenRunner> installedRunner() async {
  final library = await Isolate.resolvePackageUri(
    Uri.parse('package:monty_analysis/'),
  );
  final entry = library?.resolve('../bin/hostgen.dart');
  final packages = await Isolate.packageConfig;
  if (entry == null || packages == null) {
    throw RegenerationFailure(
      'Cannot locate the installed monty_analysis tool.',
    );
  }
  final dart = io.File(
    '${io.File(io.Platform.resolvedExecutable).parent.path}/dart',
  ).path;
  return (String directory, bool check) => runHostgen(dart, [
    '--packages=${packages.toFilePath()}',
    entry.toFilePath(),
    if (check) '--check',
  ], directory);
}

Future<void> runHostgen(
  String executable,
  List<String> arguments,
  String directory, {
  Map<String, String>? environment,
}) async {
  final process = await io.Process.start(
    executable,
    arguments,
    workingDirectory: directory,
    environment: environment,
    runInShell: false,
  );
  final stdout = process.stdout.transform(utf8.decoder).join();
  final stderr = process.stderr.transform(utf8.decoder).join();
  final int status;
  try {
    status = await process.exitCode.timeout(const Duration(minutes: 2));
  } on TimeoutException {
    process.kill(io.ProcessSignal.sigkill);
    throw RegenerationFailure(
      'Hostgen timed out. Run hostgen from a terminal.',
    );
  }
  await stdout;
  final errors = await stderr;
  if (status != 0) {
    throw RegenerationFailure(
      'Hostgen failed ($status). Install Python 3 or set HOSTGEN_PYTHON '
      'to Python 3, then resolve generator errors.\n$errors',
    );
  }
}
