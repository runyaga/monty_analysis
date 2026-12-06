import 'dart:convert';
import 'dart:io' as io;

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:monty_analysis/src/hostgen/freshness.dart';
import 'package:monty_analysis/src/hostgen/manifest.dart';
import 'package:monty_analysis_plugin/main.dart';
import 'package:test/test.dart';

class BindingsFixture extends AnalysisRuleTest {
  BindingsFixture([this.toolReaders]);
  final Map<String, String Function()>? toolReaders;
  @override
  void setUp() {
    rule = MontyBindings(
      toolReaders ??
          {
            for (final entry in toolAssets.entries)
              entry.key: () => resourceProvider
                  .getFile('/tool/${entry.value}')
                  .readAsStringSync(),
          },
    );
    newPackage('dart_monty').addFile('lib/dart_monty.dart', '''
class ExternalFunction {
  ExternalFunction(String name, int Function() callback);
}
''');
    super.setUp();
  }

  String prepare(bool inline) {
    final fixtures = io.Directory('../test/fixtures/hostgen');
    final source = io.File(
      '${fixtures.path}/${inline ? 'inline' : 'file'}.dart',
    ).readAsStringSync();
    final sources = {
      'lib/test.dart': source,
      'pubspec.yaml':
          '''
name: test
${inline ? '''dart_monty:
  hostgen:
    sample:
      supplement: lib/supplement.dart
''' : '''dart_monty:
  hostgen:
    sample:
      library: lib/test.dart
      stubs: stubs/sample.pyi
      supplement: lib/supplement.dart
      integers: int
'''}
''',
      if (!inline) 'stubs/sample.pyi': 'def value(x: int) -> int: ...\n',
      'lib/supplement.dart': 'const supplement = 1;\n',
      'lib/test.g.dart': '// generated bindings\n',
      'hostgen/lib/test/sample.agreement.json': '{"probes": []}\n',
      'hostgen/lib/test/sample.declarations.json': '{"declarations": []}\n',
    };
    for (final entry in sources.entries) {
      newFile('$testPackageRootPath/${entry.key}', entry.value);
    }
    for (final path in toolAssets.values) {
      newFile('/tool/$path', '// tool');
    }
    final inventory = FreshnessInventory(
      resourceProvider,
      testPackageRootPath,
      (rule as MontyBindings).assets,
    );
    for (final path in inventory.outputs) {
      if (!getFile('$testPackageRootPath/$path').exists)
        newFile('$testPackageRootPath/$path', '// generated');
    }
    newFile(
      '$testPackageRootPath/hostgen.manifest.json',
      jsonEncode({
        'schema': 2,
        'owners': [if (inline) 'lib/test.dart'],
        'declaredNames': ['value'],
        'inputs': inventory.hashes(inventory.inputs),
        'outputs': inventory.hashes(inventory.outputs),
      }),
    );
    return source;
  }

  Future<void> expectStale(String source, bool inline, String message) async {
    final declaration = parseString(content: source).unit.declarations.first;
    await assertDiagnostics(source, [
      lint(
        inline ? source.indexOf('@PythonStubs()') : declaration.offset,
        inline ? '@PythonStubs()'.length : declaration.length,
        name: 'monty_stale_binding',
        messageContainsAll: [message],
      ),
    ]);
  }
}

void main() {
  late BindingsFixture fixture;
  setUp(() {
    fixture = BindingsFixture()..setUp();
  });
  tearDown(() => fixture.tearDown());

  for (final inline in [true, false]) {
    group(inline ? 'inline' : 'file', () {
      test('fresh generated output', () async {
        final source = fixture.prepare(inline);
        await fixture.assertNoDiagnostics(source);
      });
      for (final path in [
        'lib/test.g.dart',
        'hostgen/lib/test/sample.agreement.json',
        'lib/supplement.dart',
        if (!inline) 'stubs/sample.pyi',
        'pubspec.yaml',
      ]) {
        test('changed $path', () async {
          final source = fixture.prepare(inline);
          final file = fixture.getFile('${fixture.testPackageRootPath}/$path');
          fixture.newFile(file.path, '${file.readAsStringSync()}\n');
          await fixture.expectStale(source, inline, path);
        });
      }
      test('changed declaration', () async {
        final source = fixture.prepare(inline);
        await fixture.expectStale('$source\n', inline, 'inputs lib/test.dart');
      });
      test('mismatched generated bindings', () async {
        final source = fixture.prepare(inline);
        fixture.newFile(
          '${fixture.testPackageRootPath}/lib/test.g.dart',
          '// generated for a different declaration\n',
        );
        await fixture.expectStale(source, inline, 'outputs lib/test.g.dart');
      });
      test('missing hostgen manifest', () async {
        final source = fixture.prepare(inline);
        fixture.deleteFile(
          '${fixture.testPackageRootPath}/hostgen.manifest.json',
        );
        await fixture.expectStale(source, inline, 'missing hostgen manifest');
      });
      if (!inline) {
        for (final pubspec in {
          'dart_monty removed': 'name: test\n',
          'hostgen removed': 'name: test\ndart_monty: {}\n',
          'module removed': 'name: test\ndart_monty:\n  hostgen: {}\n',
          'invalid pubspec': 'name: [\n',
        }.entries) {
          test(pubspec.key, () async {
            final source = fixture.prepare(inline);
            fixture.newFile(fixture.testPackagePubspecPath, pubspec.value);
            await fixture.expectStale(source, inline, 'inputs pubspec.yaml');
          });
        }
        test('missing pubspec', () async {
          final source = fixture.prepare(inline);
          fixture.deleteFile(fixture.testPackagePubspecPath);
          await fixture.expectStale(source, inline, 'inputs pubspec.yaml');
        });
        test('relative configured library path', () async {
          final source = fixture.prepare(inline);
          final file = fixture.getFile(fixture.testPackagePubspecPath);
          fixture.newFile(
            file.path,
            file.readAsStringSync().replaceFirst(
              'library: lib/test.dart',
              'library: ./lib/test.dart',
            ),
          );
          await fixture.expectStale(source, inline, 'inputs pubspec.yaml');
        });
      }
      test('invalid manifest', () async {
        final source = fixture.prepare(inline);
        fixture.newFile(
          '${fixture.testPackageRootPath}/hostgen.manifest.json',
          '{',
        );
        await fixture.expectStale(source, inline, 'manifest JSON');
      });
      for (final path in ['/tool/pubspec.yaml', '/tool/bin/hostgen.dart']) {
        test('changed tool $path', () async {
          final source = fixture.prepare(inline);
          fixture.newFile(path, '// changed');
          await fixture.expectStale(source, inline, '@monty_analysis/');
        });
      }
      test('unknown packaged input reports stale bindings', () async {
        final source = fixture.prepare(inline);
        final path = '${fixture.testPackageRootPath}/hostgen.manifest.json';
        final saved = jsonDecode(
          fixture.getFile(path).readAsStringSync(),
        ) as Map<String, dynamic>;
        (saved['inputs'] as Map<String, dynamic>)['@monty_analysis/unknown'] =
            sourceHash('missing');
        fixture.newFile(path, jsonEncode(saved));
        await fixture.expectStale(
          source,
          inline,
          'inputs @monty_analysis/unknown',
        );
      });
      test('missing agreement artifact', () async {
        final source = fixture.prepare(inline);
        fixture.deleteFile(
          '${fixture.testPackageRootPath}/hostgen/lib/test/sample.agreement.json',
        );
        await fixture.expectStale(
          source,
          inline,
          'outputs hostgen/lib/test/sample.agreement.json',
        );
      });
      test('new annotated owner', () async {
        final source = fixture.prepare(inline);
        fixture.newFile(
          '${fixture.testPackageRootPath}/lib/extra.dart',
          '@PythonStubs() const extra = "";',
        );
        await fixture.expectStale(source, inline, 'annotated library set');
      });
    });
  }
  test('hand-written code needs no manifest or configuration', () async {
    await fixture.assertNoDiagnostics(_registration);
  });
  test('generated name detects raw registration mismatch', () async {
    fixture.prepare(false);
    fixture.newFile(
      '${fixture.testPackageRootPath}/lib/test.dart',
      _registration,
    );
    final inventory = FreshnessInventory(
      fixture.resourceProvider,
      fixture.testPackageRootPath,
      (fixture.rule as MontyBindings).assets,
    );
    final path = '${fixture.testPackageRootPath}/hostgen.manifest.json';
    final manifest = jsonDecode(
      fixture.getFile(path).readAsStringSync(),
    ) as Map<String, dynamic>;
    manifest['inputs'] = inventory.hashes(inventory.inputs);
    fixture.newFile(path, jsonEncode(manifest));
    await fixture.assertDiagnostics(_registration, [
      fixture.lint(
        _registration.indexOf("'value'"),
        "'value'".length,
        name: 'monty_raw_registration',
      ),
    ]);
  });
  test('malformed manifest does not crash raw registration checks', () async {
    fixture.newFile(
      '${fixture.testPackageRootPath}/hostgen.manifest.json',
      '{',
    );
    await fixture.assertNoDiagnostics(_registration);
  });
}

const _registration = '''
import 'package:dart_monty/dart_monty.dart';
final host = ExternalFunction('value', () => 1);
''';
