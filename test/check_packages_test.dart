import 'dart:convert';
import 'dart:io';

import 'package:monty_analysis/src/package_asset.dart';
import 'package:test/test.dart';

import '../tool/check_packages.dart';

void main() {
  const tool = 'monty_analysis';
  const plugin = 'monty_analysis_plugin';
  const absentTool =
      'could not find package monty_analysis at https://pub.dev, '
      'version solving failed';

  final hosted = Directory.systemTemp.createTempSync('archive-hosted-');
  final hostedPackageRoots = {'hosted': hosted.uri.resolve('lib/')};
  setUpAll(() {
    Directory('${hosted.path}/lib').createSync();
    File('${hosted.path}/lib/main.dart').writeAsStringSync('library;');
    Directory('${hosted.path}/lib/directory.dart').createSync();
  });
  tearDownAll(() => hosted.deleteSync(recursive: true));

  test('nested package archive ignores the parent publish exclusions', () async {
    final root = Directory.systemTemp.createTempSync('nested-archive-');
    addTearDown(() => root.deleteSync(recursive: true));
    final git = await Process.run('git', ['init', root.path]);
    expect(git.exitCode, 0, reason: '${git.stderr}');
    File('${root.path}/.pubignore').writeAsStringSync('/plugin/\n');
    final package = Directory('${root.path}/plugin')..createSync();
    File('${package.path}/pubspec.yaml').writeAsStringSync(
      'name: nested_fixture\nversion: 0.160.0\nenvironment:\n  sdk: ^3.14.0\n',
    );
    Directory('${package.path}/lib').createSync();
    File('${package.path}/lib/main.dart').writeAsStringSync('library;');
    final archive = File('${root.path}/plugin.tar.gz');
    await createPackageArchive(
      package.path,
      archive,
      repositoryRoot: root.path,
    );
    final listing = await Process.run('tar', ['-tzf', archive.path]);
    expect(listing.exitCode, 0, reason: '${listing.stderr}');
    expect(
      '${listing.stdout}'.split('\n'),
      containsAll(['pubspec.yaml', 'lib/main.dart']),
    );
  });

  test('missing package configuration runs pub get', () async {
    final package = Directory.systemTemp.createTempSync('unresolved-package-');
    addTearDown(() => package.deleteSync(recursive: true));
    File('${package.path}/pubspec.yaml').writeAsStringSync(
      'name: unresolved_fixture\nenvironment:\n  sdk: ^3.14.0\n',
    );
    final config = await ensurePackageConfiguration(package.path);
    expect(config.existsSync(), isTrue);
    expect(
      (jsonDecode(config.readAsStringSync())
          as Map<String, dynamic>)['packages'],
      isNotEmpty,
    );
  });

  test(
    'existing configurations refresh changed dependencies and lockfiles',
    () async {
      final package = Directory.systemTemp.createTempSync('stale-package-');
      addTearDown(() => package.deleteSync(recursive: true));
      final spec = File('${package.path}/pubspec.yaml')
        ..writeAsStringSync(
          'name: stale_fixture\nenvironment:\n  sdk: ^3.14.0\n',
        );
      final config = await ensurePackageConfiguration(package.path);
      final dependency = Directory('${package.path}/dependency')..createSync();
      File('${dependency.path}/pubspec.yaml').writeAsStringSync(
        'name: local_dependency\nenvironment:\n  sdk: ^3.14.0\n',
      );
      spec.writeAsStringSync('''name: stale_fixture
environment:
  sdk: ^3.14.0
dependencies:
  local_dependency:
    path: dependency
''');
      config.setLastModifiedSync(DateTime(2000));
      await ensurePackageConfiguration(package.path);
      expect(resolvedPackageRoots(config), contains('local_dependency'));

      config.writeAsStringSync('{"configVersion":2,"packages":[]}');
      config.setLastModifiedSync(DateTime(2000));
      File('${package.path}/pubspec.lock').setLastModifiedSync(DateTime.now());
      await ensurePackageConfiguration(package.path);
      expect(resolvedPackageRoots(config), contains('local_dependency'));
    },
  );

  test('invalid arguments print usage and exit 64', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      '--suppress-analytics',
      'run',
      'tool/check_packages.dart',
      '--invalid',
    ]);
    expect(result.exitCode, 64);
    expect(
      '${result.stderr}',
      contains(
        'FAILED: Usage: dart run tool/check_packages.dart [--local-hosted]',
      ),
    );
    expect('${result.stderr}', isNot(contains('Unhandled exception')));
  });

  test('startup errors report a failure and return 65', () async {
    for (final error in <Object>[
      const SocketException('Localhost bind denied'),
      const FileSystemException('Temporary directory denied'),
      const FormatException('Malformed package configuration'),
      TypeError(),
    ]) {
      final messages = <String>[];
      final code = await runPackageCheck(
        [],
        start: () async => throw error,
        reportFailure: messages.add,
      );
      expect(code, 65);
      expect(messages.single, 'FAILED: $error');
    }
  });

  test('unregistered archives report the missing package', () async {
    final server = await LocalHostedRehearsal.start();
    addTearDown(server.close);
    await expectLater(
      server.checkArchiveToolchain('absent'),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'diagnostic',
          'No registered archive for absent',
        ),
      ),
    );
  });

  test('failed dependency resolution names the pub get command', () async {
    final package = Directory.systemTemp.createTempSync('invalid-package-');
    addTearDown(() => package.deleteSync(recursive: true));
    File('${package.path}/pubspec.yaml')
        .writeAsStringSync('''name: invalid_fixture
environment:
  sdk: ^3.14.0
dependencies:
  missing:
    path: absent
''');
    await expectLater(
      ensurePackageConfiguration(package.path),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'diagnostic',
          contains('Run `dart pub get` in ${package.path}'),
        ),
      ),
    );
  });

  final archives = <String, Set<String>>{
    tool: {
      'lib/src/hostgen/emit.py',
      'lib/src/hostgen/hostgen.dart',
      'pubspec.yaml',
    },
    plugin: {'lib/main.dart'},
  };
  test('archive references reject missing imports', () {
    expect(
      () => checkArchiveReferences(tool, {
        'lib/main.dart': "import 'missing.dart';",
      }, archives),
      throwsStateError,
    );
  });
  test('directives reject unsupported schemes and unresolved references', () {
    for (final uri in [
      'src%2Fhostgen/hostgen.dart',
      'dart:missing_round7',
      'file:///tmp/omitted.dart',
      'https://example.com/omitted.dart',
      'data:text/plain,omitted',
      'custom:omitted.dart',
      'archive:/monty_analysis/lib/src/hostgen/hostgen.dart',
      'package:undeclared/omitted.dart',
      'package:monty_analysis/missing.dart',
      'package:monty_analysis_plugin/missing.dart',
      'package:hosted/../omitted.dart',
      '//example.com/omitted.dart',
      '/tmp/omitted.dart',
      '../../monty_analysis_plugin/lib/main.dart',
      'src/hostgen/hostgen.dart?unchecked',
      'src/hostgen/hostgen.dart#unchecked',
    ]) {
      for (final source in [
        "import '$uri';",
        "export '$uri';",
        "part '$uri';",
        "part of '$uri';",
        "import 'dart:io' if (dart.library.io) '$uri';",
        "export 'dart:io' if (dart.library.io) '$uri';",
      ]) {
        expect(
          () => checkArchiveReferences(
            tool,
            {'lib/main.dart': source},
            archives,
            hostedDependencies: {'hosted'},
            hostedPackageRoots: hostedPackageRoots,
          ),
          throwsStateError,
          reason: source,
        );
      }
    }
  });

  test('every directive URI and conditional alternative requires a file', () {
    for (final source in [
      "import 'missing.dart';",
      "export 'missing.dart';",
      "part 'missing.dart';",
      "part of 'missing.dart';",
      "import 'dart:io' if (dart.library.io) 'missing.dart';",
      "export 'dart:io' if (dart.library.io) 'missing.dart';",
      "import 'dart:io' if (dart.library.io) 'src/hostgen/hostgen.dart' if (dart.library.html) 'missing.dart';",
      "export 'dart:io' if (dart.library.io) 'missing.dart' if (dart.library.html) 'src/hostgen/hostgen.dart';",
      r"part of '${name}.dart';",
    ]) {
      expect(
        () => checkArchiveReferences(tool, {'lib/main.dart': source}, archives),
        throwsStateError,
        reason: source,
      );
    }
  });

  test(
    'recognized directives accept SDK, archive, and hosted dependency URIs',
    () {
      for (final source in [
        'library;',
        'library named;',
        'part of named;',
        "part of 'src/hostgen/hostgen.dart';",
        "part 'src/hostgen/hostgen.dart';",
        "import 'dart:io';",
        "import 'package:hosted/main.dart';",
        "import 'package:monty_analysis/src/hostgen/hostgen.dart';",
        "export 'package:monty_analysis_plugin/main.dart';",
        "import 'src/hostgen/hostgen.dart' if (dart.library.io) 'dart:io' if (dart.library.html) 'package:hosted/main.dart';",
        "export 'dart:io' if (dart.library.io) 'src/hostgen/hostgen.dart';",
      ]) {
        checkArchiveReferences(
          tool,
          {'lib/main.dart': source},
          archives,
          hostedDependencies: {'hosted'},
          hostedPackageRoots: hostedPackageRoots,
        );
      }
      expect(
        () => checkArchiveReferences(tool, {
          'lib/main.dart': "import 'package:hosted/main.dart';",
        }, archives),
        throwsStateError,
      );
    },
  );

  test('directives validate complete strings and reject interpolation', () {
    for (final source in [
      "import 'miss' 'ing.dart';",
      "export 'miss' 'ing.dart';",
      "part 'miss' 'ing.dart';",
      "import 'src/hostgen/hostgen.dart' if (dart.library.io) 'miss' 'ing.dart';",
      r"import '${name}.dart';",
      r"export 'src/${name}.dart';",
    ]) {
      expect(
        () => checkArchiveReferences(tool, {'lib/main.dart': source}, archives),
        throwsStateError,
        reason: source,
      );
    }
    checkArchiveReferences(tool, {
      'lib/main.dart': "import 'src/hostgen/' 'hostgen.dart';",
    }, archives);
  });

  test('directives require files even when a directory has Dart children', () {
    expect(
      () => checkArchiveReferences(
        tool,
        {'lib/main.dart': "import 'missing.dart';"},
        {
          tool: {
            'lib/missing.dart',
            'lib/missing.dart/',
            'lib/missing.dart/other.dart',
          },
        },
      ),
      throwsStateError,
    );
  });

  test('helpers require literal paths and matching archive entry types', () {
    for (final call in [
      "packageAssetFile(path)",
      "packageAssetFile('lib/src/hostgen/missing.py')",
      "packageAssetFile('lib/src/hostgen')",
      "packageAssetFile('lib/src/hostgen/')",
      "packageAssetFile('lib/src/hostgen/emit.py/')",
      "packageAssetFile('../../monty_analysis_plugin/lib/main.dart')",
      "packageAssetDirectory('src/hostgen/emit.py')",
      "packageAssetDirectory('missing')",
      "packageAssetFile()",
      "packageAssetFile('lib/src/hostgen/emit.py', 'extra')",
      "packageAssetFile(path: 'src/hostgen/emit.py')",
      r"packageAssetFile('lib/src/${name}.py')",
      "packageAssetFile('../pubspec.yaml' + '')",
      "packageAssetFile('/lib/src/hostgen/emit.py')",
      "packageAssetFile('package:monty_analysis/src/hostgen/emit.py')",
    ]) {
      expect(
        () => checkArchiveReferences(plugin, {
          'lib/main.dart': 'void read() {\n  $call;\n}',
        }, archives),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'diagnostic',
            contains('lib/main.dart:2'),
          ),
        ),
        reason: call,
      );
    }
    checkArchiveReferences(plugin, {
      'lib/main.dart': """
Future<void> read() async {
  await packageAssetFile('lib/src/hostgen/emit' '.py');
  await assets.packageAssetFile('pubspec.yaml');
}
""",
    }, archives);
  });

  test('asset loader and checker reject ambiguous literal paths', () async {
    for (final path in [
      'src%2Fhostgen%2Femit.py',
      'lib/src%2Fhostgen%2Femit.py',
      'lib/src/hostgen/%65mit.py',
      r'lib\src\hostgen\emit.py',
      'lib/src/../src/hostgen/emit.py',
      'lib/src/./hostgen/emit.py',
      'lib//src/hostgen/emit.py',
      '/lib/src/hostgen/emit.py',
      'lib/src/hostgen/emit.py/',
      '../pubspec.yaml',
      '',
      'lib/src/hostgen/emit.py?query',
      'lib/src/hostgen/emit.py#fragment',
      'lib/src/hostgen/emit.py\n',
      'file:lib/src/hostgen/emit.py',
    ]) {
      expect(isValidPackageAssetPath(path), isFalse, reason: path);
      await expectLater(
        packageAssetFile(path),
        throwsArgumentError,
        reason: path,
      );
      expect(
        () => checkArchiveReferences(tool, {
          'lib/main.dart':
              'void read() { packageAssetFile(${jsonEncode(path)}); }',
        }, archives),
        throwsStateError,
        reason: path,
      );
    }
    final emitter = await packageAssetFile('lib/src/hostgen/emit.py');
    expect(emitter.readAsStringSync(), contains('import'));
    final spec = await packageAssetFile('pubspec.yaml');
    expect(spec.readAsStringSync(), contains('name: monty_analysis'));
  });

  test('resolved package roots honor rootUri and packageUri', () {
    final config = File('${hosted.path}/package_config.json');
    for (final root in [
      'dependency',
      'dependency/',
      hosted.uri.resolve('dependency').toString(),
    ]) {
      for (final packageUri in ['sources', 'sources/', null]) {
        config.writeAsStringSync(
          jsonEncode({
            'configVersion': 2,
            'packages': [
              {
                'name': 'hosted',
                'rootUri': root,
                if (packageUri != null) 'packageUri': packageUri,
              },
            ],
          }),
        );
        final roots = resolvedPackageRoots(config);
        final expected = hosted.uri.resolve(
          packageUri == null ? 'dependency/' : 'dependency/sources/',
        );
        expect(roots['hosted'], expected);
        Directory.fromUri(expected).createSync(recursive: true);
        File.fromUri(expected.resolve('main.dart'))
            .writeAsStringSync('library;');
        checkArchiveReferences(
          tool,
          {'lib/main.dart': "import 'package:hosted/main.dart';"},
          archives,
          hostedDependencies: {'hosted'},
          hostedPackageRoots: roots,
        );
        expect(
          () => checkArchiveReferences(
            tool,
            {'lib/main.dart': "import 'package:hosted/missing.dart';"},
            archives,
            hostedDependencies: {'hosted'},
            hostedPackageRoots: roots,
          ),
          throwsStateError,
        );
      }
    }
  });

  test('hosted directives require an existing resolved dependency file', () {
    for (final uri in [
      'package:yaml/does_not_exist_round6.dart',
      'package:hosted/missing.dart',
      'package:hosted/directory.dart',
    ]) {
      for (final source in [
        "import '$uri';",
        "export '$uri';",
        "part '$uri';",
        "part of '$uri';",
        "import 'dart:io' if (dart.library.io) '$uri';",
        "export 'dart:io' if (dart.library.io) '$uri';",
      ]) {
        expect(
          () => checkArchiveReferences(
            tool,
            {'lib/main.dart': source},
            archives,
            hostedDependencies: {'hosted', 'yaml'},
            hostedPackageRoots: {
              ...hostedPackageRoots,
              'yaml': hostedPackageRoots['hosted']!,
            },
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'diagnostic',
              contains('missing hosted dependency file'),
            ),
          ),
          reason: source,
        );
      }
    }
    expect(
      () => checkArchiveReferences(
        tool,
        {'lib/main.dart': "import 'package:hosted/main.dart';"},
        archives,
        hostedDependencies: {'hosted'},
      ),
      throwsStateError,
    );
  });

  test('asset handles and contents cannot become workspace paths', () {
    for (final expression in [
      "final d = await packageAssetDirectory('src/hostgen'); readWorkspaceFile(d.path + '/missing.py')",
      "final d = await packageAssetDirectory('src/hostgen'); readWorkspaceFile(d.path)",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); readWorkspaceFile(f.parent.path + '/missing.py')",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); final alias = f; alias.parent",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); (f as dynamic).uri",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); f..parent",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); final path = f.readAsStringSync(); readWorkspaceFile(path)",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); Uri.parse(f.readAsStringSync())",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); Uri(path: f.readAsStringSync())",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); new Uri(path: f.readAsStringSync())",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); File(f.path)",
      "final f = await packageAssetFile('lib/src/hostgen/emit.py'); Directory.fromUri(f.uri)",
    ]) {
      expect(
        () => checkArchiveReferences(tool, {
          'lib/main.dart': 'Future<void> read() async { $expression; }',
        }, archives),
        throwsStateError,
        reason: expression,
      );
    }
  });

  test('asset contents can be written to a fixed workspace path', () {
    checkArchiveReferences(tool, {
      'lib/main.dart': """
Future<void> copy() async {
  final asset = await packageAssetFile('lib/src/hostgen/emit.py');
  writeWorkspaceFile('emitter-copy.py', asset.readAsStringSync());
}
""",
    }, archives);
  });

  test(
    'asset values have no path, URI, or parent in the Dart type system',
    () async {
      final temporary = Directory.systemTemp.createTempSync('asset-types-');
      try {
        final fixture = File('${temporary.path}/main.dart');
        fixture.writeAsStringSync("""
import 'package:monty_analysis/src/package_asset.dart';
import 'package:monty_analysis/src/workspace_io.dart';
Future<void> main() async {
  final asset = await packageAssetFile('lib/src/hostgen/emit.py');
  print(asset.path);
  print(asset.uri);
  print(asset.parent);
  readWorkspaceFile(asset);
}
""");
        final result = await Process.run(Platform.resolvedExecutable, [
          '--suppress-analytics',
          '--packages=${Directory.current.path}/.dart_tool/package_config.json',
          'analyze',
          '--fatal-infos',
          fixture.path,
        ]);
        expect(result.exitCode, isNot(0));
        final output = '${result.stdout}${result.stderr}';
        for (final property in ['path', 'uri', 'parent']) {
          expect(output, contains("The getter '$property' isn't defined"));
        }
        expect(output, contains('argument_type_not_assignable'));
      } finally {
        temporary.deleteSync(recursive: true);
      }
    },
  );

  test('direct asset APIs and renamed tear-offs fail with file and line', () {
    for (final expression in [
      "final f = (await Isolate.resolvePackageUri(Uri.parse('package:monty_analysis/src/hostgen/emit.py')))!.resolve; f('missing.py')",
      "File.fromUri(Uri.parse('package:monty_analysis/src/hostgen/')).readAsStringSync()",
      "Isolate.resolvePackageUri(Uri.parse('package:monty_analysis/src/hostgen/emit.py'))",
      "final f = Uri.parse('package:monty_analysis/src/hostgen/').resolve; f('missing.py')",
      "final f = uri.resolveUri; f(other)",
      "final f = Isolate.resolvePackageUri; f(other)",
      "final f = File.new; f('missing.py')",
      "final f = io.File.fromUri; f(other)",
      "final f = Directory.new; f('missing')",
      "final f = Platform.script",
      "io.File('anything')",
      "new File('anything')",
      "Directory('anything')",
      "final f = packageAssetFile; f('src/hostgen/emit.py')",
      "final f = assets.packageAssetDirectory; f('src/hostgen')",
    ]) {
      expect(
        () => checkArchiveReferences(plugin, {
          'lib/main.dart': 'Future<void> read() async {\n  $expression;\n}',
        }, archives),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'diagnostic',
            contains('lib/main.dart:2'),
          ),
        ),
        reason: expression,
      );
    }
  });

  test('helper calls inside the helper also require literal paths', () {
    expect(
      () => checkArchiveReferences(tool, {
        'lib/src/package_asset.dart':
            'void read(String path) { packageAssetFile(path); }',
      }, archives),
      throwsStateError,
    );
  });

  test('type aliases cannot hide direct file access', () {
    expect(
      () => checkArchiveReferences(plugin, {
        'lib/main.dart': 'library;\ntypedef LocalFile = io.File;',
      }, archives),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'diagnostic',
          contains('lib/main.dart:2'),
        ),
      ),
    );
  });

  test('only the root asset helper can use direct asset APIs', () {
    const source = "final f = File.fromUri; final d = Directory.new;";
    checkArchiveReferences(tool, {
      'lib/src/package_asset.dart': source,
    }, archives);
    for (final name in [tool, plugin]) {
      expect(
        () => checkArchiveReferences(name, {
          name == tool ? 'lib/other.dart' : 'lib/src/package_asset.dart':
              source,
        }, archives),
        throwsStateError,
      );
    }
  });

  test('CI accepts only a clean blocked publication status', () async {
    for (final sample in [
      (0, '', '', 0),
      (
        69,
        'BLOCKED_ON_PUBLISH: publish monty_analysis before the plugin.',
        '',
        0,
      ),
      (69, '', '', 1),
      (69, '', 'BLOCKED_ON_PUBLISH', 1),
      (69, 'BLOCKED_ON_PUBLISH\nFAILED: another check', '', 1),
      (69, 'BLOCKED_ON_PUBLISH', 'unhandled exception', 1),
      (65, 'BLOCKED_ON_PUBLISH', '', 65),
    ]) {
      final result = await Process.run('bash', [
        'tool/check_packages_ci.sh',
        'bash',
        '-c',
        r'printf "%s\n" "$1"; printf "%s" "$2" >&2; exit "$3"',
        'fixture',
        sample.$2,
        sample.$3,
        '${sample.$1}',
      ]);
      expect(result.exitCode, sample.$4, reason: '$sample: ${result.stderr}');
    }
  });

  test('hosted consumer rejects an incompatible downloaded plugin', () async {
    final hosted = await LocalHostedRehearsal.start();
    final fixture = Directory('${hosted.temporary.path}/plugin')..createSync();
    try {
      File('${fixture.path}/pubspec.yaml')
          .writeAsStringSync('''name: monty_analysis_plugin
version: 0.160.0
environment:
  sdk: ^3.14.0
dependencies:
  analysis_server_plugin: ^0.3.26
''');
      Directory('${fixture.path}/lib').createSync();
      File('${fixture.path}/lib/main.dart').writeAsStringSync(
        '''import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

final plugin = MontyPlugin(0);
class MontyPlugin extends Plugin {
  MontyPlugin(int required);
  @override
  String get name => 'fixture';
  @override
  Future<void> register(PluginRegistry registry) async {}
}
''',
      );
      await hosted.stage(fixture.path);
      final result = await hosted.analyzeConsumer();
      expect(hosted.downloads[plugin], greaterThan(0));
      expect(result.exitCode, isNot(0));
      expect('${result.stdout}', contains('not_enough_positional_arguments'));
    } finally {
      await hosted.close();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('installed public library diagnostics fail under fatal infos', () async {
    final server = await LocalHostedRehearsal.start();
    addTearDown(server.close);
    final fixture = Directory('${server.temporary.path}/fixture')..createSync();
    File('${fixture.path}/pubspec.yaml')
        .writeAsStringSync('''name: archive_fixture
version: 0.160.0
environment:
  sdk: ^3.14.0
''');
    File('${fixture.path}/analysis_options.yaml').writeAsStringSync('''analyzer:
  errors:
    unused_import: info
''');
    Directory('${fixture.path}/lib').createSync();
    File('${fixture.path}/lib/public.dart')
        .writeAsStringSync("import 'dart:math';\nvoid publicFunction() {}\n");
    await server.stage(fixture.path);
    await expectLater(
      server.checkArchiveToolchain('archive_fixture'),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'analyzer failure',
          allOf(
            contains('toolchain analyze --fatal-infos'),
            contains('unused_import'),
            contains('info -'),
          ),
        ),
      ),
    );
    expect(server.downloads['archive_fixture'], greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 2)));

  for (final uri in ['src%2Fhostgen/hostgen.dart', 'dart:missing_round7']) {
    test('archive toolchain rejects $uri without the static pre-check', () async {
      final server = await LocalHostedRehearsal.start();
      final fixture = Directory('${server.temporary.path}/fixture')
        ..createSync();
      try {
        File('${fixture.path}/pubspec.yaml')
            .writeAsStringSync('''name: archive_fixture
version: 0.160.0
environment:
  sdk: ^3.14.0
''');
        Directory('${fixture.path}/lib/src/src/hostgen')
            .createSync(recursive: true);
        File('${fixture.path}/lib/public.dart').writeAsStringSync('library;');
        File('${fixture.path}/lib/src/private.dart')
            .writeAsStringSync("import '$uri';\nfinal value = marker;");
        File('${fixture.path}/lib/src/src/hostgen/hostgen.dart')
            .writeAsStringSync('const marker = 1;');
        await server.stage(fixture.path);
        await expectLater(
          server.checkArchiveToolchain(
            'archive_fixture',
            staticPrecheck: false,
          ),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'toolchain failure',
              allOf(
                contains(
                  uri.startsWith('dart:')
                      ? 'toolchain analyze --fatal-infos'
                      : 'toolchain compile kernel all.dart -o all.dill failed',
                ),
                contains(uri.startsWith('dart:') ? 'uri_does_not_exist' : uri),
              ),
            ),
          ),
        );
        expect(server.downloads['archive_fixture'], greaterThan(0));
      } finally {
        await server.close();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  for (final present in [true, false]) {
    test(
      'archive runtime loads assets through the real helper: $present',
      () async {
        final server = await LocalHostedRehearsal.start();
        final fixture = Directory('${server.temporary.path}/fixture')
          ..createSync();
        try {
          File('${fixture.path}/pubspec.yaml')
              .writeAsStringSync('''name: monty_analysis
version: 0.160.0
environment:
  sdk: ^3.14.0
''');
          Directory('${fixture.path}/lib/src').createSync(recursive: true);
          File('lib/src/package_asset.dart')
              .copySync('${fixture.path}/lib/src/package_asset.dart');
          File('${fixture.path}/lib/public.dart')
              .writeAsStringSync('''import 'src/package_asset.dart';
Future<void> read() async { await packageAssetFile('asset.txt'); }
''');
          if (present)
            File('${fixture.path}/asset.txt')
                .writeAsStringSync('asset contents');
          await server.stage(fixture.path);
          final check = server.checkArchiveToolchain(
            tool,
            staticPrecheck: false,
          );
          if (present) {
            await check;
          } else {
            await expectLater(
              check,
              throwsA(
                isA<StateError>().having(
                  (error) => error.message,
                  'asset load failure',
                  allOf(
                    contains('toolchain all.dill failed'),
                    contains('asset.txt'),
                  ),
                ),
              ),
            );
          }
        } finally {
          await server.close();
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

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
