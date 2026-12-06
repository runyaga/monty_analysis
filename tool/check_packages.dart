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

// Package URIs anchor asset paths, including relative URI resolutions.
class _ArchiveReferences extends RecursiveAstVisitor<void> {
  _ArchiveReferences(this.source, this.archives, this.initializers);
  final Uri source;
  final Map<String, Set<String>> archives;
  final Map<String, Expression?> initializers;
  final references = <Uri>{};
  final files = <Uri>{};
  final evaluating = <String>{};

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

  T? binding<T>(String name, T? Function(Expression?) evaluate) {
    if (!evaluating.add(name)) return null;
    try {
      return evaluate(initializers[name]);
    } finally {
      evaluating.remove(name);
    }
  }

  String? identifier(Expression? expression) => switch (expression) {
    SimpleIdentifier() => expression.name,
    PrefixedIdentifier() => expression.toSource(),
    PropertyAccess() => expression.toSource(),
    _ => null,
  };

  bool parameterShadows(Expression expression, String name) {
    for (
      AstNode? scope = expression.parent;
      scope != null;
      scope = scope.parent
    ) {
      final parameters = switch (scope) {
        FunctionExpression() => scope.parameters,
        MethodDeclaration() => scope.parameters,
        ConstructorDeclaration() => scope.parameters,
        _ => null,
      };
      if (parameters?.parameters.any(
            (parameter) => parameter.name?.lexeme == name.split('.').first,
          ) ??
          false) {
        return true;
      }
    }
    return false;
  }

  Set<String>? strings(Expression? expression) {
    if (expression is StringLiteral) {
      final value = expression.stringValue;
      return value == null ? null : {value};
    }
    if (expression is ParenthesizedExpression) {
      return strings(expression.expression);
    }
    final name = identifier(expression);
    if (name != null) {
      if (parameterShadows(expression!, name)) return null;
      return binding(name, strings);
    }
    if (expression is SwitchExpression) {
      final values = <String>{};
      for (final branch in expression.cases) {
        if (branch.expression is ThrowExpression) continue;
        final selected = strings(branch.expression);
        if (selected == null) return null;
        values.addAll(selected);
      }
      return values.isEmpty ? null : values;
    }
    if (expression is BinaryExpression && expression.operator.lexeme == '+') {
      final left = strings(expression.leftOperand);
      final right = strings(expression.rightOperand);
      if (left != null && right != null) {
        return {
          for (final a in left)
            for (final b in right) '$a$b',
        };
      }
    }
    return null;
  }

  Uri? evaluate(Expression? expression) {
    final identifierName = identifier(expression);
    if (identifierName != null) {
      if (parameterShadows(expression!, identifierName)) return null;
      final key = initializers.containsKey(identifierName)
          ? identifierName
          : identifierName.split('.').last;
      return binding(key, evaluate);
    }
    if (expression is ParenthesizedExpression) {
      return evaluate(expression.expression);
    }
    if (expression is MethodInvocation) {
      final args = expression.argumentList.arguments;
      final name = expression.methodName.name;
      final argument = args.firstOrNull?.argumentExpression;
      final values = strings(argument);
      final value = values?.length == 1 ? values!.single : null;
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

  void directive(StringLiteral literal) {
    final value = literal.stringValue;
    require(value != null, '$source has an interpolated directive URI');
    final uri = packaged(value!);
    require(uri != null, '$source has an invalid directive URI: $value');
    files.add(source.resolveUri(uri!));
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    // Adjacent strings are checked as a complete literal.
    if (node.parent is! AdjacentStrings) packageLiteral(node);
    super.visitSimpleStringLiteral(node);
  }

  @override
  void visitAdjacentStrings(AdjacentStrings node) {
    packageLiteral(node);
    super.visitAdjacentStrings(node);
  }

  void packageLiteral(StringLiteral node) {
    final value = node.stringValue;
    if (value != null && value.startsWith('package:')) {
      final uri = packaged(value);
      require(uri != null, '$source has an invalid package URI: $value');
      references.add(uri!);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    if (name == 'resolve' ||
        (name == 'parse' && node.target?.toSource() == 'Uri')) {
      final args = node.argumentList.arguments;
      final values = args.length == 1
          ? strings(args.single.argumentExpression)
          : null;
      require(values != null, '$source cannot evaluate asset reference: $node');
      if (name == 'resolve') {
        final base = evaluate(node.target);
        require(base != null, '$source cannot evaluate asset base: $node');
        references.addAll(values!.map(base!.resolve));
      } else {
        references.addAll(values!.map((value) => packaged(value)!));
      }
    }
    super.visitMethodInvocation(node);
  }

  void validate() {
    for (final uri in {
      ...references,
      ...files,
    }.where((uri) => uri.scheme == 'archive')) {
      final segments = uri.pathSegments;
      if (segments.isEmpty) continue;
      final paths = archives[segments.first];
      require(
        paths != null,
        '$source references a path outside its archive: $uri',
      );
      final path = segments.skip(1).join('/');
      require(
        (!path.endsWith('/') &&
                paths!.contains(path) &&
                !paths.any((entry) => entry.startsWith('$path/'))) ||
            (!files.contains(uri) &&
                path.endsWith('/') &&
                paths!.any((p) => p.startsWith(path))),
        '$source references missing archive path $uri ($path)',
      );
    }
  }
}

class _Initializers extends RecursiveAstVisitor<void> {
  _Initializers(this.values);
  final Map<String, Expression?> values;

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.initializer case final initializer?) {
      final name = node.name.lexeme;
      final declaration = node.parent as VariableDeclarationList;
      final value = declaration.isConst || declaration.isFinal
          ? initializer
          : null;
      values[name] = values.containsKey(name) ? null : value;
      final owner = node.thisOrAncestorOfType<ClassDeclaration>();
      if (node.parent?.parent is FieldDeclaration && owner != null) {
        values['${owner.namePart.typeName.lexeme}.$name'] = value;
      }
    }
    super.visitVariableDeclaration(node);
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
    final parsed = parseString(
      content: entry.value,
      path: entry.key,
      throwIfDiagnostics: false,
    );
    require(
      parsed.errors.isEmpty,
      '$source has invalid Dart: ${parsed.errors}',
    );
    final unit = parsed.unit;
    final initializers = <String, Expression?>{};
    unit.accept(_Initializers(initializers));
    final visitor = _ArchiveReferences(source, archives, initializers);
    for (final directive in unit.directives.whereType<UriBasedDirective>()) {
      visitor.directive(directive.uri);
      if (directive is NamespaceDirective) {
        for (final configuration in directive.configurations) {
          visitor.directive(configuration.uri);
        }
      }
    }
    unit.accept(visitor);
    visitor.validate();
  }
}

class LocalHostedRehearsal {
  LocalHostedRehearsal(this.server);
  final HttpServer server;
  final client = HttpClient();
  final temporary = Directory.systemTemp.createTempSync('monty-local-pub-');
  final versions = <String, Map<String, Object?>>{};
  final archives = <String, List<int>>{};
  final downloads = <String, int>{};
  String get url => 'http://localhost:${server.port}';

  static Future<LocalHostedRehearsal> start() async {
    final hosted = LocalHostedRehearsal(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    hosted.server.listen(hosted.handle);
    return hosted;
  }

  Future<void> stage(String directory) async {
    final spec = pubspec(directory);
    final name = spec['name'] as String;
    final file = File('${temporary.path}/$name.tar.gz');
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
    final archive = file.readAsBytesSync();
    archives[name] = archive;
    versions[name] = {
      'version': '0.160.0',
      'pubspec': jsonDecode(jsonEncode(spec)),
      'archive_url': '$url/archives/$name-0.160.0.tar.gz',
      'archive_sha256': sha256.convert(archive).toString(),
      'published': '2026-12-05T00:00:00Z',
    };
  }

  Future<void> handle(HttpRequest request) async {
    try {
      final name = request.uri.pathSegments.last.replaceFirst(
        RegExp(r'-0\.160\.0\.tar\.gz$'),
        '',
      );
      final version = versions[name];
      if (request.uri.path == '/api/packages/$name' && version != null) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'name': name,
            'latest': version,
            'versions': [version],
          }),
        );
      } else if (request.uri.path == '/archives/$name-0.160.0.tar.gz' &&
          archives.containsKey(name)) {
        downloads.update(name, (count) => count + 1, ifAbsent: () => 1);
        request.response.add(archives[name]!);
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

  Future<ProcessResult> analyzeConsumer() async {
    final consumer = Directory('${temporary.path}/consumer')..createSync();
    File('${consumer.path}/pubspec.yaml')
        .writeAsStringSync('''name: hosted_consumer
environment:
  sdk: ^3.14.0
dependencies:
  monty_analysis_plugin: 0.160.0
''');
    File('${consumer.path}/analysis_options.yaml').writeAsStringSync('''plugins:
  monty_analysis_plugin: 0.160.0
''');
    File('${consumer.path}/main.dart')
        .writeAsStringSync('''import 'package:monty_analysis_plugin/main.dart';

final plugin = MontyPlugin();
''');
    final environment = {
      'PUB_HOSTED_URL': url,
      'PUB_CACHE': '${temporary.path}/cache',
      'ANALYZER_STATE_LOCATION_OVERRIDE': '${temporary.path}/analyzer-state',
      'DART_DATA_HOME': '${temporary.path}/dart-data',
    };
    final get = await Process.run(
      Platform.resolvedExecutable,
      ['--suppress-analytics', 'pub', 'get'],
      workingDirectory: consumer.path,
      environment: environment,
    );
    if (get.exitCode != 0) return get;
    return Process.run(
      Platform.resolvedExecutable,
      ['--suppress-analytics', 'analyze', '--fatal-infos'],
      workingDirectory: consumer.path,
      environment: environment,
    );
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
      ? await LocalHostedRehearsal.start()
      : null;
  try {
    await _checkPackages(local);
  } finally {
    await local?.close();
  }
}

Future<void> _checkPackages(LocalHostedRehearsal? local) async {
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
    paths.removeWhere((path) => !File('$directory/$path').existsSync());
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
      if (local != null) await local.stage(staged.path);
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
    final consumer = await local.analyzeConsumer();
    stdout.writeln('Hosted plugin consumer analyze exit ${consumer.exitCode}');
    stdout.write(consumer.stdout);
    stderr.write(consumer.stderr);
    record(
      'Hosted plugin consumer',
      consumer.exitCode == 0 ? PublishStatus.passed : PublishStatus.failed,
    );
    for (final name in ['monty_analysis', 'monty_analysis_plugin']) {
      require(
        (local.downloads[name] ?? 0) > 0,
        'Consumer did not fetch the staged $name archive',
      );
      stdout.writeln(
        'Local hosted rehearsal served ${local.downloads[name]} $name archive download(s).',
      );
    }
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
