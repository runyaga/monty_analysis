import 'dart:io';

import 'package:analysis_server_plugin/edit/dart/correction_producer.dart';
import 'package:analysis_server_plugin/edit/fix/dart_fix_context.dart';
import 'package:analysis_server_plugin/src/correction/fix_generators.dart';
import 'package:analysis_server_plugin/src/correction/fix_processor.dart';
import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/file_system/file_system.dart' show ResourceProvider;
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:analyzer/instrumentation/noop_service.dart';
import 'package:analyzer_plugin/protocol/protocol_common.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_builder_core.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_workspace.dart';
import 'package:analyzer_plugin/utilities/fixes/fixes.dart';
import 'package:monty_analysis/src/hostgen/freshness.dart';
import 'package:monty_analysis_plugin/src/regenerate.dart';
import 'package:monty_analysis_plugin/src/regenerate_fix.dart';
import 'package:monty_analysis_plugin/main.dart';
import 'package:test/test.dart';

import 'bindings_test.dart' show BindingsFixture;

void main() {
  late Directory package;
  late Map<String, String Function()> assets;
  final physical = PhysicalResourceProvider.INSTANCE;
  File file(String name) => File('${package.path}/$name');
  void write(String name, String content) {
    file(name).parent.createSync(recursive: true);
    file(name).writeAsStringSync(content);
  }

  Regeneration regeneration({HostgenRunner? runner}) =>
      Regeneration(package.path, physical, assets, runner: runner);
  Future<void> apply(List<BindingReplacement> edits) async {
    for (final edit in edits) {
      expect(
        file(edit.path).existsSync()
            ? file(edit.path).readAsStringSync()
            : null,
        edit.before,
      );
      write(edit.path, edit.after);
    }
  }

  Future<void> diagnostic(bool stale) async {
    final fixture = BindingsFixture(assets)..setUp();
    try {
      for (final entry in package.listSync(recursive: true).whereType<File>()) {
        if (entry.path.contains('/.dart_tool/')) continue;
        final relative = entry.path.substring(package.path.length + 1);
        fixture.newFile(
          '${fixture.testPackageRootPath}/$relative',
          entry.readAsStringSync(),
        );
      }
      final result = await fixture.resolveFile(
        '${fixture.testPackageRootPath}/lib/sample.dart',
      );
      expect(
        result.diagnostics.any(
          (d) =>
              d.diagnosticCode.lowerCaseName.split('.').last ==
              'monty_stale_binding',
        ),
        stale,
      );
    } finally {
      await fixture.tearDown();
    }
  }

  setUp(() async {
    package = Directory.systemTemp.createTempSync('monty fix spaces ');
    assets = await installedToolAssets();
    write('pubspec.yaml', '''
name: fix_consumer
environment:
  sdk: ^3.14.0
dart_monty:
  hostgen:
    sample:
      integers: int
      library: lib/sample.dart
      stubs: sample.pyi
    other:
      integers: int
      library: lib/other.dart
      stubs: other.pyi
''');
    write('lib/sample.dart', 'library;\n');
    write('lib/other.dart', 'library;\n');
    write('sample.pyi', 'def value(x: int) -> int: ...\n');
    write('other.pyi', 'def other() -> str: ...\n');
    write('hostgen/keep.txt', 'user file\n');
  });
  tearDown(() => package.deleteSync(recursive: true));

  test(
    'preview applies every job and the real check accepts all edits',
    () async {
      await diagnostic(true);
      final collection = AnalysisContextCollection(
        includedPaths: [package.path],
      );
      addTearDown(collection.dispose);
      final session = collection
          .contextFor(file('lib/sample.dart').path)
          .currentSession;
      final library = await session.getResolvedLibrary(
        file('lib/sample.dart').path,
      ) as ResolvedLibraryResult;
      final context = CorrectionProducerContext.createResolved(
        libraryResult: library,
        unitResult: library.units.first,
      );
      final producer = RegenerateBindings(context: context);
      expect(producer.fixKind.message, 'Regenerate Monty bindings');
      expect(producer.canBeAppliedAutomatically, isFalse);
      final builder = ChangeBuilder(session: session);
      await producer.compute(builder);
      final edits = builder.sourceChange.edits;
      expect(
        edits.map((e) => e.file),
        containsAll([
          file('lib/sample.g.dart').path,
          file('lib/other.g.dart').path,
          file('hostgen.manifest.json').path,
          file('hostgen/lib/sample/sample.declarations.json').path,
          file('hostgen/lib/sample/sample.raw.pyi').path,
        ]),
      );
      expect(file('hostgen.manifest.json').existsSync(), isFalse);
      for (final path in [
        'pubspec.yaml',
        'sample.pyi',
        'other.pyi',
        'lib/sample.dart',
        'lib/other.dart',
      ]) {
        final guard = edits.singleWhere((edit) => edit.file == file(path).path);
        expect(
          guard.fileStamp,
          physical.getFile(file(path).path).modificationStamp,
        );
        expect(
          SourceEdit.applySequence(file(path).readAsStringSync(), guard.edits),
          file(path).readAsStringSync(),
        );
      }
      for (final edit in edits) {
        final target = File(edit.file);
        final before = target.existsSync() ? target.readAsStringSync() : '';
        target.parent.createSync(recursive: true);
        target.writeAsStringSync(SourceEdit.applySequence(before, edit.edits));
      }
      await (await installedRunner())(package.path, true);
      await diagnostic(false);
      expect(await regeneration().compute(), isEmpty);
      expect(file('hostgen/keep.txt').readAsStringSync(), 'user file\n');
    },
  );

  for (final failure in [
    'unsaved input',
    'missing Python',
    'invalid stub',
    'failed generation',
    'failed check',
    'changed input',
    'changed during edits',
  ]) {
    test('$failure returns only the sibling fix without a request error', () async {
      final overlay = OverlayResourceProvider(physical);
      final collection = AnalysisContextCollection(
        includedPaths: [package.path],
        resourceProvider: overlay,
      );
      addTearDown(collection.dispose);
      final session = collection
          .contextFor(file('lib/sample.dart').path)
          .currentSession;
      final library = await session.getResolvedLibrary(
        file('lib/sample.dart').path,
      ) as ResolvedLibraryResult;
      final unit = library.units.first;
      final workspace = _Workspace(session, overlay);
      final log = _Log();
      final real = await installedRunner();
      if (failure == 'unsaved input') {
        overlay.setOverlay(
          file('sample.pyi').path,
          content: 'def unsaved() -> str: ...\n',
          modificationStamp: 1,
        );
      }
      if (failure == 'invalid stub') write('sample.pyi', 'def broken(\n');
      Future<void> run(String mirror, bool check) async {
        if (failure == 'failed generation' ||
            failure == 'failed check' && check) {
          throw RegenerationFailure(failure);
        }
        if (failure == 'missing Python') {
          await runHostgen(
            Platform.resolvedExecutable,
            [
              '--packages=${File('.dart_tool/package_config.json').absolute.path}',
              File('../bin/hostgen.dart').absolute.path,
            ],
            mirror,
            environment: {'HOSTGEN_PYTHON': '${package.path}/missing-python'},
          );
          return;
        }
        await real(mirror, check);
        if (check && failure == 'changed input') {
          write('sample.pyi', 'def changed() -> str: ...\n');
        }
        if (check && failure == 'changed during edits') {
          workspace.onRead = () =>
              write('sample.pyi', 'def changed() -> str: ...\n');
        }
      }

      final code = MontyBindings.stale;
      final previous = registeredFixGenerators.lintProducers[code];
      addTearDown(() {
        if (previous == null) {
          registeredFixGenerators.lintProducers.remove(code);
        } else {
          registeredFixGenerators.lintProducers[code] = previous;
        }
      });
      registeredFixGenerators.lintProducers[code] = [
        ({required context}) =>
            RegenerateBindings(context: context, runner: run),
        _SiblingFix.new,
      ];
      final fixes = await FixProcessor(
        DartFixContext(
          instrumentationService: log,
          workspace: workspace,
          libraryResult: library,
          unitResult: unit,
          error: Diagnostic.tmp(
            source: unit.libraryFragment.source,
            offset: 0,
            length: 0,
            diagnosticCode: code,
            arguments: ['sample.pyi'],
          ),
        ),
      ).compute();
      expect(fixes.map((fix) => fix.kind.id), ['test.sibling']);
      expect(log.messages, hasLength(1));
      expect(log.messages.single, isNotEmpty);
      if (failure == 'missing Python') {
        expect(log.messages.single, contains('HOSTGEN_PYTHON'));
      }
      expect(file('hostgen.manifest.json').existsSync(), isFalse);
    });
  }

  test('stale output replacement preserves unrelated files', () async {
    await apply(await regeneration().compute());
    write('sample.pyi', 'def renamed() -> str: ...\n');
    write('lib/sample.g.dart', '// stale\n');
    final edits = await regeneration().compute();
    expect(
      edits.any(
        (e) => e.path == 'lib/sample.g.dart' && e.before == '// stale\n',
      ),
      isTrue,
    );
    await apply(edits);
    await (await installedRunner())(package.path, true);
  });

  test('generation failure leaves all package files untouched', () async {
    write('sample.pyi', 'def broken(\n');
    await expectLater(
      regeneration().compute(),
      throwsA(isA<RegenerationFailure>()),
    );
    expect(file('lib/sample.g.dart').existsSync(), isFalse);
    expect(file('hostgen.manifest.json').existsSync(), isFalse);
    expect(file('sample.pyi').readAsStringSync(), 'def broken(\n');
  });

  test('failed check discards successful generation', () async {
    final real = await installedRunner();
    await expectLater(
      regeneration(
        runner: (mirror, check) async {
          if (check) throw RegenerationFailure('check failed');
          await real(mirror, check);
        },
      ).compute(),
      throwsA(isA<RegenerationFailure>()),
    );
    expect(file('hostgen.manifest.json').existsSync(), isFalse);
  });

  for (final mutation in ['input', 'owner', 'output', 'tool']) {
    test('$mutation race discards generated results', () async {
      final real = await installedRunner();
      await expectLater(
        regeneration(
          runner: (mirror, check) async {
            await real(mirror, check);
            if (check) {
              switch (mutation) {
                case 'input':
                  write('sample.pyi', 'def changed() -> str: ...\n');
                case 'owner':
                  write('lib/new.dart', 'library;\n');
                case 'output':
                  write('lib/sample.g.dart', '// concurrent edit\n');
                case 'tool':
                  assets['@monty_analysis/emit.py'] = () => '# changed';
              }
            }
          },
        ).compute(),
        throwsA(isA<RegenerationFailure>()),
      );
      expect(file('hostgen.manifest.json').existsSync(), isFalse);
    });
  }

  test('unsaved inputs refuse subprocess work', () async {
    final overlay = OverlayResourceProvider(physical);
    overlay.setOverlay(
      file('sample.pyi').path,
      content: 'def unsaved() -> str: ...\n',
      modificationStamp: 1,
    );
    var called = false;
    final fix = Regeneration(
      package.path,
      overlay,
      assets,
      runner: (_, _) async {
        called = true;
      },
    );
    await expectLater(fix.compute(), throwsA(isA<RegenerationFailure>()));
    expect(called, isFalse);
  });

  test('results expose a saved-content guard after computation', () async {
    final fix = regeneration();
    await fix.compute();
    write('sample.pyi', 'def changed() -> str: ...\n');
    expect(fix.validate, throwsA(isA<RegenerationFailure>()));
  });

  test(
    'missing Python reports the configuration remedy and offers no edits',
    () async {
      final config = File('.dart_tool/package_config.json').absolute.path;
      final entry = File('../bin/hostgen.dart').absolute.path;
      final fix = regeneration(
        runner: (mirror, check) => runHostgen(
          Platform.resolvedExecutable,
          ['--packages=$config', entry, if (check) '--check'],
          mirror,
          environment: {'HOSTGEN_PYTHON': '${package.path}/missing-python'},
        ),
      );
      await expectLater(
        fix.compute(),
        throwsA(
          isA<RegenerationFailure>().having(
            (e) => e.message,
            'remedy',
            contains('HOSTGEN_PYTHON'),
          ),
        ),
      );
      expect(file('hostgen.manifest.json').existsSync(), isFalse);
    },
  );

  test('symlinked package inputs refuse subprocess work', () async {
    Link(file('linked.pyi').path).createSync(file('sample.pyi').path);
    write(
      'pubspec.yaml',
      file('pubspec.yaml')
          .readAsStringSync()
          .replaceFirst('stubs: sample.pyi', 'stubs: linked.pyi'),
    );
    var called = false;
    await expectLater(
      regeneration(
        runner: (_, _) async {
          called = true;
        },
      ).compute(),
      throwsA(isA<RegenerationFailure>()),
    );
    expect(called, isFalse);
  });

  test('failed mirrors are removed', () async {
    String? temporary;
    await expectLater(
      regeneration(
        runner: (mirror, _) async {
          temporary = mirror;
          throw RegenerationFailure('generation failed');
        },
      ).compute(),
      throwsA(isA<RegenerationFailure>()),
    );
    expect(Directory(temporary!).existsSync(), isFalse);
    expect(file('hostgen.manifest.json').existsSync(), isFalse);
  });

  test('escaping output paths fail before subprocess work', () async {
    write(
      'pubspec.yaml',
      file('pubspec.yaml')
          .readAsStringSync()
          .replaceFirst('lib/sample.dart', '../escape.dart'),
    );
    var called = false;
    await expectLater(
      regeneration(
        runner: (_, _) async {
          called = true;
        },
      ).compute(),
      throwsA(isA<RegenerationFailure>()),
    );
    expect(called, isFalse);
  });
}

class _Workspace implements ChangeWorkspace {
  _Workspace(this.session, this.provider);
  final AnalysisSession session;
  final ResourceProvider provider;
  void Function()? onRead;
  @override
  ResourceProvider get resourceProvider {
    final callback = onRead;
    onRead = null;
    callback?.call();
    return provider;
  }

  @override
  bool containsFile(String path) => true;
  @override
  AnalysisSession getSession(String path) => session;
}

class _Log extends NoopInstrumentationService {
  final messages = <String>[];
  @override
  void logInfo(String message, [dynamic exception]) => messages.add(message);
}

class _SiblingFix extends ResolvedCorrectionProducer {
  _SiblingFix({required super.context});
  @override
  CorrectionApplicability get applicability =>
      CorrectionApplicability.singleLocation;
  @override
  FixKind get fixKind => const FixKind('test.sibling', 1, 'Sibling fix');
  @override
  Future<void> compute(ChangeBuilder builder) => builder.addGenericFileEdit(
    file,
    (edit) => edit.addSimpleInsertion(0, '// sibling\n'),
  );
}
