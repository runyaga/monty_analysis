import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

void require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

YamlMap pubspec(String directory) =>
    loadYaml(File('$directory/pubspec.yaml').readAsStringSync()) as YamlMap;

enum PublishStatus { passed, blockedOnPublish, failed }

int packageCheckExitCode(Iterable<PublishStatus> statuses) {
  if (statuses.contains(PublishStatus.failed)) return 65;
  if (statuses.contains(PublishStatus.blockedOnPublish)) return 69;
  return 0;
}

PublishStatus publishStatus(String name, int code, String output) {
  final warningCounts = RegExp(r'Package has (\d+) warnings?\b')
      .allMatches(output)
      .map((match) => int.parse(match[1]!));
  if (warningCounts.any((count) => count != 0) ||
      output.contains('potential issue') ||
      output.contains('Package validation found the following errors') ||
      RegExp(r'Package validation found the following \d+ errors?')
          .hasMatch(output)) {
    return PublishStatus.failed;
  }
  if (code == 0 && warningCounts.contains(0)) return PublishStatus.passed;
  if (name == 'monty_analysis_plugin' &&
      code == 69 &&
      output.contains('could not find package monty_analysis at ') &&
      output.contains('version solving failed')) {
    return PublishStatus.blockedOnPublish;
  }
  return PublishStatus.failed;
}

Future<void> main() async {
  final root = File.fromUri(Platform.script).parent.parent.path;
  final statuses = <PublishStatus>[];
  void record(String label, PublishStatus status) {
    statuses.add(status);
    switch (status) {
      case PublishStatus.passed:
        stdout.writeln('$label: PASSED (zero warnings).');
      case PublishStatus.blockedOnPublish:
        stdout.writeln('$label: BLOCKED_ON_PUBLISH (monty_analysis absent).');
      case PublishStatus.failed:
        stderr.writeln('$label: FAILED (exit 0 and zero warnings required).');
    }
  }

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
      environment: {
        'TERM': 'dumb',
        'NO_COLOR': '1',
        'DASH__SUPPRESS_ANALYTICS': 'true',
        if (directory != root) 'GIT_CEILING_DIRECTORIES': root,
      },
    );
    final output = '${result.stdout}\n${result.stderr}';
    final report = File('${Directory.systemTemp.path}/a5-$name-dry-run.log');
    report.writeAsStringSync(output);
    stdout.writeln('$name dry-run exit ${result.exitCode}: ${report.path}');
    stdout.writeln(
      output.split('\n').reversed.take(24).toList().reversed.join('\n'),
    );
    record('$name worktree', publishStatus(name, result.exitCode, output));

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
        : ['lib/main.dart', 'lib/monty_analysis_plugin.dart'];
    for (final asset in assets) {
      require(paths.contains(asset), '$name archive lacks $asset');
    }
    for (final path in paths) {
      require(
        directory != root || (path != 'plugin' && !path.startsWith('plugin/')),
        '$name includes the plugin package: $path',
      );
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
    stdout.writeln('$name archive checks pass (${paths.length} entries).');

    final staged = Directory.systemTemp.createTempSync('a5-hosted-$name-');
    try {
      for (final path in paths) {
        final source = File('$directory/$path');
        if (!source.existsSync()) continue;
        final target = File('${staged.path}/$path');
        target.parent.createSync(recursive: true);
        source.copySync(target.path);
      }
      final hosted = await Process.run(
        Platform.resolvedExecutable,
        ['--suppress-analytics', 'pub', 'publish', '--dry-run'],
        workingDirectory: staged.path,
        environment: {
          'TERM': 'dumb',
          'NO_COLOR': '1',
          'DASH__SUPPRESS_ANALYTICS': 'true',
        },
      );
      final hostedOutput = '${hosted.stdout}\n${hosted.stderr}';
      File('${Directory.systemTemp.path}/a5-$name-hosted-dry-run.log')
          .writeAsStringSync(hostedOutput);
      stdout.writeln('$name hosted dry-run exit ${hosted.exitCode}');
      stdout.writeln(
        hostedOutput.split('\n').reversed.take(16).toList().reversed.join('\n'),
      );
      record(
        '$name hosted',
        publishStatus(name, hosted.exitCode, hostedOutput),
      );
    } finally {
      staged.deleteSync(recursive: true);
    }
  }
  exitCode = packageCheckExitCode(statuses);
  stdout.writeln(
    exitCode == 65
        ? 'FAILED: package validation requires exit 0 and zero warnings.'
        : exitCode == 69
        ? 'BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.'
        : 'PASSED: both packages pass every dry run with zero warnings.',
  );
}
