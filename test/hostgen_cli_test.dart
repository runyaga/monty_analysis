import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final root = Directory.current.path;
  final config = File('$root/.dart_tool/package_config.json').uri;
  final dart = File('${File(Platform.resolvedExecutable).parent.path}/dart');
  test('scalar module runs without a supplement', () async {
    final directory = Directory.systemTemp.createTempSync('hostgen-scalar-');
    addTearDown(() => directory.deleteSync(recursive: true));
    File('${directory.path}/pubspec.yaml').writeAsStringSync('''
name: scalar_consumer
environment:
  sdk: ^3.14.0
dart_monty:
  hostgen:
    scalar:
      integers: int
      library: scalar.dart
      stubs: scalar.pyi
''');
    File('${directory.path}/scalar.dart').writeAsStringSync('library;');
    File('${directory.path}/scalar.pyi')
        .writeAsStringSync('def add(x: int, y: int) -> int: ...\n');
    for (final check in [false, true]) {
      final result = await Process.run(Platform.resolvedExecutable, [
        '--packages=${config.toFilePath()}',
        '$root/bin/hostgen.dart',
        if (check) '--check',
      ], workingDirectory: directory.path);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    }
    expect(File('${directory.path}/scalar.g.dart').existsSync(), isTrue);
    final manifest = jsonDecode(
      File('${directory.path}/hostgen.manifest.json').readAsStringSync(),
    ) as Map<String, Object?>;
    expect((manifest['inputs'] as Map).containsKey('null'), isFalse);
  });
  for (final inline in [true, false]) {
    test('${inline ? 'inline' : 'file'} workflow freshness', () async {
      final directory = Directory.systemTemp.createTempSync('hostgen-cli-');
      addTearDown(() => directory.deleteSync(recursive: true));
      File file(String path) => File('${directory.path}/$path');
      void write(String path, String source) {
        file(path).parent.createSync(recursive: true);
        file(path).writeAsStringSync(source);
      }

      // A copied tool isolates identity mutations from the working tree.
      final tool = Directory('${directory.path}/tool')..createSync();
      for (final path in [
        'bin/hostgen.dart',
        'lib/src/hostgen/hostgen.dart',
        'lib/src/hostgen/manifest.dart',
        'lib/src/package_asset.dart',
        'lib/src/workspace_io.dart',
        'lib/src/hostgen/emit.py',
        'pubspec.yaml',
      ]) {
        write('tool/$path', File('$root/$path').readAsStringSync());
      }
      final packageConfig = jsonDecode(
        File.fromUri(config).readAsStringSync(),
      ) as Map<String, Object?>;
      for (final package in packageConfig['packages'] as List<Object?>) {
        final entry = package as Map<String, Object?>;
        entry['rootUri'] = entry['name'] == 'monty_analysis'
            ? tool.uri.toString()
            : config.resolve(entry['rootUri'] as String).toString();
      }
      write('packages.json', jsonEncode(packageConfig));
      write('pubspec.yaml', '''
name: consumer
environment:
  sdk: ^3.14.0
dart_monty:
  hostgen:
    sample:
      integers: int
      supplement: lib/supplement.dart
      dependencies:
        helper: stubs/helper.pyi
${inline ? '' : '      library: lib/sample.dart\n      stubs: stubs/sample.pyi'}
''');
      final fixtures = Directory('$root/test/fixtures/hostgen');
      write(
        'lib/sample.dart',
        File('${fixtures.path}/${inline ? 'inline' : 'file'}.dart')
            .readAsStringSync(),
      );
      write(
        'lib/supplement.dart',
        File('${fixtures.path}/supplement.dart').readAsStringSync(),
      );
      write(
        'stubs/sample.pyi',
        File('${fixtures.path}/sample.pyi').readAsStringSync(),
      );
      write('stubs/helper.pyi', 'def helper() -> int: ...\n');

      final executable = dart.existsSync()
          ? dart.path
          : Platform.resolvedExecutable;
      final compiled = await Process.run(executable, [
        'compile',
        'kernel',
        '--packages=${file('packages.json').path}',
        '${tool.path}/bin/hostgen.dart',
        '-o',
        file('hostgen.dill').path,
      ]);
      expect(compiled.exitCode, 0, reason: '${compiled.stderr}');

      Future<ProcessResult> run({
        bool check = false,
        bool source = false,
      }) => Process.run(
        executable,
        [
          '--packages=${file('packages.json').path}',
          source ? '${tool.path}/bin/hostgen.dart' : file('hostgen.dill').path,
          if (check) '--check',
        ],
        workingDirectory: directory.path,
        environment: check
            ? {'PATH': '/no-executables', 'HOSTGEN_PYTHON': '/missing/python'}
            : null,
      );
      final generated = await run();
      expect(generated.exitCode, 0, reason: '${generated.stderr}');
      final fresh = await run(check: true, source: true);
      expect(fresh.exitCode, 0, reason: '${fresh.stderr}');
      expect(fresh.stdout, contains('Python not required'));
      final manifest = jsonDecode(
        file('hostgen.manifest.json').readAsStringSync(),
      ) as Map<String, Object?>;
      final inputs = manifest['inputs'] as Map<String, Object?>;
      final outputs = manifest['outputs'] as Map<String, Object?>;
      final requiredInputs = {
        'pubspec.yaml': 'pubspec.yaml',
        'pubspec.lock': 'pubspec.lock',
        'lib/host_authoring.dart': 'lib/host_authoring.dart',
        'lib/sample.dart': 'lib/sample.dart',
        'lib/supplement.dart': 'lib/supplement.dart',
        'stubs/helper.pyi': 'stubs/helper.pyi',
        if (!inline) 'stubs/sample.pyi': 'stubs/sample.pyi',
        '@monty_analysis/emit.py': 'tool/lib/src/hostgen/emit.py',
        '@monty_analysis/hostgen.dart': 'tool/lib/src/hostgen/hostgen.dart',
        '@monty_analysis/manifest.dart': 'tool/lib/src/hostgen/manifest.dart',
        '@monty_analysis/package_asset.dart': 'tool/lib/src/package_asset.dart',
        '@monty_analysis/workspace_io.dart': 'tool/lib/src/workspace_io.dart',
        '@monty_analysis/pubspec.yaml': 'tool/pubspec.yaml',
        '@monty_analysis/bin/hostgen.dart': 'tool/bin/hostgen.dart',
      };
      const requiredOutputs = {
        'lib/sample.g.dart',
        'hostgen/upstream-divergences.md',
        'hostgen/lib/sample/sample.raw.pyi',
        'hostgen/lib/sample/sample.narrowed.pyi',
        'hostgen/lib/sample/sample.bare.pyi',
        'hostgen/lib/sample/sample.declarations.json',
        'hostgen/lib/sample/sample.agreement.json',
      };
      expect(inputs.keys, unorderedEquals(requiredInputs.keys));
      expect(outputs.keys, unorderedEquals(requiredOutputs));

      Future<void> mutate(String path, String label) async {
        final before = file(path).existsSync()
            ? file(path).readAsStringSync()
            : null;
        write(path, '${before ?? ''}\n');
        final result = await run(check: true);
        expect(result.exitCode, 1, reason: '$path: ${result.stderr}');
        expect(result.stderr, contains(label));
        if (before == null) {
          file(path).deleteSync();
        } else {
          write(path, before);
        }
      }

      for (final entry in requiredInputs.entries) {
        await mutate(entry.value, 'inputs ${entry.key}');
      }
      for (final path in requiredOutputs) {
        await mutate(path, 'outputs $path');
        final before = file(path).readAsStringSync();
        file(path).deleteSync();
        final missing = await run(check: true);
        expect(missing.exitCode, 1);
        expect(missing.stderr, contains('outputs $path'));
        write(path, before);
      }
      final restored = await run(check: true);
      expect(restored.exitCode, 0, reason: '${restored.stderr}');
      write('lib/extra.dart', '@PythonStubs() const extra = "";');
      final owner = await run(check: true);
      expect(owner.exitCode, 1);
      expect(owner.stderr, contains('annotated library set'));
      file('lib/extra.dart').deleteSync();
      write('hostgen.manifest.json', '{broken');
      final broken = await run(check: true);
      expect(broken.exitCode, 1);
      expect(broken.stderr, contains('manifest JSON'));
      file('hostgen.manifest.json').deleteSync();
      final missing = await run(check: true);
      expect(missing.exitCode, 1);
      expect(missing.stderr, contains('missing hostgen manifest'));
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
