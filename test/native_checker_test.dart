import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:test/test.dart';

void main() {
  final arch = switch (Abi.current()) {
    Abi.macosArm64 || Abi.linuxArm64 => 'arm64',
    _ => 'x64',
  };
  final key = '${Platform.operatingSystem}-$arch';
  final manifestFile = File('native/check_only/assets.json').absolute;
  final manifest =
      jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
  final asset =
      (manifest['assets'] as Map<String, dynamic>)[key]
          as Map<String, dynamic>?;
  final available =
      asset != null &&
      File.fromUri(manifestFile.uri.resolve(asset['path'] as String))
          .existsSync();

  test(
    'bridge checks types and stubs without executing Python',
    () async {
      final temporary = Directory.systemTemp.createTempSync(
        'monty-bridge-test-',
      );
      addTearDown(() => temporary.deleteSync(recursive: true));
      Future<Map<String, dynamic>> check(String source, {String? stub}) async {
        final request = File('${temporary.path}/request.json');
        request.writeAsStringSync(
          jsonEncode({
            'schema': 1,
            'source': source,
            'path': 'literal.py',
            if (stub != null)
              'global_stub': {'source': stub, 'path': 'host.pyi'},
          }),
        );
        final process = await Process.run(Platform.resolvedExecutable, [
          '--suppress-analytics',
          '--packages=${File('.dart_tool/package_config.json').absolute.path}',
          'run',
          'lib/src/literal_check/driver.dart',
          manifestFile.path,
          request.path,
        ]);
        expect(
          process.exitCode,
          0,
          reason: '${process.stderr}\n${process.stdout}',
        );
        return jsonDecode(process.stdout as String) as Map<String, dynamic>;
      }

      expect(
        (await check('raise RuntimeError("must not execute")'))['status'],
        'clean',
      );
      final invalid = await check('value: int = "wrong"');
      expect(invalid['status'], 'diagnostics');
      expect(jsonDecode(invalid['diagnostics'] as String), isNotEmpty);
      expect(
        (await check(
          'result = add(1)',
          stub: 'def add(value: int) -> int: ...',
        ))['status'],
        'clean',
      );
      expect(
        (await check(
          'result = add("wrong")',
          stub: 'def add(value: int) -> int: ...',
        ))['status'],
        'diagnostics',
      );

      final broken =
          jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
      ((broken['assets'] as Map<String, dynamic>)[key]
              as Map<String, dynamic>)['sha256'] =
          'invalid';
      ((broken['assets'] as Map<String, dynamic>)[key]
          as Map<String, dynamic>)['path'] = File.fromUri(
        manifestFile.uri.resolve(asset!['path'] as String),
      ).path;
      final brokenManifest = File('${temporary.path}/assets.json')
        ..writeAsStringSync(jsonEncode(broken));
      final result = await Process.run(Platform.resolvedExecutable, [
        '--suppress-analytics',
        '--packages=${File('.dart_tool/package_config.json').absolute.path}',
        'run',
        'lib/src/literal_check/driver.dart',
        brokenManifest.path,
        '${temporary.path}/request.json',
      ]);
      expect(result.exitCode, 2);
      expect(jsonDecode(result.stdout as String), contains('setup_error'));
    },
    skip: available
        ? false
        : 'Run python3 native/check_only/build.py --build first',
  );
}
