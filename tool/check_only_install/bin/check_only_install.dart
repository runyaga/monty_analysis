import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';

String hostPlatform() => switch (Abi.current()) {
  Abi.macosArm64 => 'macos-arm64',
  Abi.macosX64 => 'macos-x64',
  Abi.linuxArm64 => 'linux-arm64',
  Abi.linuxX64 => 'linux-x64',
  Abi.windowsX64 => 'windows-x64',
  _ => throw StateError('unsupported host: ${Abi.current()}'),
};

Future<String> digest(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

Future<void> main(List<String> args) async {
  try {
    if (args.length < 5 ||
        args[0] != '--manifest' ||
        args[2] != '--cache' ||
        args[4] != '--') {
      throw ArgumentError(
        'usage: --manifest FILE --cache DIRECTORY -- [worker arguments]',
      );
    }
    final manifestFile = File(args[1]).absolute;
    final manifest =
        jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
    if (manifest['schema'] != 1)
      throw StateError('unsupported manifest schema');
    final host = hostPlatform();
    final assets = manifest['assets'] as Map<String, dynamic>;
    final asset = assets[host] as Map<String, dynamic>?;
    if (asset == null) throw StateError('no asset for $host');
    final expected = asset['sha256'] as String?;
    if (expected == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(expected)) {
      throw StateError('asset lacks a valid sha256');
    }
    final cache = Directory(args[3]).absolute;
    await cache.create(recursive: true);
    final suffix = Platform.isWindows ? '.exe' : '';
    final binary = File('${cache.path}/$host-$expected$suffix');
    if (!await binary.exists()) {
      final staging = await cache.createTemp('install-');
      final candidate = File('${staging.path}/worker$suffix');
      try {
        final location = asset['url'] ?? asset['path'];
        if (location is! String) throw StateError('asset lacks url or path');
        final uri = manifestFile.uri.resolve(location);
        if (uri.scheme == 'file') {
          await File.fromUri(uri).copy(candidate.path);
        } else if (uri.scheme == 'https' ||
            (uri.scheme == 'http' &&
                (uri.host == '127.0.0.1' || uri.host == 'localhost'))) {
          final client = HttpClient()
            ..connectionTimeout = const Duration(seconds: 30);
          try {
            final request = await client.getUrl(uri);
            request.followRedirects = false;
            final response = await request.close().timeout(
              const Duration(seconds: 30),
            );
            if (response.statusCode != 200)
              throw HttpException('download status ${response.statusCode}');
            await response
                .timeout(const Duration(seconds: 30))
                .pipe(candidate.openWrite());
          } finally {
            client.close(force: true);
          }
        } else {
          throw StateError('expected HTTPS, local file, or loopback HTTP');
        }
        if (await digest(candidate) != expected)
          throw StateError('sha256 mismatch');
        if (!Platform.isWindows) {
          final mode = await Process.run('chmod', ['700', candidate.path]);
          if (mode.exitCode != 0)
            throw StateError('chmod failed: ${mode.stderr}');
        }
        await candidate.rename(binary.path);
        stderr.writeln('installed $host sha256=$expected');
      } finally {
        await staging.delete(recursive: true);
      }
    }
    if (await digest(binary) != expected)
      throw StateError('cached binary sha256 mismatch');
    final workerArgs = args.sublist(5);
    final process = await Process.start(binary.path, workerArgs);
    final output = process.stdout.transform(utf8.decoder).join();
    final errors = process.stderr.transform(utf8.decoder).join();
    if (workerArgs.isEmpty) {
      await process.stdin.addStream(stdin);
    }
    await process.stdin.close();
    final code = await process.exitCode;
    final body = await output;
    final response = jsonDecode(body) as Map<String, dynamic>;
    if (response['schema'] != 1 ||
        response['checker_version'] != asset['checker_version'] ||
        response['checker_revision'] != asset['checker_revision']) {
      throw StateError('worker schema or Monty pin mismatch');
    }
    stdout.write(body);
    stderr.write(await errors);
    exitCode = code;
  } catch (error) {
    stderr.writeln('check_only_install: $error');
    exitCode = 2;
  }
}
