import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';

import '../lib/src/package_asset.dart';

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

final Set<String> sdkLibraryUris = _readSdkLibraryUris();

Set<String> _readSdkLibraryUris() {
  final executable = File(Platform.resolvedExecutable)
      .resolveSymbolicLinksSync();
  final sdk = File(executable).parent.parent;
  final libraries = jsonDecode(
    File('${sdk.path}/lib/libraries.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  return {
    for (final platform in libraries.values.whereType<Map<String, dynamic>>())
      for (final name
          in (platform['libraries'] as Map<String, dynamic>? ?? {}).keys)
        'dart:$name',
  };
}

// Published sources name package assets through literal helper calls.
class _ArchiveReferences extends RecursiveAstVisitor<void> {
  _ArchiveReferences(
    this.source,
    this.archives,
    this.content,
    this.hostedDependencies,
    this.hostedPackageRoots,
  );
  final Uri source;
  final Map<String, Set<String>> archives;
  final String content;
  final Set<String> hostedDependencies;
  final Map<String, Uri> hostedPackageRoots;

  bool get helper =>
      source.path == '/monty_analysis/lib/src/package_asset.dart';
  bool get workspace =>
      source.path == '/monty_analysis/lib/src/workspace_io.dart';

  final assetValues = <String>{};

  bool derived(AstNode node) {
    final visitor = _AssetValues(assetValues);
    node.accept(visitor);
    return visitor.found;
  }

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final aliases = _AssetAliases();
    node.accept(aliases);
    bool changed;
    do {
      changed = false;
      for (final (name, value) in aliases.values) {
        if (derived(value) && assetValues.add(name)) changed = true;
      }
    } while (changed);
    super.visitCompilationUnit(node);
  }

  Never reject(AstNode node, String reason) {
    final line = '\n'.allMatches(content.substring(0, node.offset)).length + 1;
    throw StateError('$source:$line $reason: ${node.toSource()}');
  }

  Uri packaged(Uri uri) {
    if (uri.scheme != 'package') return uri;
    final segments = uri.pathSegments;
    if (segments.isEmpty || !archives.containsKey(segments.first)) return uri;
    return Uri(
      scheme: 'archive',
      path: '/${segments.first}/lib/${segments.skip(1).join('/')}',
    );
  }

  void requirePath(AstNode node, Uri uri) {
    if (uri.scheme != 'archive') reject(node, 'unsupported archive URI $uri');
    final segments = uri.pathSegments;
    final paths = archives[segments.firstOrNull];
    final path = segments.skip(1).join('/').replaceFirst(RegExp(r'/$'), '');
    final children = paths?.any((entry) => entry.startsWith('$path/')) ?? false;
    final exists =
        paths != null &&
        !uri.path.endsWith('/') &&
        paths.contains(path) &&
        !children;
    if (!exists) {
      reject(node, 'missing archive file $uri');
    }
  }

  void directive(StringLiteral literal) {
    final value = literal.stringValue;
    if (value == null) reject(literal, 'directive requires a string literal');
    final uri = Uri.tryParse(value);
    if (uri == null) reject(literal, 'invalid directive URI');
    if (uri.hasAuthority ||
        uri.hasQuery ||
        uri.hasFragment ||
        value.contains(r'\') ||
        value.contains('%')) {
      reject(literal, 'unsupported directive URI');
    }
    switch (uri.scheme) {
      case 'dart':
        if (!sdkLibraryUris.contains(value)) {
          reject(literal, 'unknown SDK library');
        }
        return;
      case 'package':
        final package = uri.pathSegments.firstOrNull;
        if (package == null ||
            uri.pathSegments.length < 2 ||
            uri.pathSegments.any(
              (segment) => segment == '.' || segment == '..' || segment.isEmpty,
            )) {
          reject(literal, 'invalid package URI');
        }
        if (!archives.containsKey(package)) {
          if (!hostedDependencies.contains(package)) {
            reject(literal, 'undeclared hosted dependency $package');
          }
          final root = hostedPackageRoots[package];
          final relative = uri.pathSegments.skip(1).join('/');
          if (root == null ||
              !isValidPackageAssetPath(relative) ||
              !File.fromUri(root.resolve(relative)).existsSync()) {
            reject(literal, 'missing hosted dependency file $uri');
          }
          return;
        }
      case '':
        if (value.isEmpty || uri.path.startsWith('/')) {
          reject(literal, 'directive requires a relative archive URI');
        }
        final resolved = source.resolveUri(uri);
        if (resolved.pathSegments.firstOrNull != source.pathSegments.first) {
          reject(literal, 'directive leaves the package archive');
        }
      default:
        reject(literal, 'unsupported directive URI scheme ${uri.scheme}');
    }
    requirePath(literal, source.resolveUri(packaged(uri)));
  }

  static const assetHelpers = {'packageAssetFile'};
  static const workspaceHelpers = {
    'readWorkspaceFile',
    'workspaceFileExists',
    'writeWorkspaceFile',
    'workspaceDartFiles',
  };
  static const forbidden = {
    'File',
    'Directory',
    'resolve',
    'resolveUri',
    'resolvePackageUri',
  };

  @override
  void visitNamedType(NamedType node) {
    if (!helper &&
        !(workspace && {'File', 'Directory'}.contains(node.name.lexeme)) &&
        forbidden.contains(node.name.lexeme)) {
      reject(node, 'asset access must use package_asset.dart');
    }
    super.visitNamedType(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (!helper) {
      if ((forbidden.contains(node.name) &&
              !(workspace && {'File', 'Directory'}.contains(node.name))) ||
          (node.name == 'script' &&
              (node.parent is PrefixedIdentifier ||
                  node.parent is PropertyAccess))) {
        reject(node, 'asset access must use package_asset.dart');
      }
    }
    if (node.name == 'packageAssetDirectory') {
      reject(node, 'package asset directories expose unchecked paths');
    }
    if (assetHelpers.contains(node.name) ||
        (!workspace && workspaceHelpers.contains(node.name))) {
      final parent = node.parent;
      if (parent is! MethodInvocation || parent.methodName != node) {
        reject(node, 'I/O helper requires a direct call');
      }
    }
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (!helper &&
        {'path', 'uri', 'parent'}.contains(node.propertyName.name) &&
        derived(node.realTarget)) {
      reject(node, 'package asset has no filesystem handle');
    }
    super.visitPropertyAccess(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (!helper &&
        {'path', 'uri', 'parent'}.contains(node.identifier.name) &&
        derived(node.prefix)) {
      reject(node, 'package asset has no filesystem handle');
    }
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (!helper &&
        node.constructorName.type.name.lexeme == 'Uri' &&
        derived(node.argumentList)) {
      reject(node, 'package asset value reaches URI access');
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final arguments = node.argumentList.arguments;
    final workspacePath =
        workspaceHelpers.contains(node.methodName.name) &&
        arguments.isNotEmpty &&
        derived(arguments.first);
    final uriInput =
        (node.methodName.name == 'Uri' ||
            node.target?.toSource().split('.').last == 'Uri') &&
        derived(node.argumentList);
    if (!helper && (workspacePath || uriInput)) {
      reject(node, 'package asset value reaches filesystem or URI access');
    }
    if (assetHelpers.contains(node.methodName.name)) {
      final arguments = node.argumentList.arguments;
      if (arguments.length != 1 ||
          arguments.single is! StringLiteral ||
          (arguments.single as StringLiteral).stringValue == null) {
        reject(node, 'asset helper requires one string literal argument');
      }
      final path = (arguments.single as StringLiteral).stringValue!;
      if (!isValidPackageAssetPath(path)) {
        reject(node, 'asset helper requires a literal package root path');
      }
      final uri = Uri.parse('archive:/monty_analysis/$path');
      requirePath(node, uri);
    }
    super.visitMethodInvocation(node);
  }
}

// Alias propagation rejects asset contents used as workspace paths.
class _AssetAliases extends RecursiveAstVisitor<void> {
  final values = <(String, AstNode)>[];

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    if (node.initializer != null)
      values.add((node.name.lexeme, node.initializer!));
    super.visitVariableDeclaration(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    values.add((node.leftHandSide.toSource(), node.rightHandSide));
    super.visitAssignmentExpression(node);
  }
}

class _AssetValues extends RecursiveAstVisitor<void> {
  _AssetValues(this.names);
  final Set<String> names;
  bool found = false;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == 'packageAssetFile' || names.contains(node.name))
      found = true;
  }
}

void checkArchiveReferences(
  String name,
  Map<String, String> sources,
  Map<String, Set<String>> archives, {
  Set<String> hostedDependencies = const {},
  Map<String, Uri> hostedPackageRoots = const {},
}) {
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
    final visitor = _ArchiveReferences(
      source,
      archives,
      entry.value,
      hostedDependencies,
      hostedPackageRoots,
    );
    for (final directive in unit.directives) {
      if (directive is ImportDirective || directive is ExportDirective) {
        final namespace = directive as NamespaceDirective;
        visitor.directive(namespace.uri);
        for (final configuration in namespace.configurations) {
          visitor.directive(configuration.uri);
        }
      } else if (directive is PartDirective) {
        visitor.directive(directive.uri);
      } else if (directive is PartOfDirective) {
        if (directive.uri case final uri?) visitor.directive(uri);
      } else if (directive is! LibraryDirective) {
        visitor.reject(directive, 'unsupported directive');
      }
    }
    unit.accept(visitor);
  }
}

Map<String, Uri> resolvedPackageRoots(File configFile) {
  final config =
      jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
  final roots = <String, Uri>{};
  for (final value in config['packages'] as List<dynamic>) {
    final package = value as Map<String, dynamic>;
    var root = configFile.uri.resolve(package['rootUri'] as String);
    if (!root.path.endsWith('/')) root = root.replace(path: '${root.path}/');
    var library = root.resolve(package['packageUri'] as String? ?? '');
    if (!library.path.endsWith('/')) {
      library = library.replace(path: '${library.path}/');
    }
    roots[package['name'] as String] = library;
  }
  return roots;
}

class LocalHostedRehearsal {
  LocalHostedRehearsal(this.server);
  final HttpServer server;
  final client = HttpClient();
  final temporary = Directory.systemTemp.createTempSync('monty-local-pub-');
  final versions = <String, Map<String, Object?>>{};
  final archives = <String, List<int>>{};
  final downloads = <String, int>{};
  String? serverFailure;
  String get url => 'http://localhost:${server.port}';

  static Future<LocalHostedRehearsal> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final hosted = LocalHostedRehearsal(server);
      hosted.server.listen(
        hosted.handle,
        onError: (Object error) {
          hosted.serverFailure = 'Local hosted server failed: $error';
        },
      );
      return hosted;
    } catch (_) {
      await server.close(force: true);
      rethrow;
    }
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
    registerArchive(name, file.readAsBytesSync(), spec);
  }

  void registerArchive(String name, List<int> archive, YamlMap spec) {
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
      await _respond(request);
    } catch (error) {
      serverFailure = 'Local hosted request failed: $error';
    }
  }

  Future<void> _respond(HttpRequest request) async {
    try {
      final name = request.uri.pathSegments.last.replaceFirst(
        RegExp(r'-0\.160\.0\.tar\.gz$'),
        '',
      );
      final version = versions[name];
      final archive = archives[name];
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
          archive != null) {
        downloads.update(name, (count) => count + 1, ifAbsent: () => 1);
        request.response.add(archive);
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
      try {
        await request.response.close();
      } catch (error) {
        serverFailure = 'Cannot close local hosted response: $error';
      }
    }
  }

  Future<void> checkArchiveToolchain(
    String name, {
    bool staticPrecheck = true,
  }) async {
    final bytes = archives[name];
    if (bytes == null) throw StateError('No registered archive for $name');
    final extracted = Directory('${temporary.path}/extracted-$name')
      ..createSync();
    final archive = File('${temporary.path}/toolchain-$name.tar.gz')
      ..writeAsBytesSync(bytes);
    final unpack = await Process.run('tar', [
      '-xzf',
      archive.path,
      '-C',
      extracted.path,
    ]);
    require(unpack.exitCode == 0, '$name extraction failed: ${unpack.stderr}');
    final sources = <String, String>{};
    for (final file in extracted.listSync(recursive: true).whereType<File>()) {
      if (file.path.endsWith('.dart')) {
        sources[file.path.substring(extracted.path.length + 1)] = file
            .readAsStringSync();
      }
    }
    final consumer = Directory('${temporary.path}/consumer-$name')
      ..createSync();
    File('${consumer.path}/pubspec.yaml')
        .writeAsStringSync('''name: archive_consumer
environment:
  sdk: ^3.14.0
dependencies:
  $name: 0.160.0
''');
    final environment = {
      'PUB_HOSTED_URL': url,
      'PUB_CACHE': '${temporary.path}/toolchain-cache',
      'DART_DATA_HOME': '${temporary.path}/dart-data',
    };
    Future<void> run(List<String> args) async {
      final result = await Process.run(
        Platform.resolvedExecutable,
        [if (!args.first.endsWith('.dill')) '--suppress-analytics', ...args],
        workingDirectory: consumer.path,
        environment: environment,
      );
      final output = '${result.stdout}${result.stderr}';
      stdout.writeln(
        '$name toolchain ${args.join(' ')} exit ${result.exitCode}',
      );
      stdout.write(output);
      require(
        result.exitCode == 0,
        '$name toolchain ${args.join(' ')} failed:\n$output',
      );
    }

    await run(['pub', 'get']);
    final roots = resolvedPackageRoots(
      File('${consumer.path}/.dart_tool/package_config.json'),
    );
    final libraryRoot = roots[name];
    if (libraryRoot == null) {
      throw StateError('Installed package configuration lacks $name');
    }
    // Installed libraries use the consumer's resolved dependency graph.
    final consumerConfig = File(
      '${consumer.path}/.dart_tool/package_config.json',
    );
    final installedConfig =
        jsonDecode(consumerConfig.readAsStringSync()) as Map<String, dynamic>;
    for (final value in installedConfig['packages'] as List<dynamic>) {
      final package = value as Map<String, dynamic>;
      package['rootUri'] = consumerConfig.uri
          .resolve(package['rootUri'] as String)
          .toString();
    }
    final installedTool = Directory.fromUri(
      libraryRoot.resolve('../.dart_tool/'),
    )..createSync(recursive: true);
    File('${installedTool.path}/package_config.json')
        .writeAsStringSync(jsonEncode(installedConfig));
    if (staticPrecheck) {
      checkArchiveReferences(
        name,
        sources,
        {
          for (final package in archives.keys)
            if (roots[package] case final libraryRoot?)
              package: {
                for (final file in Directory.fromUri(
                  libraryRoot.resolve('../'),
                ).listSync(recursive: true).whereType<File>())
                  file.path.substring(
                    libraryRoot.resolve('../').toFilePath().length,
                  ),
              },
        },
        hostedDependencies:
            (pubspec(extracted.path)['dependencies'] as YamlMap?)?.keys
                .cast<String>()
                .toSet() ??
            {},
        hostedPackageRoots: roots,
      );
    }
    final libraries = <String>[];
    final assets = _AssetCalls();
    for (final entry in sources.entries) {
      final unit = parseString(
        content: entry.value,
        throwIfDiagnostics: false,
      ).unit;
      unit.accept(assets);
      if (entry.key.startsWith('lib/') &&
          !unit.directives.any((directive) => directive is PartOfDirective)) {
        libraries.add(entry.key.substring(4));
      }
    }
    libraries.sort();
    String imports(Iterable<String> paths) => [
      '// ignore_for_file: unused_import, implementation_imports',
      for (final (index, path) in paths.indexed)
        "import 'package:$name/$path' as library$index;",
    ].join('\n');
    await run(['analyze', '--fatal-infos', libraryRoot.toFilePath()]);
    File('${consumer.path}/all.dart').writeAsStringSync('''${imports(libraries)}
${assets.paths.isEmpty ? '' : "import 'package:monty_analysis/src/package_asset.dart' as assets;"}
Future<void> main() async {
${assets.paths.map((path) => '  (await assets.packageAssetFile(${jsonEncode(path)})).readAsStringSync();').join('\n')}
}
''');
    await run(['compile', 'kernel', 'all.dart', '-o', 'all.dill']);
    await run(['all.dill']);
    require((downloads[name] ?? 0) > 0, '$name archive was not downloaded');
    stdout.writeln(
      '$name archive toolchain PASSED (${libraries.length} libraries, ${assets.paths.length} assets).',
    );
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
    try {
      await server.close(force: true);
    } finally {
      try {
        client.close(force: true);
      } finally {
        temporary.deleteSync(recursive: true);
      }
    }
  }
}

// The toolchain loads each literal asset through the installed helper.
class _AssetCalls extends RecursiveAstVisitor<void> {
  final paths = <String>{};

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'packageAssetFile' &&
        node.argumentList.arguments.length == 1) {
      final argument = node.argumentList.arguments.single;
      if (argument is StringLiteral && argument.stringValue != null) {
        paths.add(argument.stringValue!);
      }
    }
    super.visitMethodInvocation(node);
  }
}

Future<void> main(List<String> arguments) async {
  exitCode = await runPackageCheck(arguments);
}

/// Exit codes: 0 success, 64 usage, 65 failure, 69 blocked publication.
Future<int> runPackageCheck(
  List<String> arguments, {
  Future<LocalHostedRehearsal> Function() start = LocalHostedRehearsal.start,
  void Function(String)? reportFailure,
}) async {
  void report(Object error) =>
      (reportFailure ?? stderr.writeln)('FAILED: $error');
  if (arguments.any((arg) => arg != '--local-hosted')) {
    report('Usage: dart run tool/check_packages.dart [--local-hosted]');
    return 64;
  }
  try {
    final local = await start();
    try {
      final result = await _checkPackages(
        local,
        localPublication: arguments.contains('--local-hosted'),
      );
      require(local.serverFailure == null, '${local.serverFailure}');
      return result;
    } finally {
      await local.close();
    }
  } catch (error) {
    report(error);
    return 65;
  }
}

Future<File> ensurePackageConfiguration(String directory) async {
  final config = File('$directory/.dart_tool/package_config.json');
  final get = await Process.run(Platform.resolvedExecutable, [
    '--suppress-analytics',
    'pub',
    'get',
  ], workingDirectory: directory);
  require(
    get.exitCode == 0 && config.existsSync(),
    'Run `dart pub get` in $directory. '
    'Dependency resolution failed (exit ${get.exitCode}):\n'
    '${get.stdout}\n${get.stderr}',
  );
  return config;
}

Future<void> createPackageArchive(
  String directory,
  File archive, {
  required String repositoryRoot,
}) async {
  final pack = await Process.run(
    Platform.resolvedExecutable,
    [
      '--suppress-analytics',
      'pub',
      'publish',
      '--skip-validation',
      '--to-archive=${archive.path}',
    ],
    workingDirectory: directory,
    environment: {'GIT_CEILING_DIRECTORIES': repositoryRoot},
  );
  require(
    pack.exitCode == 0,
    '$directory archive creation failed: ${pack.stdout} ${pack.stderr}',
  );
}

Future<int> _checkPackages(
  LocalHostedRehearsal local, {
  required bool localPublication,
}) async {
  final staging = Directory.systemTemp.createTempSync('a5-hosted-');
  try {
    return await _checkStagedPackages(
      local,
      staging,
      localPublication: localPublication,
    );
  } finally {
    staging.deleteSync(recursive: true);
  }
}

Future<int> _checkStagedPackages(
  LocalHostedRehearsal local,
  Directory staging, {
  required bool localPublication,
}) async {
  final archives = <String, Set<String>>{};
  final reports = Directory.systemTemp.createTempSync('monty-package-reports-');
  stdout.writeln('Package reports: ${reports.path}');
  final environment = <String, String>{
    if (localPublication) 'PUB_HOSTED_URL': local.url,
    if (localPublication) 'PUB_CACHE': '${local.temporary.path}/cache',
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

    final configFile = await ensurePackageConfiguration(directory);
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
      final path = packages[packageName];
      if (path == null) {
        throw StateError(
          '$directory package configuration lacks runtime dependency $packageName',
        );
      }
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
    final report = File('${reports.path}/$name-dry-run.log');
    report.writeAsStringSync(output);
    stdout.writeln('$name dry-run exit ${result.exitCode}: ${report.path}');
    stdout.writeln(
      output.split('\n').reversed.take(24).toList().reversed.join('\n'),
    );
    record('$name worktree', publishStatus(name, result.exitCode, output));

    final archiveFile = File('${staging.path}/$name.tar.gz');
    await createPackageArchive(directory, archiveFile, repositoryRoot: root);
    final staged = Directory('${staging.path}/$name')..createSync();
    final unpack = await Process.run('tar', [
      '-xzf',
      archiveFile.path,
      '-C',
      staged.path,
    ]);
    require(unpack.exitCode == 0, '$name extraction failed: ${unpack.stderr}');
    final paths = {
      for (final file in staged.listSync(recursive: true).whereType<File>())
        file.path.substring(staged.path.length + 1),
    };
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
          r'(^|/)(experiments|native|literal_check|hook|hooks|build|coverage|\.dart_tool|__pycache__|test|tool)(/|$)',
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
    final hostedDependencies = (spec['dependencies'] as YamlMap).keys
        .cast<String>()
        .toSet();
    final sources = {
      for (final path in paths)
        if (path.endsWith('.dart'))
          path: File('${staged.path}/$path').readAsStringSync(),
    };
    local.registerArchive(name, archiveFile.readAsBytesSync(), spec);
    final overrides = File('${staged.path}/pubspec_overrides.yaml');
    if (!localPublication) {
      // Archive dependencies resolve from staged files before publication.
      final archivedDependencies = hostedDependencies.where(
        archives.containsKey,
      );
      if (archivedDependencies.isNotEmpty) {
        overrides.writeAsStringSync(
          jsonEncode({
            'dependency_overrides': {
              for (final dependency in archivedDependencies)
                dependency: {'path': '${staging.path}/$dependency'},
            },
          }),
        );
      }
    }
    try {
      final get = await Process.run(
        Platform.resolvedExecutable,
        ['--suppress-analytics', 'pub', 'get'],
        workingDirectory: staged.path,
        environment: environment,
      );
      require(
        get.exitCode == 0,
        '$name staged pub get failed: ${get.stdout}\n${get.stderr}',
      );
    } finally {
      if (overrides.existsSync()) overrides.deleteSync();
    }
    final stagedConfig = File('${staged.path}/.dart_tool/package_config.json');
    final hostedPackageRoots = resolvedPackageRoots(stagedConfig);
    checkArchiveReferences(
      name,
      sources,
      archives,
      hostedDependencies: hostedDependencies,
      hostedPackageRoots: hostedPackageRoots,
    );
    stdout.writeln('$name archive checks pass (${paths.length} entries).');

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
    File('${reports.path}/$name-hosted-dry-run.log')
        .writeAsStringSync(hostedOutput);
    stdout.writeln('$name hosted dry-run exit ${hosted.exitCode}');
    stdout.writeln(
      hostedOutput.split('\n').reversed.take(16).toList().reversed.join('\n'),
    );
    record('$name hosted', publishStatus(name, hosted.exitCode, hostedOutput));
  }
  for (final name in ['monty_analysis', 'monty_analysis_plugin']) {
    await local.checkArchiveToolchain(name);
  }
  {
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
  final result = packageCheckExitCode(statuses);
  stdout.writeln(
    result == 65
        ? 'FAILED: package validation requires exit 0 and zero warnings.'
        : result == 69
        ? 'BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.'
        : 'PASSED: both packages pass every dry run with zero warnings.',
  );
  return result;
}
