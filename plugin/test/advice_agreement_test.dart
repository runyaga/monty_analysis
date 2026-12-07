// dart format width=120
import 'dart:io';

import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:dart_monty/dart_monty.dart';
import 'package:monty_analysis_plugin/src/unproven_binding.dart';
import 'package:test/test.dart';

class Codec implements HostCodec<Object, int> {
  Codec(this.fail);
  final bool fail;
  int decodes = 0;
  @override
  int encode(Object value) => fail ? throw StateError('encode') : 1;
  @override
  Object decode(int payload) {
    decodes++;
    return fail ? throw StateError('decode') : Object();
  }
}

class AdviceFixture extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = MontyUnprovenBinding();
    final package = newPackage('dart_monty');
    final root = Directory('${Platform.environment['DART_MONTY2_PATH'] ?? '../../dart_monty2'}/packages/dart_monty');
    for (final file in Directory('${root.path}/lib').listSync(recursive: true).whereType<File>()) {
      if (file.path.endsWith('.dart')) {
        package.addFile(file.path.substring(root.path.length + 1), file.readAsStringSync());
      }
    }
    super.setUp();
  }

  Future<void> check(String body, List<String> messages, {bool malformed = false, bool generated = false}) async {
    final path = generated ? '$testPackageLibPath/output.g.dart' : testFile.path;
    newFile(path, '''
import 'package:dart_monty/dart_monty.dart' as m;
class Codec implements m.HostCodec<Object, int> {
  Codec(bool fail);
  int encode(Object value) => throw 'never execute';
  Object decode(int payload) => throw 'never execute';
}
void main() {
  dynamic unknown() => throw 'never execute';
  $body
}
''');
    contextFor(path).changeFile(path);
    await contextFor(path).applyPendingFileChanges();
    final result = await resolveFile(path);
    if (!malformed) expect(result.diagnostics.where((d) => d.diagnosticCode.severity.name == 'ERROR'), isEmpty);
    final reports = result.diagnostics.where((d) => d.diagnosticCode.lowerCaseName.contains('monty_')).toList();
    expect(reports.map((d) => d.message), messages, reason: body);
    for (final report in reports) {
      expect(report.diagnosticCode.severity.name, 'INFO');
      expect(report.length, greaterThan(0));
    }
  }
}

String bind(String type, {String parameter = '', String name = 'f'}) =>
    'm.HostSignature.${parameter.isEmpty ? 'empty()' : 'parameter($parameter)'}'
    '.returns($type).bindSync("$name", (_, value) => throw "never execute")';
String param(String type, [String marker = '']) =>
    'm.HostParameter.keywordOnly("x", $type${marker.isEmpty ? '' : ', defaultValue: $marker'})';
const intType = 'm.HostTypes.intValue';
String nominal(bool fail) =>
    'm.HostTypes.nominal<Object, int>("Box", payload: $intType, codec: Codec($fail), codecId: "box", codecVersion: 1)';

void main() {
  late AdviceFixture fixture;
  setUp(() => fixture = AdviceFixture()..setUp());
  tearDown(() => fixture.tearDown());
  test('async binding reports unproven result descriptors', () async {
    await fixture.check(
      'm.HostSignature.empty().returns(m.HostTypes.any).bindAsync("f", (_, _) async => throw "never execute");',
      ["Unproven binding 'f': result (Any)."],
    );
  });
  test('async callback is proven without a receiver descriptor', () async {
    await fixture.check(
      'm.HostBindings(functions: [m.HostSignature.empty().returns($intType)'
      '.bindAsync("f", (_, _) async => 1)]);',
      [],
    );
  });
  for (final (type, value) in [
    (intType, '1'),
    ('m.HostTypes.string', '"ok"'),
    ('m.HostTypes.list($intType)', 'const <int>[1]'),
    ('m.HostTypes.set($intType)', 'const <int>{1}'),
    ('m.HostTypes.map(m.HostTypes.string, $intType)', 'const <String, int>{"a": 1}'),
  ]) {
    test(
      'safe constant $value',
      () => fixture.check('${bind(intType, parameter: param(type, 'm.HostDefault.value($value)'))};', []),
    );
  }
  test('recipe advice names field and callable once', () async {
    final marker = 'm.HostDefault<int>.recipe(id: "x", version: 1, create: () => throw "never execute")';
    await fixture.check('${bind(intType, parameter: param(intType, marker))};', ["Unproven binding 'f': x.default."]);
  });
  for (final fail in [false, true]) {
    test('codec advice ignores laws $fail', () async {
      await fixture.check('${bind('m.HostTypes.list(${nominal(fail)})')};', [
        "Unproven binding 'f': result.items.codec.",
      ]);
    });
  }
  test('Any retains nested paths and shares boundary', () async {
    await fixture.check(
      '${bind('m.HostTypes.map(m.HostTypes.any, m.HostTypes.list(m.HostTypes.any))', parameter: param('m.HostTypes.any'))};',
      ["Unproven binding 'f': result.keys (distinctness), result.keys (Any), result.values.items (Any), x (Any)."],
    );
  });
  for (final type in [
    'm.HostTypes.set(m.HostTypes.floatValue)',
    'm.HostTypes.set(m.HostTypes.union([$intType, m.HostTypes.floatValue]))',
    'm.HostTypes.map(m.HostTypes.union([m.HostTypes.boolean, $intType]), $intType)',
  ]) {
    test('collection collision has missing distinctness proof $type', () async {
      await fixture.check('${bind(type)};', [
        "Unproven binding 'f': result.${type.contains('.set(') ? 'items' : 'keys'} (distinctness).",
      ]);
    });
  }
  for (final body in [
    '${bind('unknown()')};',
    '${bind(intType, parameter: param(intType, 'unknown()'))};',
    '${bind(intType, parameter: param(intType, 'm.HostDefault<int>.value(unknown())'))};',
    'm.ExternalFunction("f", (_, _) => throw "never execute");',
    'unknown()..call(${bind(intType)});',
  ]) {
    test('opaque abstention $body', () => fixture.check(body, []));
  }
  test(
    'unknown sibling keeps nested Any',
    () => fixture.check('${bind('m.HostTypes.tuple([unknown(), m.HostTypes.any])')};', [
      "Unproven binding 'f': result[1] (Any).",
    ]),
  );
  test(
    'dynamic registration',
    () => fixture.check('m.HostBindings(functions: unknown());', [
      "Unproven binding '<bindings>': functions (dynamic registration).",
    ]),
  );
  test(
    'raw registration requires explicit scope',
    () => fixture.check(
      'final raw = m.ExternalFunction("f", (_, _) => throw "never execute"); m.HostBindings(functions: [raw]);',
      ["Unproven binding 'f': raw ExternalFunction registration."],
    ),
  );
  test(
    'independent binding scopes do not compare names',
    () => fixture.check(
      'm.HostBindings(functions: [${bind(intType)}]); m.ExternalFunction("f", (_, _) => throw "never execute");',
      [],
    ),
  );
  test('normal suppression', () => fixture.check('// ignore: monty_unproven_binding\n${bind('m.HostTypes.any')};', []));
  test(
    'raw suppression',
    () => fixture.check(
      '// ignore: monty_raw_registration\nm.HostBindings(functions: [m.ExternalFunction("f", (_, _) => throw "never execute")]);',
      [],
    ),
  );
  test(
    'nested cascade argument retains advice',
    () => fixture.check('<Object>[]..add(${bind('m.HostTypes.any')});', ["Unproven binding 'f': result (Any)."]),
  );
  test(
    'standalone shape groups parameter and result',
    () => fixture.check('m.HostCallableShape(parameters: [${param('m.HostTypes.any')}], result: m.HostTypes.any);', [
      "Unproven binding '<shape>': result (Any), x (Any).",
    ]),
  );
  test(
    'dynamic callback advice',
    () => fixture.check('m.HostSignature.empty().returns($intType).bindSync("f", unknown());', [
      "Unproven binding 'f': callback (dynamic).",
    ]),
  );
  test(
    'dynamic list element advice',
    () => fixture.check('m.HostBindings(functions: [unknown()]);', [
      "Unproven binding '<bindings>': functions (dynamic registration).",
    ]),
  );
  test(
    'nested callable keeps its field path',
    () => fixture.check(
      '${bind('m.HostTypes.callable(m.HostCallableShape(parameters: [], result: m.HostTypes.any))')};',
      ["Unproven binding 'f': result.callable.result (Any)."],
    ),
  );
  test(
    'constant spread has known members',
    () => fixture.check('m.HostBindings(functions: const [...<m.ExternalFunction>[]]);', []),
  );
  test(
    'explicit null bindings select none',
    () => fixture.check('void g(m.Monty pool) { pool.checkout(hostBindings: null); }', []),
  );
  test('empty factory constants are safe', () => fixture.check('m.HostBindings(moduleFactories: const {});', []));
  test('generated declarations abstain', () => fixture.check('${bind('m.HostTypes.any')};', [], generated: true));
  for (final body in [
    'm.HostSignature.empty().returns().bindSync();',
    'm.HostCallableShape(parameters: [], result: );',
  ]) {
    test('malformed code stays bounded $body', () => fixture.check(body, [], malformed: true));
  }
  for (final fail in [false, true]) {
    test('runtime codec argument and callback delivery $fail', () async {
      final pool = await Monty.start();
      try {
        final codec = Codec(fail);
        var entries = 0;
        final type = HostTypes.nominal<Object, int>(
          'int',
          payload: HostTypes.intValue,
          codec: codec,
          codecId: 'box',
          codecVersion: 1,
        );
        final function = HostSignature.parameter(HostParameter.positionalOnly('x', type))
            .returns(HostTypes.intValue)
            .bindSync('f', (_, _) {
              entries++;
              return fail ? 1 : throw StateError('callback');
            });
        final session = await pool.checkout(hostBindings: HostBindings(functions: [function]));
        try {
          expect(
            await session.feedRun('''
try:
    f({'__host_type__': 'int', '__codec_id__': 'box', '__codec_version__': 1, 'payload': ${fail ? '"bad"' : '1'}})
except ${fail ? 'TypeError' : 'Exception'}:
    result = 7
result
'''),
            const MontyInt(7),
          );
          expect(entries, fail ? 0 : 1);
          expect(codec.decodes, fail ? 0 : 1);
          expect(await session.feedRun('3 + 4'), const MontyInt(7));
        } finally {
          await session.close();
        }
      } finally {
        await pool.close();
      }
    });
  }
  test('runtime argument key collision yields TypeError and preserves the session', () async {
    final pool = await Monty.start();
    var entries = 0;
    try {
      final function = HostSignature.parameter(HostParameter.positionalOnly('x', HostTypes.set(HostTypes.floatValue)))
          .returns(HostTypes.intValue)
          .bindSync('f', (_, _) {
            entries++;
            return 1;
          });
      final session = await pool.checkout(hostBindings: HostBindings(functions: [function]));
      try {
        expect(
          await session.feedRun("""
try:
    f({9007199254740992, 9007199254740993})
except TypeError:
    result = 7
result
"""),
          const MontyInt(7),
        );
        expect(entries, 0);
        expect(await session.feedRun('3 + 4'), const MontyInt(7));
      } finally {
        await session.close();
      }
    } finally {
      await pool.close();
    }
  });
  for (final map in [false, true]) {
    test('runtime result ${map ? 'Map' : 'Set'} collision target', () async {
      final pool = await Monty.start();
      try {
        final function = map
            ? HostSignature.empty()
                  .returns(HostTypes.map(HostTypes.any, HostTypes.intValue))
                  .bindSync('f', (_, _) => <MontyValue, int>{const MontyBool(true): 1, const MontyInt(1): 2})
            : HostSignature.empty()
                  .returns(HostTypes.set(HostTypes.any))
                  .bindSync('f', (_, _) => <MontyValue>{const MontyBool(true), const MontyInt(1)});
        final session = await pool.checkout(hostBindings: HostBindings(functions: [function]));
        try {
          expect(
            await session.feedRun('''
try:
    f()
except TypeError:
    result = 7
result
'''),
            const MontyInt(7),
          );
          expect(await session.feedRun('3 + 4'), const MontyInt(7));
        } finally {
          await session.close();
        }
      } finally {
        await pool.close();
      }
    }, skip: 'Unmet target: dart_monty2 host_conversion.dart encode raises HostCallbackContractError.');
  }
}
