import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';

const checkerRevision = '46a2daa8a6273216bd3969d23576bfcfa998b460';
const checkerSourceHash =
    '7b342aef13e5adb9be96a0f97bf91b2425ae87b413f2f5416eaebac5c29bb0ab';

Future<void> main(List<String> arguments) async {
  try {
    final manifestFile = File(arguments[0]);
    final manifest = jsonDecode(await manifestFile.readAsString());
    final request = await File(arguments[1]).readAsString();
    final architecture = switch (Abi.current()) {
      Abi.macosArm64 || Abi.linuxArm64 => 'arm64',
      _ => 'x64',
    };
    final key = '${Platform.operatingSystem}-$architecture';
    if (manifest case {'assets': final Map<String, Object?> assets}) {
      if (assets[key] case {
        'path': final String path,
        'sha256': final String hash,
        'checker_revision': checkerRevision,
        'checker_version': '1.7.0',
      }) {
        final binary = File.fromUri(manifestFile.uri.resolve(path));
        if (!await binary.exists() ||
            sha256.convert(await binary.readAsBytes()).toString() != hash) {
          throw StateError('missing or mismatched $key checker asset');
        }
        final process = await Process.start(binary.path, const []);
        final stdoutFuture = process.stdout.transform(utf8.decoder).join();
        final stderrFuture = process.stderr.transform(utf8.decoder).join();
        process.stdin.write(request);
        await process.stdin.close();
        final code = await process.exitCode.timeout(
          const Duration(seconds: 55),
          onTimeout: () {
            process.kill();
            throw StateError('checker watchdog expired');
          },
        );
        final output = switch (jsonDecode(await stdoutFuture)) {
          final Map<String, Object?> value => value,
          _ => throw StateError('invalid checker response'),
        };
        await stderrFuture;
        if (output case {
          'schema': 1,
          'checker_revision': checkerRevision,
          'checker_version': '1.7.0',
          'checker_source_hash': checkerSourceHash,
          'backend': 'monty-type-checking',
          'status': final String status,
        }) {
          if ((code == 0 && status == 'clean') ||
              (code == 1 && status == 'diagnostics') ||
              (code == 2 && status == 'internal-error')) {
            stdout.write(jsonEncode({...output, 'asset_path': binary.path}));
            return;
          }
        }
        throw StateError('invalid checker response');
      }
    }
    throw StateError('missing or mismatched $key checker manifest entry');
  } on Object catch (error) {
    stdout.write(jsonEncode({'setup_error': error.toString()}));
    exitCode = 2;
  }
}
