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
  test('relative assets resolve from the installed package directory', () {
    const prefix = """
final entry = Isolate.resolvePackageUri(
  Uri.parse('package:monty_analysis/src/hostgen/emit.py'));
""";
    checkArchiveReferences(plugin, {
      'lib/main.dart':
          """
$prefix
final assets = entry.resolve('./');
final tool = assets.resolve('hostgen.dart');
final spec = entry.resolve(switch (name) {
  'config' => '../../../pubspec.yaml',
  _ => name,
});
""",
    }, archives);
    for (final missing in [
      '../literal_check/driver.dart',
      '../../../native/check_only/assets.json',
      '../../../missing.yaml',
    ]) {
      expect(
        () => checkArchiveReferences(plugin, {
          'lib/main.dart':
              "$prefix\nfinal missing = entry.resolve('$missing');",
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
  _ => name,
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
