import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

void require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

YamlMap pubspec(String directory) =>
    loadYaml(File('$directory/pubspec.yaml').readAsStringSync()) as YamlMap;

Future<void> main() async {
  final root = File.fromUri(Platform.script).parent.parent.path;
  for (final directory in [root, '$root/plugin']) {
    final spec = pubspec(directory);
    final name = spec['name'] as String;
    require(spec['version'] == '0.160.0', '$name version');
    require(spec['publish_to'] == null, '$name publish destination');
    for (final key in [
      'description',
      'repository',
      'homepage',
      'issue_tracker',
    ]) {
      require((spec[key] as String).isNotEmpty, '$name $key');
    }
    require((spec['environment'] as YamlMap)['sdk'] == '^3.14.0', '$name SDK');
    for (final key in ['dependencies', 'dev_dependencies']) {
      final dependencies = spec[key] as YamlMap;
      require(
        !dependencies.containsKey('dart_monty'),
        '$name runtime coupling',
      );
      for (final entry in dependencies.entries) {
        require(entry.value is String, '$name ${entry.key} must use pub.dev');
      }
    }
    if (directory.endsWith('/plugin')) {
      require(
        (spec['dependencies'] as YamlMap)['monty_analysis'] == '^0.160.0',
        'Plugin must use the matching hosted tool',
      );
    }

    final configFile = File('$directory/.dart_tool/package_config.json');
    final config =
        jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
    final packages = <String, String>{};
    for (final value in config['packages'] as List<dynamic>) {
      final package = value as Map<String, dynamic>;
      packages[package['name'] as String] = configFile.uri
          .resolve(package['rootUri'] as String)
          .toFilePath();
    }
    final visited = <String>{};
    void checkRuntime(String packageName) {
      if (!visited.add(packageName)) return;
      final path = packages[packageName]!;
      final package = pubspec(path);
      require(package['hooks'] == null, '$packageName has hooks');
      require(
        !Directory('$path/hook').existsSync(),
        '$packageName has native hooks',
      );
      require(
        !packageName.startsWith('native_assets') &&
            !packageName.startsWith('native_toolchain'),
        '$packageName is a native build dependency',
      );
      for (final dependency
          in (package['dependencies'] as YamlMap?)?.keys ?? []) {
        checkRuntime(dependency as String);
      }
    }

    checkRuntime(name);

    final result = await Process.run(
      Platform.resolvedExecutable,
      ['--suppress-analytics', 'pub', 'publish', '--dry-run'],
      workingDirectory: directory,
      environment: {'TERM': 'dumb', 'NO_COLOR': '1'},
    );
    final output = '${result.stdout}\n${result.stderr}';
    final report = File('${Directory.systemTemp.path}/a5-$name-dry-run.log');
    report.writeAsStringSync(output);
    stdout.writeln('$name dry-run exit ${result.exitCode}: ${report.path}');
    stdout.writeln(
      output.split('\n').reversed.take(24).toList().reversed.join('\n'),
    );

    final paths = <String>{};
    final parents = <String>[];
    final row = RegExp(r'^([│ ]*)[├└]── (.+?)(?: \([^)]*\))?$');
    for (final line in output.split('\n')) {
      final match = row.firstMatch(line);
      if (match == null) continue;
      final depth = match[1]!.length ~/ 4;
      require(depth <= parents.length, 'Unexpected pub file tree: $line');
      parents.length = depth;
      parents.add(match[2]!);
      paths.add(parents.join('/'));
    }
    require(paths.isNotEmpty, '$name has no published file list');
    for (final path in [
      'pubspec.yaml',
      'README.md',
      'LICENSE',
      'CHANGELOG.md',
    ]) {
      require(paths.contains(path), '$name archive lacks $path');
    }
    final assets = directory == root
        ? [
            'bin/hostgen.dart',
            'lib/src/hostgen/emit.py',
            'lib/src/hostgen/hostgen.dart',
            'lib/src/hostgen/manifest.dart',
          ]
        : ['lib/main.dart'];
    for (final asset in assets) {
      require(paths.contains(asset), '$name archive lacks $asset');
    }
    for (final path in paths) {
      require(
        !RegExp(
          r'(^|/)(native|hook|hooks|build|coverage|\.dart_tool|__pycache__|test|tool)(/|$)',
        ).hasMatch(path),
        '$name includes build or development files: $path',
      );
      require(
        !path.endsWith('pubspec_overrides.yaml'),
        '$name includes overrides',
      );
      require(!path.endsWith('pubspec.lock'), '$name includes a lockfile');
    }
    stdout.writeln(
      '$name package checks pass (${paths.length} archive entries).',
    );

    final staged = Directory.systemTemp.createTempSync('a5-hosted-$name-');
    try {
      for (final path in paths) {
        final source = File('$directory/$path');
        if (!source.existsSync()) continue;
        final target = File('${staged.path}/$path');
        target.parent.createSync(recursive: true);
        source.copySync(target.path);
      }
      final hosted = await Process.run(Platform.resolvedExecutable, [
        '--suppress-analytics',
        'pub',
        'publish',
        '--dry-run',
      ], workingDirectory: staged.path);
      final hostedOutput = '${hosted.stdout}\n${hosted.stderr}';
      File('${Directory.systemTemp.path}/a5-$name-hosted-dry-run.log')
          .writeAsStringSync(hostedOutput);
      stdout.writeln('$name hosted dry-run exit ${hosted.exitCode}');
      stdout.writeln(
        hostedOutput.split('\n').reversed.take(16).toList().reversed.join('\n'),
      );
      final unpublishedTool =
          name == 'monty_analysis_plugin' &&
          hosted.exitCode == 69 &&
          hostedOutput.contains(
            'could not find package monty_analysis at https://pub.dev',
          );
      require(
        hosted.exitCode == 0 || unpublishedTool,
        '$name hosted validation fails: $hostedOutput',
      );
    } finally {
      staged.deleteSync(recursive: true);
    }
  }
}
