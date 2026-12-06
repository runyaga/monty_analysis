// dart format width=120
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:dart_monty/dart_monty.dart';
import 'package:monty_analysis_plugin/src/declaration_facts.dart';
import 'package:monty_analysis_plugin/src/invalid_declaration.dart';
import 'package:test/test.dart';

typedef Parameter = ({String name, String kind, bool optional});
typedef Case = ({String? callable, List<Parameter> parameters, String? category});
Parameter p(String name, [String kind = 'positionalOrKeyword', bool optional = false]) =>
    (name: name, kind: kind, optional: optional);
final cases = <Case>[
  for (final name in ['ok', '_', 'café', '变量', 'match', 'case', '', 'bad-name', '1x', 'a.b', 'a\n', 'class', 'None'])
    for (final callable in [true, false])
      (
        callable: callable ? name : null,
        parameters: callable ? [] : [p(name)],
        category: {'', 'bad-name', '1x', 'a.b', 'a\n', 'class', 'None'}.contains(name)
            ? callable
                  ? 'callable name'
                  : 'parameter name'
            : null,
      ),
  (callable: null, parameters: [p('x'), p('x')], category: 'parameter name'),
  for (final first in kinds.keys)
    for (final second in kinds.keys)
      (
        callable: null,
        parameters: [p('x', first), p('y', second)],
        category: kinds[second]! < kinds[first]!
            ? 'kind order'
            : first == second && {'varArgs', 'varKeywords'}.contains(first)
            ? 'repeated variadic'
            : null,
      ),
  (callable: null, parameters: [p('x', 'positionalOnly', true), p('y')], category: 'required after default'),
  (callable: null, parameters: [p('x', 'positionalOnly', true), p('y', 'positionalOrKeyword', true)], category: null),
  (callable: null, parameters: [p('x', 'keywordOnly', true), p('y', 'keywordOnly')], category: null),
];

HostParameter<int> runtimeParameter(Parameter p) {
  final value = p.optional ? const HostDefault.value(1) : null;
  return switch (p.kind) {
    'positionalOnly' => HostParameter.positionalOnly(p.name, HostTypes.intValue, defaultValue: value),
    'positionalOrKeyword' => HostParameter.positionalOrKeyword(p.name, HostTypes.intValue, defaultValue: value),
    'keywordOnly' => HostParameter.keywordOnly(p.name, HostTypes.intValue, defaultValue: value),
    'varArgs' => HostParameter.varArgs(p.name, HostTypes.intValue),
    _ => HostParameter.varKeywords(p.name, HostTypes.intValue),
  };
}

String? runtimeCategory(Case record) {
  try {
    if (record.callable case final name?) {
      HostSignature.empty().returns(HostTypes.intValue).bindSync(name, (_, _) => 1);
    } else {
      HostCallableShape(parameters: record.parameters.map(runtimeParameter).toList(), result: HostTypes.intValue);
    }
    return null;
  } on InvalidHostDeclaration catch (error) {
    expect(error.parameterPath, record.callable ?? record.parameters.last.name);
    return switch (error.reason) {
      'Invalid Python callable name' => 'callable name',
      'Invalid or duplicate Python parameter name' => 'parameter name',
      'Invalid parameter kind order' => 'kind order',
      'Repeated variadic parameter' => 'repeated variadic',
      'Required positional parameter follows a default' => 'required after default',
      _ => throw StateError(error.reason),
    };
  }
}

String parameterSource(Parameter p) =>
    'm.HostParameter.${p.kind}('
    '${jsonEncode(p.name)}, m.HostTypes.intValue'
    '${p.optional ? ', defaultValue: const m.HostDefault.value(1)' : ''})';
const header = "import 'package:dart_monty/dart_monty.dart' as m;\n";
String shape(String parameters) => 'm.HostCallableShape(parameters: $parameters, result: m.HostTypes.intValue)';

class DeclarationFixture extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = MontyInvalidDeclaration();
    final package = newPackage('dart_monty');
    final root = Directory('../../dart_monty2/packages/dart_monty');
    for (final file in Directory('${root.path}/lib').listSync(recursive: true).whereType<File>()) {
      if (file.path.endsWith('.dart'))
        package.addFile(file.path.substring(root.path.length + 1), file.readAsStringSync());
    }
    newPackage('lookalike').addFile('lib/lookalike.dart', '''
class HostSignature {
  static HostSignature empty() => HostSignature();
  HostSignature returns(Object type) => this;
  Object bindSync(String name, Object handler) => this;
}
''');
    super.setUp();
  }

  Future<void> check(String body, String? category, {String? span, String prefix = header}) async {
    final source = '$prefix void main() { $body }';
    newFile(testFile.path, source);
    final result = await resolveFile(testFile.path);
    expect(result.diagnostics.where((d) => d.diagnosticCode.severity.name == 'ERROR'), isEmpty);
    final diagnostics = result.diagnostics
        .where((d) => d.diagnosticCode.lowerCaseName.endsWith('monty_invalid_declaration'))
        .toList();
    expect(diagnostics, hasLength(category == null ? 0 : 1));
    if (category != null) {
      expect(diagnostics.single.message, 'Invalid manual declaration: $category.');
      expect(source.substring(diagnostics.single.offset, diagnostics.single.offset + diagnostics.single.length), span);
      expect(diagnostics.single.diagnosticCode.severity.name, 'WARNING');
    }
  }
}

void main() {
  late DeclarationFixture fixture;
  setUp(() => fixture = DeclarationFixture()..setUp());
  tearDown(() => fixture.tearDown());
  for (final (index, record) in cases.indexed) {
    test('runtime agreement $index $record', () async {
      expect(runtimeCategory(record), record.category);
      final String body;
      String? span;
      if (record.callable case final name?) {
        body = 'm.HostSignature.empty().returns(m.HostTypes.intValue).bindSync(${jsonEncode(name)}, (_, _) => 1);';
        span = jsonEncode(name);
      } else {
        body = '${shape('[${record.parameters.map(parameterSource).join(',')}]')};';
        final invalid = record.parameters.last;
        span = {'kind order', 'repeated variadic'}.contains(record.category)
            ? 'm.HostParameter.${invalid.kind}'
            : jsonEncode(invalid.name);
      }
      await fixture.check(body, record.category, span: span);
    });
  }
  test('prefix, typedef alias, immutable locals and spread', () async {
    await fixture.check(
      '''
const name = 'class';
const items = [m.HostParameter.positionalOnly('x', m.HostTypes.intValue)];
final bad = P.positionalOrKeyword(name, m.HostTypes.intValue);
${shape('[...items, bad]')};
''',
      'parameter name',
      span: 'name',
      prefix: '${header}typedef P<T> = m.HostParameter<T>;',
    );
  });
  test('builder chain and local signature', () async {
    await fixture.check(
      '''
final s = m.HostSignature.parameter(m.HostParameter.positionalOnly('x', m.HostTypes.intValue, defaultValue: const m.HostDefault.value(1)));
s.and(m.HostParameter.positionalOrKeyword('y', m.HostTypes.intValue));
''',
      'required after default',
      span: "'y'",
    );
  });
  test('lookalike package abstains', () async {
    await fixture.check(
      "HostSignature.empty().returns(1).bindSync('bad-name', () => 1);",
      null,
      prefix: "import 'package:lookalike/lookalike.dart';",
    );
  });
  for (final expression in ['read()', 'items', '[...read()]', '[if (true) read()]']) {
    test('opaque $expression explicitly abstains', () async {
      final body = 'dynamic read() => throw "never execute"; var items = read(); ${shape(expression)};';
      await fixture.check(body, null);
      final result = await fixture.resolveFile(fixture.testFile.path);
      final main = result.unit.declarations.last as FunctionDeclaration;
      final statements = (main.functionExpression.body as BlockFunctionBody).block.statements;
      final invocation = (statements.last as ExpressionStatement).expression as InstanceCreationExpression;
      final facts = DeclarationFacts(result.unit);
      final fields = facts.bounded(() => facts.parameters(facts.named(invocation.argumentList, 'parameters')));
      expect(fields.any((field) => field.state == FactState.unknown), isTrue);
    });
  }
  test('unknown spread preserves independent duplicate', () async {
    await fixture.check(
      'dynamic read() => []; ${shape("[m.HostParameter.keywordOnly('x', m.HostTypes.intValue), ...read(), m.HostParameter.keywordOnly('x', m.HostTypes.intValue)]")};',
      'parameter name',
      span: "'x'",
    );
  });
  test('opaque optionality abstains', () async {
    await fixture.check(
      'dynamic read() => null; ${shape("[m.HostParameter.positionalOnly('x', m.HostTypes.intValue, defaultValue: const m.HostDefault.value(1)), m.HostParameter.positionalOrKeyword('y', read())]")};',
      null,
    );
  });
  test('mutable list alias abstains', () async {
    await fixture.check(
      'final items = ([m.HostParameter.keywordOnly("class", m.HostTypes.intValue)]); items.clear(); ${shape('items')};',
      null,
    );
  });
  test('depth bound abstains', () async {
    final locals = ["final n0 = 'class';", for (var i = 1; i < 40; i++) 'final n$i = n${i - 1};'].join();
    await fixture.check('$locals ${shape("[m.HostParameter.keywordOnly(n39, m.HostTypes.intValue)]")};', null);
  });
  test('node bound abstains', () async {
    final items = [for (var i = 0; i < 200; i++) parameterSource(p('p$i')), parameterSource(p('class'))].join(',');
    await fixture.check('${shape('[$items]')};', null);
  });
  test('omittable positional parameter stays optional', () async {
    await fixture.check(
      '${shape("[m.HostParameter.positionalOnly('x', m.HostTypes.intValue, defaultValue: const m.HostDefault.value(1)), m.HostParameter.positionalOrKeyword('y', m.HostTypes.omittable(m.HostTypes.intValue))]")};',
      null,
    );
  });
  test('cascaded builder abstains', () async {
    await fixture.check(
      "m.HostSignature.varArgs('x', m.HostTypes.intValue)..varArgs('y', m.HostTypes.intValue);",
      null,
    );
  });
  test('typed variadic builder rejects repetition', () async {
    await fixture.check(
      "m.HostSignature.varArgs('x', m.HostTypes.intValue).varArgs('y', m.HostTypes.intValue);",
      'repeated variadic',
      span: 'varArgs',
    );
  });
  test('opaque callable name explicitly abstains', () async {
    await fixture.check(
      "String read() => throw 'never execute'; final name = read(); m.HostSignature.empty().returns(m.HostTypes.intValue).bindSync(name, (_, _) => 1);",
      null,
    );
  });
  test('unknown name preserves independent kind order', () async {
    await fixture.check(
      'String read() => "x"; ${shape("[m.HostParameter.keywordOnly(read(), m.HostTypes.intValue), m.HostParameter.positionalOnly('y', m.HostTypes.intValue)]")};',
      'kind order',
      span: 'm.HostParameter.positionalOnly',
    );
  });
  test('generated output abstains', () async {
    final path = '${fixture.testPackageLibPath}/output.g.dart';
    fixture.newFile(
      path,
      '$header void main() { ${shape("[m.HostParameter.keywordOnly('class', m.HostTypes.intValue)]")}; }',
    );
    final result = await fixture.resolveFile(path);
    expect(
      result.diagnostics.where((d) => d.diagnosticCode.lowerCaseName.endsWith('monty_invalid_declaration')),
      isEmpty,
    );
  });
}
