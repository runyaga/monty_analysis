// dart format width=120
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart' show parseString;
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:dart_monty/dart_monty.dart';
import 'package:monty_analysis_plugin/src/invalid_stub.dart';
import 'package:monty_analysis_plugin/src/stub_lexer.dart';
import 'package:monty_analysis_plugin/src/stub_grammar.dart';
import 'package:test/test.dart';

const declaration = 'm.HostSignature.empty().returns(m.HostTypes.intValue).bindSync("reserved_slot", (_, _) => 1)';
const bindings = 'm.HostBindings(functions: [$declaration])';
final corpus = <String>[
  '',
  '# comment',
  'x = 1 ? 2 # ignored ?',
  'x = 0xff + 1e5 + .5 + 1_000 + 1j',
  'x = [\n  1, # comment\n  (2, {3: 4})\n]',
  'x = (1]',
  'x = [1',
  'x = )',
  'x = 1\u0000',
  'x = 1 ! 2',
  'x = 1\u2028',
  'x = "🌍"; y = ?',
  'café: int',
  'é: int',
  'x = K',
  'x = a\u0301',
  'x = 😀',
  'x = "é😀"',
  for (final newline in ['\r', '\n', '\r\n']) ...[
    '# é?$newline\tx = 1${newline}\f  y = 2',
    'x = \\$newline  1',
    'x = "before\\${newline}after"',
    'x = "bad${newline}end"',
    'def f():${newline}\tglobal x',
    '# comment${newline}x = ?',
  ],
  for (final prefix in ['', 'r', 'u', 'b', 'br', 'rb', 'f', 'fr', 'rf', 't', 'tr', 'rt', 'R', 'BR', 'Fr', 'T'])
    'x = $prefix"a#[(é😀)"',
  for (final quote in ["'", '"', "'''", '"""']) ...[
    'x = ${quote}closed$quote',
    'x = ${quote}open',
    'x = ${quote}escaped\\${quote}tail$quote',
  ],
  'x = """multi\nline # )"""',
  'global x',
  'nonlocal x',
  'x = (y := 1)',
  'x = \\q',
  'x = 1\n     y = 2\n  z = 3',
  'x = "a" "b"',
  'x = nonsense +',
  'import tools.sub, other as alias',
  'from .tools import (helper, other as alias,)',
  'from tools import *',
  'from tools import [helper]',
  'from tools',
  'import (tools)',
  'import tools as None',
  'import',
  'def helper(): ...',
  'async def helper(): pass',
  'class Outer:\n  class Inner:\n    value: int\n  def method():\n    unsupported()',
  '@decorator(x)\nclass Box: value: int; other = 1',
  'def helper():\n  match value:\n    case _: pass',
  'def helper():\n  global value',
  'def',
  'class Box',
  'class Box() ',
  'async',
  'async if True: pass',
  'if True: x = 1; y: int',
  'if True\n  x = 1',
  'for a, *b in values: pass',
  'for a: pass',
  'with (open() as x, other() as y): pass',
  'try:\n  pass\nexcept Error as error:\n  result = 1',
  'a = b = 1',
  '(a, [b, *c]) = values',
  'a.b = 1; a[0] += 2',
  'a += 1; b **= 2',
  'a = lambda x: x',
  'type Alias[T] = list[T]',
  'type Alias =',
  'type None = int',
  'type Alias() = int',
  '* = values',
  '1 = value',
  'match value:\n  case _: pass',
  'print(value)',
  'return value',
  '"doc" b"bytes"',
];

class StubFixture extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = MontyInvalidStub();
    final package = newPackage('dart_monty');
    final root = Directory('${Platform.environment['DART_MONTY2_PATH'] ?? '../../dart_monty2'}/packages/dart_monty');
    for (final file in Directory('${root.path}/lib').listSync(recursive: true).whereType<File>()) {
      if (file.path.endsWith('.dart'))
        package.addFile(file.path.substring(root.path.length + 1), file.readAsStringSync());
    }
    super.setUp();
  }

  Future<void> check(String body, [String? span, bool malformed = false]) async {
    final source =
        '''
import 'package:dart_monty/dart_monty.dart' as m;
import 'package:dart_monty/src/core/monty.dart' as m;
import 'package:dart_monty/src/core/proto_session.dart' as m;
const sharedStub = 'x = ?';
void check(m.Monty pool, dynamic opaque) { $body }
''';
    newFile(testFile.path, source);
    contextFor(testFile.path).changeFile(testFile.path);
    await contextFor(testFile.path).applyPendingFileChanges();
    final result = await resolveFile(testFile.path);
    if (!malformed) expect(result.diagnostics.where((d) => d.diagnosticCode.severity.name == 'ERROR'), isEmpty);
    final reports = result.diagnostics
        .where((d) => d.diagnosticCode.lowerCaseName.endsWith('monty_invalid_stub'))
        .toList();
    expect(reports, hasLength(span == null ? 0 : 1), reason: body);
    if (span != null) {
      expect(source.substring(reports.single.offset, reports.single.offset + reports.single.length), span);
      expect(reports.single.diagnosticCode.severity.name, 'WARNING');
    }
  }
}

void main() {
  test('async registration enables checkout stub validation', () async {
    final fixture = StubFixture()..setUp();
    try {
      await fixture.check(
        'pool.checkout(hostBindings: m.HostBindings(functions: ['
            'm.HostSignature.empty().returns(m.HostTypes.intValue).bindAsync("f", (_, _) async => 1)]), '
            'typeCheckStubs: "x = ?");',
        '?',
      );
    } finally {
      fixture.tearDown();
    }
  });
  test('three scanners agree through supported checkout', () async {
    final python = await Process.start('python3', [
      '-c',
      r'''
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location('emit', '../lib/src/hostgen/emit.py')
emit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(emit)
class Refusal(Exception): pass
class Scanner(emit.StubScanner):
    def refuse(self, offset, reason):
        raise Refusal(len(self.source[:offset].encode('utf-16-le')) // 2, reason)
results = []
for source in json.load(sys.stdin):
    try:
        Scanner(source).scan()
        results.append(None)
    except Refusal as error:
        results.append(list(error.args))
print(json.dumps(results))
''',
    ]);
    final output = python.stdout.transform(utf8.decoder).join();
    final errors = python.stderr.transform(utf8.decoder).join();
    python.stdin.write(jsonEncode(corpus));
    await python.stdin.close();
    expect(await python.exitCode, 0, reason: await errors);
    final expected = jsonDecode(await output) as List<dynamic>;
    final pool = await Monty.start(workerLocation: Platform.environment['DART_MONTY_WORKER']);
    try {
      final reserved = HostSignature.empty().returns(HostTypes.intValue).bindSync('reserved_slot', (_, _) => 1);
      for (final (index, source) in corpus.indexed) {
        for (final module in [false, true]) {
          StubRefusal? runtime;
          try {
            final session = await pool.checkout(
              hostBindings: HostBindings(functions: [reserved]),
              typeCheckStubs: module ? null : source,
              externalModules: module ? {'tools': ModuleRegistration.module(ExternalModule({}, stubs: source))} : null,
            );
            await session.close();
          } on FormatException catch (error) {
            runtime = (offset: error.offset!, reason: error.message.split(': ').last);
          }
          final model = StubGrammar(source).check();
          expect(model, runtime, reason: 'runtime: $source');
          expect(model == null ? null : [model.offset, model.reason], expected[index], reason: 'hostgen: $source');
        }
      }
    } finally {
      await pool.close();
    }
  });

  test('logical lines preserve scanner indentation', () {
    final lines = StubLexer('x = (\n  1)\r\n\ty = 2\n\t\f  z = 3').lines().toList();
    expect(lines.map((line) => line.indent), [0, 8, 2]);
    expect(lines.first.tokens.map((token) => token.text), ['x', '=', '(', '1', ')']);
  });

  for (final (literal, span) in [
    ("r'x = ?'", '?'),
    (r"'x = \x3f'", r'\x3f'),
    (r"'x = ' '\u003f'", r'\u003f'),
    ("'''\nx = ?'''", '?'),
    (r"'x = \u{3f}'", r'\u{3f}'),
    ("'x = ('", "'"),
  ]) {
    test('Dart span $literal', () async {
      final fixture = StubFixture()..setUp();
      try {
        await fixture.check('pool.checkout(hostBindings: $bindings, typeCheckStubs: $literal);', span);
      } finally {
        fixture.tearDown();
      }
    });
  }
  test('grammar spans and configuration associations', () async {
    final fixture = StubFixture()..setUp();
    try {
      for (final body in [
        "pool.checkout(hostBindings: $bindings, typeCheckStubs: 'from tools import *');",
        "pool.checkoutWith(m.SessionConfig(hostBindings: $bindings, typeCheckStubs: 'from tools import *'));",
        "pool.withSessionWith((s) {}, m.SessionConfig(hostBindings: $bindings, typeCheckStubs: 'from tools import *'));",
        "pool.checkout(hostBindings: $bindings, externalModules: {'tools': m.ModuleRegistration.module(m.ExternalModule({}, stubs: 'from other import *'))});",
      ]) {
        await fixture.check(body, '*');
      }
      await fixture.check(
        "pool.checkout(hostBindings: $bindings, typeCheckStubs: 'class Outer:\\n  class Inner:\\n    bad()');",
        'b',
      );
      await fixture.check("pool.checkout(hostBindings: $bindings, typeCheckStubs: 'import (tools)');", '(');
      await fixture.check(
        "pool.checkoutWith(m.SessionConfig()); pool.checkout(hostBindings: $bindings, typeCheckStubs: 'from tools import *');",
        '*',
      );
    } finally {
      fixture.tearDown();
    }
  });
  test('literal decoding matches analyzer values', () {
    for (final literal in [
      r"r'a\n'",
      r"'a\n\r\t\b\f\v\\\x41\u0042\u{1f600}'",
      "'''\r\nx\r\ny'''",
      "r'''\nx'''",
      "'a' r'b'",
      r"'${opaque}'",
    ]) {
      final expression = parseString(
        content: 'var x = $literal;',
        throwIfDiagnostics: false,
      ).unit.declarations.whereType<TopLevelVariableDeclaration>().single.variables.variables.single.initializer;
      final decoded = StubText.decode(expression);
      if (expression is StringInterpolation) {
        expect(decoded, isNull);
      } else {
        expect(decoded?.text, (expression as StringLiteral).stringValue, reason: literal);
      }
    }
  });
  test('checkout association and abstention', () async {
    final fixture = StubFixture()..setUp();
    try {
      for (final body in [
        "pool.checkout(typeCheckStubs: 'x = ?');",
        "pool.checkout(hostBindings: m.HostBindings(), typeCheckStubs: 'x = ?');",
        "pool.checkout(hostBindings: opaque, typeCheckStubs: 'x = ?');",
        "pool.checkout(hostBindings: m.HostBindings(receivers: [m.ClassInstance(Object(), classType: m.ClassType(m.HostClass.declared('Box', type: opaque)))]), typeCheckStubs: 'from tools import *');",
        "var sharedStub = 'x = 1'; pool.checkout(hostBindings: $bindings, typeCheckStubs: sharedStub);",
        "pool.checkout(hostBindings: $bindings, typeCheckStubs: opaque);",
        "pool.checkout(hostBindings: $bindings, typeCheckStubs: 'x = \${opaque}');",
        "m.ExternalModule({}, stubs: 'x = ?');",
        "pool.checkout(hostBindings: $bindings, externalModules: {'tools': m.ModuleRegistration.module(m.ExternalModule({}, stubs: 'x = ?')), 'tools': m.ModuleRegistration.module(m.ExternalModule({}))});",
        "pool.checkout(hostBindings: $bindings, externalModules: {'tools': m.ModuleRegistration.module(m.ExternalModule({}, stubs: 'x = ?')), ...opaque});",
        "pool.checkout(hostBindings: $bindings, typeCheckStubs: 'x = nonsense +');",
      ]) {
        await fixture.check(body);
      }
      for (final body in [
        "pool.checkout(hostBindings: $bindings, typeCheckStubs: sharedStub);",
        "pool.checkout(hostBindings: m.HostBindings(moduleFactories: {'tools': () => m.ExternalModule.declared('tools')}), typeCheckStubs: 'x = ?');",
        "pool.checkout(hostBindings: m.HostBindings(modules: [m.ExternalModule.declared('tools')]), typeCheckStubs: 'x = ?');",
        "pool.withSession((s) { pool.checkout(hostBindings: $bindings, typeCheckStubs: 'x = ?'); });",
        "final text = r'x = ?'; final b = $bindings; pool.checkout(hostBindings: b, typeCheckStubs: text);",
        "pool.withSession((s) {}, hostBindings: $bindings, typeCheckStubs: 'x = ?');",
        "opaque(pool.checkout(hostBindings: $bindings, typeCheckStubs: 'x = ?'));",
        "pool.checkout(hostBindings: $bindings, externalModules: {'tools': m.ModuleRegistration.module(m.ExternalModule({}, stubs: 'x = ?'))});",
        "pool.checkout(hostBindings: $bindings, externalModules: {'tools': m.ModuleRegistration.module(m.ExternalModule({'sub': m.ExternalModule({}, stubs: 'x = ?')}))});",
      ]) {
        await fixture.check(body, '?');
      }
      await fixture.check(
        'pool.checkout(hostBindings: m.HostBindings(functions: [m.HostSignature.empty().bindSync()]), typeCheckStubs: );',
        null,
        true,
      );
    } finally {
      fixture.tearDown();
    }
  });
}
