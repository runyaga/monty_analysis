import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';
import 'package:crypto/crypto.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

void require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

YamlMap pubspec(String directory) =>
    loadYaml(File('$directory/pubspec.yaml').readAsStringSync()) as YamlMap;

enum PublishStatus { passed, blockedOnPublish, failed }

int packageCheckExitCode(Iterable<PublishStatus> statuses) {
  if (statuses.contains(PublishStatus.failed)) return 65;
  if (statuses.contains(PublishStatus.blockedOnPublish)) return 69;
  return 0;
}

PublishStatus publishStatus(String name, int code, String output) {
  final warningCounts = RegExp(r'Package has (\d+) warnings?\b')
      .allMatches(output)
      .map((match) => int.parse(match[1]!));
  if (warningCounts.any((count) => count != 0) ||
      output.contains('potential issue') ||
      output.contains('Package validation found the following errors') ||
      RegExp(r'Package validation found the following \d+ errors?')
          .hasMatch(output)) {
    return PublishStatus.failed;
  }
  if (code == 0 && warningCounts.contains(0)) return PublishStatus.passed;
  if (name == 'monty_analysis_plugin' &&
      code == 69 &&
      output.contains('could not find package monty_analysis at ') &&
      output.contains('version solving failed')) {
    return PublishStatus.blockedOnPublish;
  }
  return PublishStatus.failed;
}

class _Strings extends RecursiveAstVisitor<void> {
  final values = <String>[];
  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) =>
      values.add(node.value);
  @override
  void visitSwitchExpression(SwitchExpression node) {
    for (final branch in node.cases) {
      branch.expression.accept(this);
    }
  }
}

// Package URIs anchor asset paths, including relative URI resolutions.
class _ArchiveReferences extends RecursiveAstVisitor<void> {
  _ArchiveReferences(this.source, this.archives);
  final Uri source;
  final Map<String, Set<String>> archives;
  final bindings = <String, Uri>{};
  final references = <Uri>{};

  Uri? packaged(String value) {
    final uri = Uri.tryParse(value);
    if (uri?.scheme != 'package') return uri;
    final segments = uri!.pathSegments;
    if (segments.isEmpty || !archives.containsKey(segments.first)) return uri;
    return Uri(
      scheme: 'archive',
      path: '/${segments.first}/lib/${segments.skip(1).join('/')}',
    );
  }

  Uri? evaluate(Expression? expression) {
    if (expression is SimpleIdentifier) return bindings[expression.name];
    if (expression is PropertyAccess)
      return bindings[expression.propertyName.name];
    if (expression is MethodInvocation) {
      final args = expression.argumentList.arguments;
      final name = expression.methodName.name;
      final argument = args.firstOrNull?.argumentExpression;
      final value = argument is SimpleStringLiteral ? argument.value : null;
      if (name == 'resolvePackageUri' && args.length == 1) {
        return evaluate(args.single.argumentExpression);
      }
      if (name == 'parse' &&
          expression.target?.toSource() == 'Uri' &&
          value != null) {
        return packaged(value);
      }
      if (name == 'resolve' && value != null) {
        return evaluate(expression.target)?.resolve(value);
      }
    }
    if (expression is AwaitExpression) return evaluate(expression.expression);
    return null;
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final uri = evaluate(node.initializer);
    if (uri != null) bindings[node.name.lexeme] = uri;
    super.visitVariableDeclaration(node);
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    final uri = Uri.tryParse(node.value);
    if (uri?.scheme == 'package' && !node.value.endsWith('/'))
      references.add(packaged(node.value)!);
    if ((node.parent is UriBasedDirective || node.parent is Configuration) &&
        uri != null &&
        !uri.hasScheme) {
      references.add(source.resolveUri(uri));
    }
    super.visitSimpleStringLiteral(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'resolve') {
      final base = evaluate(node.target);
      if (base != null && base.scheme == 'archive') {
        final strings = _Strings();
        node.argumentList.accept(strings);
        for (final value in strings.values.where((s) => !s.startsWith('@'))) {
          references.add(base.resolve(value));
        }
      }
    }
    super.visitMethodInvocation(node);
  }

  void validate() {
    for (final uri in references.where((uri) => uri.scheme == 'archive')) {
      final segments = uri.pathSegments;
      if (segments.isEmpty) continue;
      final paths = archives[segments.first];
      require(
        paths != null,
        '$source references a path outside its archive: $uri',
      );
      final path = segments.skip(1).join('/');
      require(
        paths!.contains(path) ||
            paths.any((p) => p.startsWith('$path/')) ||
            (path.endsWith('/') && paths.any((p) => p.startsWith(path))),
        '$source references missing archive path $uri ($path)',
      );
    }
  }
}

void checkArchiveReferences(
  String name,
  Map<String, String> sources,
  Map<String, Set<String>> archives,
) {
  for (final entry in sources.entries.where(
    (entry) => entry.key.endsWith('.dart'),
  )) {
    final source = Uri.parse('archive:/$name/${entry.key}');
    final visitor = _ArchiveReferences(source, archives);
    final unit = parseString(content: entry.value, path: entry.key).unit;
    unit.accept(visitor);
    visitor.validate();
  }
}

class _LocalHosted {
  _LocalHosted(this.server);
  final HttpServer server;
  final client = HttpClient();
  final temporary = Directory.systemTemp.createTempSync('monty-local-pub-');
  Map<String, Object?>? version;
  List<int>? archive;
  var downloads = 0;
  String get url => 'http://localhost:${server.port}';

  static Future<_LocalHosted> start() async {
    final hosted = _LocalHosted(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    hosted.server.listen(hosted.handle);
    return hosted;
  }

  Future<void> stage(String directory) async {
    final file = File('${temporary.path}/monty_analysis.tar.gz');
    final result = await Process.run('tar', [
      '-czf',
      file.path,
      '-C',
      directory,
      '.',
    ]);
    require(
      result.exitCode == 0,
      'Cannot create local hosted archive: ${result.stderr}',
    );
    archive = file.readAsBytesSync();
    version = {
      'version': '0.160.0',
      'pubspec': jsonDecode(jsonEncode(pubspec(directory))),
      'archive_url': '$url/archives/monty_analysis-0.160.0.tar.gz',
      'archive_sha256': sha256.convert(archive!).toString(),
      'published': '2026-12-05T00:00:00Z',
    };
  }

  Future<void> handle(HttpRequest request) async {
    try {
      if (request.uri.path == '/api/packages/monty_analysis' &&
          version != null) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'name': 'monty_analysis',
            'latest': version,
            'versions': [version],
          }),
        );
      } else if (request.uri.path ==
              '/archives/monty_analysis-0.160.0.tar.gz' &&
          archive != null) {
        downloads++;
        request.response.add(archive!);
      } else {
        final upstream = await client.getUrl(
          Uri.parse('https://pub.dev').resolveUri(request.uri),
        );
        final response = await upstream.close();
        request.response.statusCode = response.statusCode;
        await request.response.addStream(response);
      }
    } catch (error) {
      request.response.statusCode = HttpStatus.badGateway;
      request.response.write('$error');
    } finally {
      await request.response.close();
    }
  }

  Future<void> close() async {
    await server.close(force: true);
    client.close(force: true);
    temporary.deleteSync(recursive: true);
  }
}

Future<void> main(List<String> arguments) async {
  require(
    arguments.every((arg) => arg == '--local-hosted'),
    'Usage: dart run tool/check_packages.dart [--local-hosted]',
  );
  final local = arguments.contains('--local-hosted')
      ? await _LocalHosted.start()
      : null;
  try {
    await _checkPackages(local);
  } finally {
    await local?.close();
  }
}

Future<void> _checkPackages(_LocalHosted? local) async {
  final archives = <String, Set<String>>{};
  final sources = <String, Map<String, String>>{};
  final environment = <String, String>{
    if (local != null) 'PUB_HOSTED_URL': local.url,
    if (local != null) 'PUB_CACHE': '${local.temporary.path}/cache',
  };
  final root = File.fromUri(Platform.script).parent.parent.path;
  final statuses = <PublishStatus>[];
  void record(String label, PublishStatus status) {
    statuses.add(status);
    switch (status) {
      case PublishStatus.passed:
        stdout.writeln('$label: PASSED (zero warnings).');
      case PublishStatus.blockedOnPublish:
        stdout.writeln('$label: BLOCKED_ON_PUBLISH (monty_analysis absent).');
      case PublishStatus.failed:
        stderr.writeln('$label: FAILED (exit 0 and zero warnings required).');
    }
  }

  for (final directory in [root, '$root/plugin']) {
    final spec = pubspec(directory);
    final name = spec['name'] as String;
    require(spec['version'] == '0.160.0', '$name version');
    require(spec['publish_to'] == null, '$name publish destination');
    for (final key in [
      'description',
      'repository',
      'homepage',
      'issue_tracker',
    ]) {
      require((spec[key] as String).isNotEmpty, '$name $key');
    }
    require((spec['environment'] as YamlMap)['sdk'] == '^3.14.0', '$name SDK');
    for (final key in ['dependencies', 'dev_dependencies']) {
      final dependencies = spec[key] as YamlMap;
      require(
        !dependencies.containsKey('dart_monty'),
        '$name runtime coupling',
      );
      for (final entry in dependencies.entries) {
        require(entry.value is String, '$name ${entry.key} must use pub.dev');
      }
    }
    if (directory.endsWith('/plugin')) {
      require(
        (spec['dependencies'] as YamlMap)['monty_analysis'] == '^0.160.0',
        'Plugin must use the matching hosted tool',
      );
    }

    final configFile = File('$directory/.dart_tool/package_config.json');
    final config =
        jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
    final packages = <String, String>{};
    for (final value in config['packages'] as List<dynamic>) {
      final package = value as Map<String, dynamic>;
      packages[package['name'] as String] = configFile.uri
          .resolve(package['rootUri'] as String)
          .toFilePath();
    }
    final visited = <String>{};
    void checkRuntime(String packageName) {
      if (!visited.add(packageName)) return;
      final path = packages[packageName]!;
      final package = pubspec(path);
      require(package['hooks'] == null, '$packageName has hooks');
      require(
        !Directory('$path/hook').existsSync(),
        '$packageName has native hooks',
      );
      require(
        !packageName.startsWith('native_assets') &&
            !packageName.startsWith('native_toolchain'),
        '$packageName is a native build dependency',
      );
      for (final dependency
          in (package['dependencies'] as YamlMap?)?.keys ?? []) {
        checkRuntime(dependency as String);
      }
    }

    checkRuntime(name);

    final result = await Process.run(
      Platform.resolvedExecutable,
      ['--suppress-analytics', 'pub', 'publish', '--dry-run'],
      workingDirectory: directory,
      environment: {
        'TERM': 'dumb',
        'NO_COLOR': '1',
        'DASH__SUPPRESS_ANALYTICS': 'true',
        if (directory != root) 'GIT_CEILING_DIRECTORIES': root,
      },
    );
    final output = '${result.stdout}\n${result.stderr}';
    final report = File('${Directory.systemTemp.path}/a5-$name-dry-run.log');
    report.writeAsStringSync(output);
    stdout.writeln('$name dry-run exit ${result.exitCode}: ${report.path}');
    stdout.writeln(
      output.split('\n').reversed.take(24).toList().reversed.join('\n'),
    );
    record('$name worktree', publishStatus(name, result.exitCode, output));

    final paths = <String>{};
    final parents = <String>[];
    final row = RegExp(r'^([│ ]*)[├└]── (.+?)(?: \([^)]*\))?$');
    for (final line in output.split('\n')) {
      final match = row.firstMatch(line);
      if (match == null) continue;
      final depth = match[1]!.length ~/ 4;
      require(depth <= parents.length, 'Unexpected pub file tree: $line');
      parents.length = depth;
      parents.add(match[2]!);
      paths.add(parents.join('/'));
    }
    require(paths.isNotEmpty, '$name has no published file list');
    for (final path in [
      'pubspec.yaml',
      'README.md',
      'LICENSE',
      'CHANGELOG.md',
    ]) {
      require(paths.contains(path), '$name archive lacks $path');
    }
    final assets = directory == root
        ? [
            'bin/hostgen.dart',
            'lib/src/hostgen/emit.py',
            'lib/src/hostgen/hostgen.dart',
            'lib/src/hostgen/manifest.dart',
          ]
        : ['lib/main.dart', 'lib/monty_analysis_plugin.dart'];
    for (final asset in assets) {
      require(paths.contains(asset), '$name archive lacks $asset');
    }
    for (final path in paths) {
      require(
        directory != root || (path != 'plugin' && !path.startsWith('plugin/')),
        '$name includes the plugin package: $path',
      );
      require(
        !RegExp(
          r'(^|/)(native|literal_check|hook|hooks|build|coverage|\.dart_tool|__pycache__|test|tool)(/|$)',
        ).hasMatch(path),
        '$name includes build or development files: $path',
      );
      require(
        !path.endsWith('pubspec_overrides.yaml'),
        '$name includes overrides',
      );
      require(!path.endsWith('pubspec.lock'), '$name includes a lockfile');
    }
    archives[name] = paths;
    sources[name] = {
      for (final path in paths)
        if (path.endsWith('.dart') && File('$directory/$path').existsSync())
          path: File('$directory/$path').readAsStringSync(),
    };
    for (final entry in sources.entries) {
      checkArchiveReferences(entry.key, entry.value, archives);
    }
    stdout.writeln('$name archive checks pass (${paths.length} entries).');

    final staged = Directory.systemTemp.createTempSync('a5-hosted-$name-');
    try {
      for (final path in paths) {
        final source = File('$directory/$path');
        if (!source.existsSync()) continue;
        final target = File('${staged.path}/$path');
        target.parent.createSync(recursive: true);
        source.copySync(target.path);
      }
      if (directory == root && local != null) await local.stage(staged.path);
      final hosted = await Process.run(
        Platform.resolvedExecutable,
        ['--suppress-analytics', 'pub', 'publish', '--dry-run'],
        workingDirectory: staged.path,
        environment: {
          ...environment,
          'TERM': 'dumb',
          'NO_COLOR': '1',
          'DASH__SUPPRESS_ANALYTICS': 'true',
        },
      );
      final hostedOutput = '${hosted.stdout}\n${hosted.stderr}';
      File('${Directory.systemTemp.path}/a5-$name-hosted-dry-run.log')
          .writeAsStringSync(hostedOutput);
      stdout.writeln('$name hosted dry-run exit ${hosted.exitCode}');
      stdout.writeln(
        hostedOutput.split('\n').reversed.take(16).toList().reversed.join('\n'),
      );
      record(
        '$name hosted',
        publishStatus(name, hosted.exitCode, hostedOutput),
      );
    } finally {
      staged.deleteSync(recursive: true);
    }
  }
  if (local != null) {
    require(
      local.downloads > 0,
      'Plugin did not fetch the staged tool archive',
    );
    stdout.writeln(
      'Local hosted rehearsal served ${local.downloads} staged archive download(s).',
    );
  }
  exitCode = packageCheckExitCode(statuses);
  stdout.writeln(
    exitCode == 65
        ? 'FAILED: package validation requires exit 0 and zero warnings.'
        : exitCode == 69
        ? 'BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.'
        : 'PASSED: both packages pass every dry run with zero warnings.',
  );
}
