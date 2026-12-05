import 'package:test/test.dart';

import '../tool/check_packages.dart';

void main() {
  const tool = 'monty_analysis';
  const plugin = 'monty_analysis_plugin';
  const absentTool =
      'could not find package monty_analysis at https://pub.dev, '
      'version solving failed';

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
