import 'dart:io';

import 'package:monty_analysis/src/hostgen/freshness.dart';
import 'package:test/test.dart';

import '../../test/hostgen_cli_test.dart' as cli;
import 'bindings_test.dart' show BindingsFixture;

void main() {
  cli.main(
    repository: Directory.current.parent.path,
    verify: (directory, check) async {
      final fixture = BindingsFixture({
        for (final entry in toolAssets.entries)
          entry.key: () {
            final file = File('${directory.path}/tool/${entry.value}');
            return file.existsSync() ? file.readAsStringSync() : '';
          },
      })..setUp();
      try {
        for (final file
            in directory.listSync(recursive: true).whereType<File>()) {
          final path = file.path.substring(directory.path.length + 1);
          if (path.startsWith('tool/') || path.endsWith('.dill')) continue;
          fixture.newFile(
            '${fixture.testPackageRootPath}/$path',
            file.readAsStringSync(),
          );
        }
        final actual = <String>{};
        for (final path in ['lib/sample.dart', 'lib/supplement.dart']) {
          final file = fixture.getFile('${fixture.testPackageRootPath}/$path');
          if (!file.exists) continue;
          final result = await fixture.resolveFile(file.path);
          for (final diagnostic in result.diagnostics) {
            if (diagnostic.diagnosticCode.lowerCaseName.split('.').last !=
                'monty_stale_binding')
              continue;
            actual.addAll(
              diagnostic.message
                  .split('Generated bindings are stale: ')
                  .last
                  .split('. Run dart run')
                  .first
                  .split(', '),
            );
          }
        }
        final expected = '${check.stderr}'
            .split('\n')
            .where((line) => line.startsWith('STALE '))
            .map((line) => line.substring(6))
            .toSet();
        expect(actual, expected);
        expect(check.exitCode, actual.isEmpty ? 0 : 1);
      } finally {
        await fixture.tearDown();
      }
    },
  );
}
