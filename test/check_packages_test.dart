import 'dart:io';

import 'package:test/test.dart';

import '../tool/check_packages.dart';

void main() {
  const tool = 'monty_analysis';
  const plugin = 'monty_analysis_plugin';
  const absentTool =
      'could not find package monty_analysis at https://pub.dev, '
      'version solving failed';

  final archives = <String, Set<String>>{
    tool: {
      'lib/src/hostgen/emit.py',
      'lib/src/hostgen/hostgen.dart',
      'pubspec.yaml',
    },
    plugin: {'lib/main.dart'},
  };
  test('archive references include imports and package assets', () {
    for (final source in [
      "import 'missing.dart';",
      "final asset = Uri.parse('package:monty_analysis/src/literal_check/rule.dart');",
    ]) {
      expect(
        () => checkArchiveReferences(tool, {'lib/main.dart': source}, archives),
        throwsStateError,
      );
    }
  });
  test('directives validate complete strings and reject interpolation', () {
    for (final source in [
      "import 'miss' 'ing.dart';",
      "export 'miss' 'ing.dart';",
      "part 'miss' 'ing.dart';",
      "import 'src/hostgen/hostgen.dart' if (dart.library.io) 'miss' 'ing.dart';",
      r"import '${name}.dart';",
      r"export 'src/${name}.dart';",
    ]) {
      expect(
        () => checkArchiveReferences(tool, {'lib/main.dart': source}, archives),
        throwsStateError,
        reason: source,
      );
    }
    checkArchiveReferences(tool, {
      'lib/main.dart': "import 'src/hostgen/' 'hostgen.dart';",
    }, archives);
  });

  test('directives require files even when a directory has Dart children', () {
    expect(
      () => checkArchiveReferences(
        tool,
        {'lib/main.dart': "import 'missing.dart';"},
        {
          tool: {
            'lib/missing.dart',
            'lib/missing.dart/',
            'lib/missing.dart/other.dart',
          },
        },
      ),
      throwsStateError,
    );
  });

  test(
    'asset paths reject expressions even when constants contain valid paths',
    () {
      const prefix =
          "final assets = Uri.parse('package:monty_analysis/src/hostgen/');";
      for (final reference in [
        "const path = 'missing.py'; final value = assets.resolve(path);",
        "const path = 'emit.py'; final value = assets.resolve(path);",
        "const path = 'missing.py'; final value = rule.assets.resolve(path);",
        "class Paths { static const path = 'missing.py'; } "
            "final value = assets.resolve(Paths.path);",
        "final value = assets.resolve(unknown);",
        "const path = 'emit.py'; "
            "void read(String path) { assets.resolve(path); }",
        "var path = 'emit.py'; path = 'missing.py'; "
            "final value = assets.resolve(path);",
        "final value = unknown.resolve('emit.py');",
        "final value = rule.assets.resolve(switch (name) { "
            "'config' => '../../../pubspec.yaml', _ => name });",
        r"final value = assets.resolve('${name}.py');",
        r"final value = Uri.parse('package:monty_analysis/${name}');",
      ]) {
        expect(
          () => checkArchiveReferences(plugin, {
            'lib/main.dart': '$prefix\n$reference',
          }, archives),
          throwsStateError,
          reason: reference,
        );
      }
      checkArchiveReferences(plugin, {
        'lib/main.dart':
            "final value = Uri.parse('package:monty_analysis/src/hostgen/')"
            ".resolve('emit' '.py');",
      }, archives);
    },
  );

  test('uninitialized locals cannot borrow an outer constant', () {
    const source = """
const path = 'emit.py';
void read() {
  String path;
  path = 'missing.py';
  Uri.parse('package:monty_analysis/src/hostgen/').resolve(path);
}
""";
    expect(
      () => checkArchiveReferences(plugin, {'lib/main.dart': source}, archives),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'diagnostic',
          allOf(
            contains('lib/main.dart:5'),
            contains('path'),
            contains('string literal'),
          ),
        ),
      ),
    );
  });

  test('resolveUri rejects unchecked and computed URI arguments', () {
    for (final argument in [
      "Uri.parse('missing.py')",
      'unknown',
      "'emit.py' + ''",
      "('emit.py')",
      r"'${name}.py'",
    ]) {
      final source =
          "final value = Uri.parse('package:monty_analysis/src/hostgen/')"
          '.resolveUri($argument);';
      expect(
        () =>
            checkArchiveReferences(plugin, {'lib/main.dart': source}, archives),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'diagnostic',
            allOf(contains('lib/main.dart:1'), contains(argument)),
          ),
        ),
      );
    }
    expect(
      () => checkArchiveReferences(plugin, {
        'lib/main.dart':
            "final value = Uri.parse('package:monty_analysis/src/hostgen/')"
            ".resolveUri('missing.py');",
      }, archives),
      throwsStateError,
    );
  });

  test('unknown calls on asset bases fail even with literal arguments', () {
    for (final call in [
      "assets.replace(path: 'missing.py')",
      "assets.unknownUri('missing.py')",
      "alias.unknownUri('emit.py')",
      "assets..unknownUri('emit.py')",
      "Uri.parse('package:monty_analysis/src/hostgen/').unknownUri('emit.py')",
    ]) {
      final source =
          "final assets = Uri.parse('package:monty_analysis/src/hostgen/');\n"
          'final alias = assets;\nvoid read() { $call; }';
      expect(
        () =>
            checkArchiveReferences(plugin, {'lib/main.dart': source}, archives),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'diagnostic',
            allOf(
              contains('lib/main.dart:3'),
              contains('unsupported call on asset base'),
            ),
          ),
        ),
        reason: call,
      );
    }
  });

  test('path constructors require literal arguments', () {
    for (final expression in [
      'File(path)',
      'Directory(path)',
      'Uri(path: path)',
      "Uri.parse('emit.py', 0)",
      "File('emit.py', path)",
      "new File(path)",
      "new Directory(path)",
      "new Uri(path: path)",
      r"File('${name}.py')",
    ]) {
      expect(
        () => checkArchiveReferences(plugin, {
          'lib/main.dart': 'final value = $expression;',
        }, archives),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'diagnostic',
            contains('lib/main.dart:1'),
          ),
        ),
        reason: expression,
      );
    }
    for (final expression in [
      "Uri(path: 'file' '.py')",
      "File('file' '.py')",
      "Directory('dir' '/')",
    ]) {
      checkArchiveReferences(
        plugin,
        {'lib/main.dart': 'final value = $expression;'},
        {
          plugin: {'lib/file.py', 'lib/dir/file.py'},
        },
      );
    }
  });

  test('CI accepts only a clean blocked publication status', () async {
    for (final sample in [
      (0, '', '', 0),
      (
        69,
        'BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.',
        '',
        0,
      ),
      (69, '', '', 1),
      (69, '', 'BLOCKED_ON_PUBLISH', 1),
      (69, 'BLOCKED_ON_PUBLISH\nFAILED: another check', '', 1),
      (69, 'BLOCKED_ON_PUBLISH', 'unhandled exception', 1),
      (65, 'BLOCKED_ON_PUBLISH', '', 65),
    ]) {
      final result = await Process.run('bash', [
        'tool/check_packages_ci.sh',
        'bash',
        '-c',
        r'printf "%s\n" "$1"; printf "%s" "$2" >&2; exit "$3"',
        'fixture',
        sample.$2,
        sample.$3,
        '${sample.$1}',
      ]);
      expect(result.exitCode, sample.$4, reason: '$sample: ${result.stderr}');
    }
  });

  test('hosted consumer rejects an incompatible downloaded plugin', () async {
    final hosted = await LocalHostedRehearsal.start();
    final fixture = Directory('${hosted.temporary.path}/plugin')..createSync();
    try {
      File('${fixture.path}/pubspec.yaml')
          .writeAsStringSync('''name: monty_analysis_plugin
version: 0.160.0
environment:
  sdk: ^3.14.0
dependencies:
  analysis_server_plugin: ^0.3.26
''');
      Directory('${fixture.path}/lib').createSync();
      File('${fixture.path}/lib/main.dart').writeAsStringSync(
        '''import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

final plugin = MontyPlugin(0);
class MontyPlugin extends Plugin {
  MontyPlugin(int required);
  @override
  String get name => 'fixture';
  @override
  Future<void> register(PluginRegistry registry) async {}
}
''',
      );
      await hosted.stage(fixture.path);
      final result = await hosted.analyzeConsumer();
      expect(hosted.downloads[plugin], greaterThan(0));
      expect(result.exitCode, isNot(0));
      expect('${result.stdout}', contains('not_enough_positional_arguments'));
    } finally {
      await hosted.close();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('inline installed package bases resolve literal relative assets', () {
    const base =
        "(await Isolate.resolvePackageUri("
        "Uri.parse('package:monty_analysis/src/hostgen/emit.py')))!";
    checkArchiveReferences(plugin, {
      'lib/main.dart':
          "Future<void> read() async {\n"
          "$base.resolve('hostgen.dart');\n"
          "$base.resolve('../../../pubspec.yaml');\n}",
    }, archives);
    for (final missing in [
      '../literal_check/driver.dart',
      '../../../native/check_only/assets.json',
      '../../../missing.yaml',
    ]) {
      expect(
        () => checkArchiveReferences(plugin, {
          'lib/main.dart':
              "Future<void> read() async { $base.resolve('$missing'); }",
        }, archives),
        throwsStateError,
      );
    }
  });
  test('archive references reject excluded switch-selected assets', () {
    expect(
      () => checkArchiveReferences(tool, {
        'lib/main.dart': """
final asset = Uri.parse('package:monty_analysis/src/hostgen/emit.py');
final config = asset.resolve(switch (name) {
  'config' => '../../../missing.yaml',
  _ => throw StateError('unknown asset'),
});
""",
      }, archives),
      throwsStateError,
    );
  });
  test('success requires exit zero and an explicit zero warning count', () {
    expect(
      publishStatus(tool, 0, 'Package has 0 warnings.'),
      PublishStatus.passed,
    );
    expect(
      publishStatus(plugin, 0, 'Package has 0 warnings and 1 hint.'),
      PublishStatus.passed,
    );
    expect(publishStatus(tool, 0, ''), PublishStatus.failed);
    expect(
      publishStatus(tool, 65, 'Package has 0 warnings.'),
      PublishStatus.failed,
    );
  });

  test('blocked publication returns 69 and validation failures return 65', () {
    expect(packageCheckExitCode([PublishStatus.passed]), 0);
    expect(
      packageCheckExitCode([
        PublishStatus.passed,
        PublishStatus.blockedOnPublish,
      ]),
      69,
    );
    expect(
      packageCheckExitCode([
        PublishStatus.failed,
        PublishStatus.blockedOnPublish,
      ]),
      65,
    );
  });

  test('warnings fail worktree and hosted validation', () {
    for (final name in [tool, plugin]) {
      for (final code in [0, 65, 69]) {
        expect(
          publishStatus(name, code, 'Package has 1 warning.\n$absentTool'),
          PublishStatus.failed,
        );
      }
    }
    expect(
      publishStatus(tool, 0, 'Package has 2 warnings.'),
      PublishStatus.failed,
    );
    expect(
      publishStatus(plugin, 69, '1 potential issue\n$absentTool'),
      PublishStatus.failed,
    );
  });

  test('only the absent hosted tool blocks plugin publication', () {
    expect(
      publishStatus(plugin, 69, absentTool),
      PublishStatus.blockedOnPublish,
    );
    expect(publishStatus(tool, 69, absentTool), PublishStatus.failed);
    expect(publishStatus(plugin, 65, absentTool), PublishStatus.failed);
    expect(
      publishStatus(
        plugin,
        69,
        'could not find package another at https://pub.dev',
      ),
      PublishStatus.failed,
    );
    expect(
      publishStatus(plugin, 69, 'Connection refused'),
      PublishStatus.failed,
    );
  });
}
