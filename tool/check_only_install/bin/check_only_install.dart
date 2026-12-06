import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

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

const checkerPins = {
  '1.7.0': '46a2daa8a6273216bd3969d23576bfcfa998b460',
  '1.6.0': '3f89dcbf82071896efb5e3ded507db4191e8d829',
};

Uri assetUri(Uri manifest, Map<String, dynamic> asset) {
  final url = asset['url'];
  if (url is String) return manifest.resolve(url);
  final path = asset['path'];
  if (path is! String) throw StateError('asset lacks url or path');
  final windows =
      p.windows.isAbsolute(path) ||
      manifest.host.isNotEmpty ||
      RegExp(r'^/[A-Za-z]:/').hasMatch(manifest.path);
  final context = windows ? p.windows : p.posix;
  final base = context.dirname(manifest.toFilePath(windows: windows));
  return Uri.file(
    context.normalize(context.join(base, path)),
    windows: windows,
  );
}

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
    final version = asset['checker_version'];
    final revision = asset['checker_revision'];
    if (version is! String ||
        version.isEmpty ||
        revision is! String ||
        !RegExp(r'^[0-9a-f]{40}$').hasMatch(revision) ||
        !checkerPins.containsKey(version) ||
        checkerPins[version] != revision) {
      throw StateError('manifest Monty pin mismatch or missing fields');
    }
    final timeoutText = Platform.environment['CHECK_ONLY_WORKER_TIMEOUT_MS'];
    final timeoutMs = timeoutText == null ? 30000 : int.parse(timeoutText);
    if (timeoutMs <= 0) throw ArgumentError('worker timeout must be positive');
    final cache = Directory(args[3]).absolute;
    await cache.create(recursive: true);
    final suffix = Platform.isWindows ? '.exe' : '';
    final binary = File('${cache.path}/$host-$expected$suffix');
    if (!await binary.exists()) {
      final staging = await cache.createTemp('install-');
      final candidate = File('${staging.path}/worker$suffix');
      try {
        final uri = assetUri(manifestFile.uri, asset);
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
    final output = StringBuffer();
    final errors = StringBuffer();
    final outputStream = process.stdout
        .transform(utf8.decoder)
        .listen(output.write);
    final errorStream = process.stderr
        .transform(utf8.decoder)
        .listen(errors.write);
    final outputDone = outputStream.asFuture<void>();
    final errorsDone = errorStream.asFuture<void>();
    // Drain worker output even when the worker closes its input early.
    final input = workerArgs.isEmpty
        ? stdin.listen(
            process.stdin.add,
            onError: (Object _) {},
            onDone: () =>
                unawaited(process.stdin.close().catchError((Object _) {})),
          )
        : null;
    unawaited(process.stdin.done.catchError((Object _) {}));
    if (input == null) {
      unawaited(process.stdin.close().catchError((Object _) {}));
    }
    var timedOut = false;
    var code = 2;
    try {
      await Future.wait<void>([
        process.exitCode.then((value) {
          code = value;
        }),
        outputDone,
        errorsDone,
      ]).timeout(Duration(milliseconds: timeoutMs));
    } on TimeoutException {
      timedOut = true;
      process.kill(ProcessSignal.sigkill);
      await process.exitCode.timeout(
        const Duration(seconds: 1),
        onTimeout: () => 2,
      );
    } finally {
      await input?.cancel();
      await outputStream.cancel();
      await errorStream.cancel();
    }
    final body = output.toString();
    final errorBody = errors.toString();
    stderr.write(errorBody);
    final response = jsonDecode(body) as Map<String, dynamic>;
    if (response['schema'] != 1 ||
        response['checker_version'] != version ||
        response['checker_revision'] != revision) {
      throw StateError('worker schema or Monty pin mismatch');
    }
    stdout.write(body);
    if (timedOut) {
      throw TimeoutException('worker timed out after $timeoutMs ms');
    }
    exitCode = code;
  } catch (error) {
    stderr.writeln('check_only_install: $error');
    exitCode = 2;
  }
}
