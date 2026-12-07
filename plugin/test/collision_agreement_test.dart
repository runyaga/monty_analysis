// dart format width=120
import 'dart:io';
import 'dart:convert';

import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:dart_monty/dart_monty.dart';
import 'package:monty_analysis_plugin/src/binding_collision.dart';
import 'package:test/test.dart';

const uuid = '00000000-0000-4000-8000-000000000001';

class Codec implements HostCodec<Object, int> {
  @override
  int encode(Object value) => 1;
  @override
  Object decode(int payload) => Object();
}

HostType<Object> nominal(String name) =>
    HostTypes.nominal(name, payload: HostTypes.intValue, codec: Codec(), codecId: 'box', codecVersion: 1);
ClassType<Object> box([String? id]) => ClassType(HostClass.declared('Box', type: nominal('Box')), id: id);
HostMember<Object> field(String name) => HostMember.field<Object, int>(name, HostTypes.intValue, (_) => 1);
ExternalFunction function(String name) => HostSignature.empty().returns(HostTypes.intValue).bindSync(name, (_, _) => 1);
String fn(String name) => 'm.HostSignature.empty().returns(m.HostTypes.intValue).bindSync("$name", (_, _) => 1)';
String mod(String name, [String fields = '']) => 'm.ExternalModule.declared("$name"$fields)';
const typeSource =
    'm.HostTypes.nominal<Object, int>("Box", payload: m.HostTypes.intValue, codec: Codec(), codecId: "box", codecVersion: 1)';
String cls([String fields = '']) => 'm.HostClass<Object>.declared("Box", type: type$fields)';
String view([String fields = '']) => 'm.ClassType(${cls()}$fields)';
String attr(String name) => 'm.HostAttribute.value("$name", m.HostTypes.intValue, 1)';
String member(String name) => 'm.HostMember.field<Object, int>("$name", m.HostTypes.intValue, (_) => 1)';

typedef Case = ({String source, HostBindings Function() runtime, String? path});
Case c(String source, HostBindings Function() runtime, String? path) => (source: source, runtime: runtime, path: path);
final cases = <Case>[
  for (final same in [true, false])
    c(
      'functions: [${fn('f')}, ${fn(same ? 'f' : 'g')}]',
      () => HostBindings(functions: [function('f'), function(same ? 'f' : 'g')]),
      same ? 'f' : null,
    ),
  c(
    'modules: [${mod('tools')}, ${mod('tools')}]',
    () => HostBindings(modules: [ExternalModule.declared('tools'), ExternalModule.declared('tools')]),
    'tools',
  ),
  c(
    'modules: [${mod('tools', ', modules: [${mod('tools.sub')}]')}, ${mod('tools.sub')}]',
    () => HostBindings(
      modules: [
        ExternalModule.declared('tools', modules: [ExternalModule.declared('tools.sub')]),
        ExternalModule.declared('tools.sub'),
      ],
    ),
    'tools.sub',
  ),
  c(
    'modules: [${mod('tools', ', functions: [${fn('f')}, ${fn('f')}]')}]',
    () => HostBindings(
      modules: [
        ExternalModule.declared('tools', functions: [function('f'), function('f')]),
      ],
    ),
    'tools.f',
  ),
  c(
    'modules: [${mod('tools', ', functions: [${fn('f')}], attributes: [${attr('f')}]')}]',
    () => HostBindings(
      modules: [
        ExternalModule.declared(
          'tools',
          functions: [function('f')],
          attributes: [HostAttribute.value('f', HostTypes.intValue, 1)],
        ),
      ],
    ),
    'tools.f',
  ),
  c(
    'modules: [${mod('tools', ', functions: [${fn('f')}], reexports: {"f": "other.f"}')}]',
    () => HostBindings(
      modules: [
        ExternalModule.declared('tools', functions: [function('f')], reexports: {'f': 'other.f'}),
      ],
    ),
    'tools.f',
  ),
  c(
    'functions: [${fn('tools')}], modules: [${mod('tools')}]',
    () => HostBindings(functions: [function('tools')], modules: [ExternalModule.declared('tools')]),
    'tools',
  ),
  c('classes: [${view()}, ${view()}]', () => HostBindings(classes: [box(), box()]), 'Box'),
  c(
    'classes: [${view()}], functions: [${fn('Box')}]',
    () => HostBindings(classes: [box()], functions: [function('Box')]),
    'Box',
  ),
  for (final kind in ['field', 'attribute', 'bindMethod', 'bindClassMethod', 'bindStaticMethod'])
    c(
      'classes: [m.ClassType(${cls(', members: [${member('x')}${kind == 'attribute' ? '' : ', ${kind == 'field' ? member('x') : 'm.HostSignature.empty().returns(m.HostTypes.intValue).$kind("x", type, (${kind == 'bindStaticMethod' ? '_, _' : '_, _, _'}) => 1)'}'}]${kind == 'attribute' ? ', attributes: [${attr('x')}]' : ''}')})]',
      () {
        final type = nominal('Box');
        final signature = HostSignature.empty().returns(HostTypes.intValue);
        final other = switch (kind) {
          'bindMethod' => signature.bindMethod('x', type, (_, _, _) => 1),
          'bindClassMethod' => signature.bindClassMethod('x', type, (_, _, _) => 1),
          'bindStaticMethod' => signature.bindStaticMethod('x', type, (_, _) => 1),
          _ => field('x'),
        };
        return HostBindings(
          classes: [
            ClassType(
              HostClass.declared(
                'Box',
                type: type,
                members: [field('x'), if (kind != 'attribute') other],
                attributes: [if (kind == 'attribute') HostAttribute.value('x', HostTypes.intValue, 1)],
              ),
            ),
          ],
        );
      },
      'Box.x',
    ),
  c(
    'receivers: [m.ClassInstance(Object(), classType: ${view(', id: "$uuid"')}), m.ClassInstance(Object(), classType: ${view(', id: "$uuid"')})]',
    () => HostBindings(receivers: [for (var i = 0; i < 2; i++) ClassInstance(Object(), classType: box(uuid))]),
    'Box',
  ),
  c(
    'receivers: [m.ClassInstance(Object(), classType: box, id: "$uuid"), m.ClassInstance(Object(), classType: box, id: "$uuid")]',
    () {
      final wrapper = box();
      return HostBindings(
        receivers: [for (var i = 0; i < 2; i++) ClassInstance(Object(), classType: wrapper, id: uuid)],
      );
    },
    'Box',
  ),
  c('receivers: [receiver, receiver]', () {
    final wrapper = box();
    final receiver = ClassInstance(Object(), classType: wrapper);
    return HostBindings(receivers: [receiver, receiver]);
  }, null),
  c('receivers: [m.ClassInstance(Object(), classType: m.ClassType(declaration)), m.ClassInstance(Object(), classType: m.ClassType(declaration))]', () {
    final declaration = HostClass.declared('Box', type: nominal('Box'));
    return HostBindings(
      receivers: [for (var i = 0; i < 2; i++) ClassInstance(Object(), classType: ClassType(declaration))],
    );
  }, null),
  for (final target in ['tools', 'tools.sub', 'tools.f', 'Box'])
    c(
      'classes: [box], modules: [${mod('tools', ', functions: [${fn('f')}], modules: [${mod('tools.sub')}]')}], moduleFactories: {"$target": () => throw "never execute"}',
      () => HostBindings(
        classes: [box()],
        modules: [
          ExternalModule.declared('tools', functions: [function('f')], modules: [ExternalModule.declared('tools.sub')]),
        ],
        moduleFactories: {target: () => throw 'never execute'},
      ),
      target,
    ),
  c(
    'functions: [${fn('f')}], modules: [${mod('tools', ', functions: [${fn('f')}]')}, ${mod('other', ', functions: [${fn('f')}]')}], moduleFactories: {"another": () => throw "never execute"}',
    () => HostBindings(
      functions: [function('f')],
      modules: [
        ExternalModule.declared('tools', functions: [function('f')]),
        ExternalModule.declared('other', functions: [function('f')]),
      ],
      moduleFactories: {'another': () => throw 'never execute'},
    ),
    null,
  ),
  c('moduleFactories: {"tools": () => throw "never execute", "tools": () => throw "never execute"}', () {
    final factories = <String, ExternalModule Function()>{};
    factories['tools'] = () => throw 'never execute';
    factories['tools'] = () => throw 'never execute';
    return HostBindings(moduleFactories: factories);
  }, null),
];

class CollisionFixture extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = MontyBindingCollision();
    final package = newPackage('dart_monty');
    final root = Directory('${Platform.environment['DART_MONTY2_PATH'] ?? '../../dart_monty2'}/packages/dart_monty');
    for (final file in Directory('${root.path}/lib').listSync(recursive: true).whereType<File>()) {
      if (file.path.endsWith('.dart'))
        package.addFile(file.path.substring(root.path.length + 1), file.readAsStringSync());
    }
    super.setUp();
  }

  Future<void> check(String body, String? path, {bool malformed = false, List<String>? spans}) async {
    final source =
        '''
import 'package:dart_monty/dart_monty.dart' as m;
import 'package:dart_monty/src/core/monty.dart' as m;
import 'package:dart_monty/src/core/proto_session.dart' as m;
class Codec implements m.HostCodec<Object, int> {
  int encode(Object value) => 1;
  Object decode(int payload) => Object();
}
void check(m.Monty pool) {
  final type = $typeSource;
  final declaration = ${cls()};
  final box = ${view()};
  final receiver = m.ClassInstance(Object(), classType: box);
  dynamic unknown() => throw 'never execute';
  $body
}
''';
    newFile(testFile.path, source);
    contextFor(testFile.path).changeFile(testFile.path);
    await contextFor(testFile.path).applyPendingFileChanges();
    final result = await resolveFile(testFile.path);
    if (!malformed) expect(result.diagnostics.where((d) => d.diagnosticCode.severity.name == 'ERROR'), isEmpty);
    final reports = result.diagnostics
        .where((d) => d.diagnosticCode.lowerCaseName.endsWith('monty_binding_collision'))
        .toList();
    expect(reports, hasLength(path == null ? 0 : 1), reason: body);
    if (path == null) return;
    final report = reports.single;
    expect(report.message, 'Duplicate host declaration: $path.');
    expect(report.diagnosticCode.severity.name, 'WARNING');
    final first = report.contextMessages.single;
    expect(first.messageText(includeUrl: false), 'First declaration of $path.');
    expect(first.filePath, testFile.path);
    expect(first.offset, lessThan(report.offset));
    expect(source.substring(first.offset, first.offset + first.length), isNotEmpty);
    expect(source.substring(report.offset, report.offset + report.length), isNotEmpty);
    if (spans != null) {
      expect(source.substring(first.offset, first.offset + first.length), spans.first);
      expect(source.substring(report.offset, report.offset + report.length), spans.last);
    }
  }
}

void main() {
  late CollisionFixture fixture;
  setUp(() => fixture = CollisionFixture()..setUp());
  tearDown(() => fixture.tearDown());
  test('async binding shares the synchronous namespace', () async {
    await fixture.check(
      'm.HostBindings(functions: [${fn('fetch')}, '
          'm.HostSignature.empty().returns(m.HostTypes.intValue).bindAsync("fetch", (_, _) async => 1)]);',
      'fetch',
    );
  });
  for (final (index, record) in cases.indexed) {
    test('runtime agreement $index ${record.path}', () async {
      String? path;
      try {
        record.runtime();
      } on DuplicateHostDeclaration catch (error) {
        path = error.path;
        expect(error.reason, 'Multiple registrations claim a namespace slot');
      }
      expect(path, record.path);
      await fixture.check('m.HostBindings(${record.source});', path);
    });
  }
  test('manual stub joins match checkout conflicts', () async {
    final pool = await Monty.start();
    try {
      for (final (stub, bindingSource, makeBindings, expected) in <(String, String, HostBindings Function(), String?)>[
        (
          'def fetch(): ...',
          'functions: [${fn('fetch')}]',
          () => HostBindings(functions: [function('fetch')]),
          'fetch',
        ),
        ('def helper(): ...', 'functions: [${fn('fetch')}]', () => HostBindings(functions: [function('fetch')]), null),
        ('class Box: pass', 'classes: [box]', () => HostBindings(classes: [box()]), 'Box'),
        ('class Other: pass', 'classes: [box]', () => HostBindings(classes: [box()]), null),
        (
          'import tools',
          'modules: [${mod('tools')}]',
          () => HostBindings(modules: [ExternalModule.declared('tools')]),
          'tools',
        ),
        (
          'class tools: fetch: int',
          'modules: [${mod('tools', ', functions: [${fn('fetch')}]')}]',
          () => HostBindings(
            modules: [
              ExternalModule.declared('tools', functions: [function('fetch')]),
            ],
          ),
          'tools',
        ),
      ]) {
        String? actual;
        try {
          final session = await pool.checkout(hostBindings: makeBindings(), typeCheckStubs: stub);
          await session.close();
        } on HostStubCollision catch (error) {
          actual = error.path;
          expect(error.sourceLocations, contains('host:declared/$actual:1:1'));
          expect(error.sourceLocations.first, startsWith('host:manual:1:'));
        }
        expect(actual, expected, reason: stub);
        await fixture.check(
          'pool.checkout(hostBindings: m.HostBindings($bindingSource), typeCheckStubs: ${jsonEncode(stub)});',
          actual,
        );
      }
      for (final nested in [false, true]) {
        for (final name in ['fetch', 'helper']) {
          final path = nested ? 'tools.sub' : 'tools';
          final stub = 'def $name(): ...';
          final declared = nested
              ? ExternalModule.declared(
                  'tools',
                  modules: [
                    ExternalModule.declared(path, functions: [function('fetch')]),
                  ],
                )
              : ExternalModule.declared(path, functions: [function('fetch')]);
          final raw = ExternalModule({}, stubs: stub);
          final module = nested ? ExternalModule({'sub': raw}) : raw;
          String? actual;
          try {
            final session = await pool.checkout(
              hostBindings: HostBindings(modules: [declared]),
              externalModules: {'tools': ModuleRegistration.module(module)},
            );
            await session.close();
          } on HostStubCollision catch (error) {
            actual = error.path;
            expect(error.sourceLocations.first, 'host:manual/$path.pyi:1:5');
          } on DuplicateHostDeclaration catch (error) {
            expect(name, 'helper');
            expect(error.path, 'tools');
          }
          expect(actual, name == 'fetch' ? '$path.fetch' : null);
          final declaration = nested
              ? mod('tools', ', modules: [${mod(path, ', functions: [${fn('fetch')}]')}]')
              : mod(path, ', functions: [${fn('fetch')}]');
          final rawSource = 'm.ExternalModule({}, stubs: ${jsonEncode(stub)})';
          await fixture.check(
            'pool.checkout(hostBindings: m.HostBindings(modules: [$declaration]), '
            'externalModules: {"tools": m.ModuleRegistration.module(${nested ? 'm.ExternalModule({"sub": $rawSource})' : rawSource})});',
            actual,
          );
        }
      }
      final receiverSession = await pool.checkout(
        hostBindings: HostBindings(receivers: [ClassInstance(Object(), classType: box())]),
        typeCheckStubs: 'from tools import *',
      );
      await receiverSession.close();
      await expectLater(
        pool.checkout(
          hostBindings: HostBindings(moduleFactories: {'tools': () => ExternalModule.declared('tools')}),
          typeCheckStubs: 'from tools import *',
        ),
        throwsFormatException,
      );
      for (var i = 0; i < 2; i++) {
        final session = await pool.checkout(
          hostBindings: HostBindings(functions: [function('fetch')]),
          typeCheckStubs: 'def helper(): ...',
        );
        await session.close();
      }
    } finally {
      await pool.close();
    }
  });
  test('stub association preserves checkout boundaries', () async {
    final bound = 'm.HostBindings(functions: [${fn('fetch')}])';
    for (final body in [
      'pool.checkout(hostBindings: $bound); pool.checkout(typeCheckStubs: "def fetch(): ...");',
      'pool.checkout(hostBindings: $bound, typeCheckStubs: "def helper(): ..."); '
          'pool.checkout(hostBindings: $bound, typeCheckStubs: "def helper(): ...");',
      'pool.checkout(hostBindings: $bound, typeCheckStubs: unknown());',
      'pool.checkout(hostBindings: unknown(), typeCheckStubs: "def fetch(): ...");',
      'pool.checkout(hostBindings: $bound, typeCheckStubs: "def fetch(): ...\\nfrom tools import *");',
      'pool.checkout(hostBindings: $bound, externalModules: {"fetch": m.ModuleRegistration.module(m.ExternalModule({}, stubs: "def fetch(): ..."))});',
      'pool.checkout(hostBindings: $bound, externalModules: {"tools": m.ModuleRegistration.module(m.ExternalModule({}, stubs: "def fetch(): ...")), ...unknown()});',
    ]) {
      await fixture.check(body, null);
    }
    for (final body in [
      'pool.withSession((s) {}, hostBindings: $bound, typeCheckStubs: "def fetch(): ...");',
      'final config = m.SessionConfig(hostBindings: $bound, typeCheckStubs: "def fetch(): ..."); pool.checkoutWith(config);',
      'pool.withSessionWith((s) {}, m.SessionConfig(hostBindings: $bound, typeCheckStubs: "def fetch(): ..."));',
      'final stub = "def fetch(): ..."; pool.checkout(hostBindings: m.HostBindings(functions: [${fn('helper')}]), typeCheckStubs: stub); '
          'pool.checkout(hostBindings: $bound, typeCheckStubs: stub);',
      'pool.withSession((s) { pool.checkout(hostBindings: $bound, typeCheckStubs: "def fetch(): ..."); });',
      'pool.checkoutWith(m.SessionConfig()); pool.checkout(hostBindings: $bound, typeCheckStubs: "def fetch(): ...");',
      'pool.checkout(hostBindings: $bound, typeCheckStubs: "def fetch(): ...");',
    ]) {
      await fixture.check(body, 'fetch');
    }
    await fixture.check(
      'pool.checkout(hostBindings: $bound, typeCheckStubs: "def fetch(): ...");',
      'fetch',
      spans: [fn('fetch'), 'fetch'],
    );
    await fixture.check('pool.checkout(hostBindings: $bound, typeCheckStubs: );', null, malformed: true);
  });
  test('separate bindings agree', () async {
    for (var i = 0; i < 2; i++) {
      HostBindings(functions: [function('f')]);
    }
    await fixture.check('m.HostBindings(functions: [${fn('f')}]); m.HostBindings(functions: [${fn('f')}]);', null);
  });
  for (final body in [
    'm.HostBindings(functions: [${fn('f')}, ...unknown()]);',
    'm.HostBindings(moduleFactories: unknown());',
    'm.HostBindings(modules: [${mod('tools', ', reexports: unknown()')}]);',
    'final functions = [${fn('f')}, ${fn('f')}]; m.HostBindings(functions: functions);',
    'm.HostBindings(functions: [${fn('f')}, ${fn('f')}])..toString();',
    'm.HostBindings()..toString()..functions;',
    'm.HostBindings(functions: [unknown(), unknown()]);',
  ]) {
    test('abstention $body', () => fixture.check(body, null));
  }
  for (final body in [
    'm.HostBindings(functions: [${fn('f')}, ...unknown(), ${fn('f')}]);',
    'final f = ${fn('f')}; final alias = f; m.HostBindings(functions: [f, alias]);',
    'm.HostBindings(moduleFactories: {"f": () => throw "never execute", ...unknown()}, functions: [${fn('f')}]);',
    'unknown()..call(m.HostBindings(functions: [${fn('f')}, ${fn('f')}]));',
  ]) {
    test('partial proof $body', () => fixture.check(body, 'f'));
  }
  test(
    'source spans',
    () =>
        fixture.check('final f = ${fn('f')}; final g = f; m.HostBindings(functions: [f, g]);', 'f', spans: ['f', 'g']),
  );
  test(
    'malformed code abstains',
    () => fixture.check(
      'm.HostBindings(functions: [m.HostSignature.empty().bindSync(), unknown()]);',
      null,
      malformed: true,
    ),
  );
}
