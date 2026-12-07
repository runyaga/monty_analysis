// dart format width=120
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:dart_monty/dart_monty.dart';
import 'package:dart_monty/src/core/host_bindings.dart' show FrozenHostBindings;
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

typedef ValueCase = ({
  String descriptor,
  String marker,
  String parameterType,
  HostParameter<Object?> Function() runtime,
  String? category,
  String path,
});
ValueCase v<T>(
  String descriptor,
  HostType<T> Function() type,
  String source,
  HostDefault<T> value, {
  String? category,
  String path = 'x',
}) => (
  descriptor: descriptor,
  parameterType: '$T'.replaceAll('HostOptional', 'm.HostOptional').replaceAll('HostUnion', 'm.HostUnion'),
  marker:
      'const m.${value.runtimeType.toString().replaceAll('HostOptional', 'm.HostOptional').replaceAll('HostUnion', 'm.HostUnion')}.value($source)',
  runtime: () => HostParameter<T>.keywordOnly('x', type(), defaultValue: value),
  category: category,
  path: path,
);
final valueCases = <ValueCase>[
  v<int>('intValue', () => HostTypes.intValue, '1', const HostDefault<int>.value(1)),
  v<int>(
    'intValue',
    () => HostTypes.intValue,
    '9007199254740993',
    const HostDefault<int>.value(9007199254740993),
    category: 'portable int range',
  ),
  v<double>('floatValue', () => HostTypes.floatValue, '1.0', const HostDefault<double>.value(1.0)),
  v<bool>('boolean', () => HostTypes.boolean, 'true', const HostDefault<bool>.value(true)),
  v<String>('string', () => HostTypes.string, "'ok'", const HostDefault<String>.value('ok')),
  v<()>('none', () => HostTypes.none, '()', const HostDefault<()>.value(())),
  v<int?>(
    'nullable(m.HostTypes.intValue)',
    () => HostTypes.nullable(HostTypes.intValue),
    'null',
    const HostDefault<int?>.value(null),
  ),
  v<int?>(
    'nullable(m.HostTypes.intValue)',
    () => HostTypes.nullable(HostTypes.intValue),
    '1',
    const HostDefault<int?>.value(1),
  ),
  v<int?>(
    'nullable(m.HostTypes.intValue)',
    () => HostTypes.nullable(HostTypes.intValue),
    '1',
    const HostDefault<int>.value(1),
    category: 'default representation',
  ),
  v<List<int>>(
    'list(m.HostTypes.intValue)',
    () => HostTypes.list(HostTypes.intValue),
    'const <int>[1]',
    const HostDefault<List<int>>.value([1]),
  ),
  v<Set<int>>(
    'set(m.HostTypes.intValue)',
    () => HostTypes.set(HostTypes.intValue),
    'const <int>{1}',
    const HostDefault<Set<int>>.value({1}),
  ),
  v<Map<String, int>>(
    'map(m.HostTypes.string, m.HostTypes.intValue)',
    () => HostTypes.map(HostTypes.string, HostTypes.intValue),
    "const <String, int>{'a': 1}",
    const HostDefault<Map<String, int>>.value({'a': 1}),
  ),
  for (final (descriptor, type) in <(String, HostType<Object?>)>[
    ('intValue', HostTypes.intValue),
    ('bigInt', HostTypes.bigInt),
    ('floatValue', HostTypes.floatValue),
    ('boolean', HostTypes.boolean),
    ('bytes', HostTypes.bytes),
    ('any', HostTypes.any),
    ('none', HostTypes.none),
    ('list(m.HostTypes.intValue)', HostTypes.list(HostTypes.intValue)),
    ('set(m.HostTypes.intValue)', HostTypes.set(HostTypes.intValue)),
    ('map(m.HostTypes.intValue, m.HostTypes.intValue)', HostTypes.map(HostTypes.intValue, HostTypes.intValue)),
  ])
    v<List<Object?>>(
      'tuple([m.HostTypes.$descriptor])',
      () => HostTypes.tuple([type]),
      'const <Object?>["bad"]',
      const HostDefault<List<Object?>>.value(['bad']),
      category: 'default representation',
      path: 'x[0]',
    ),
  for (final bad in [false, true])
    v<int>(
      'literal(m.HostTypes.intValue, const [1, 2])',
      () => HostTypes.literal(HostTypes.intValue, [1, 2]),
      bad ? '3' : '2',
      HostDefault<int>.value(bad ? 3 : 2),
      category: bad ? 'literal membership' : null,
    ),
  v<String>(
    'literal(m.HostTypes.string, const ["yes"])',
    () => HostTypes.literal(HostTypes.string, ['yes']),
    '"no"',
    const HostDefault<String>.value('no'),
    category: 'literal membership',
  ),
  for (final length in [0, 1, 2])
    v<List<Object?>>(
      'tuple([m.HostTypes.intValue])',
      () => HostTypes.tuple([HostTypes.intValue]),
      'const <Object?>[${List.filled(length, '1').join(',')}]',
      HostDefault<List<Object?>>.value(List.filled(length, 1)),
      category: length == 1 ? null : 'tuple length',
    ),
  v<List<Object?>>(
    'tuple([m.HostTypes.intValue])',
    () => HostTypes.tuple([HostTypes.intValue]),
    'const <Object?>["bad"]',
    const HostDefault<List<Object?>>.value(['bad']),
    category: 'default representation',
    path: 'x[0]',
  ),
  for (final present in [false, true])
    v<HostOptional<int>>(
      'omittable(m.HostTypes.intValue)',
      () => HostTypes.omittable(HostTypes.intValue),
      'm.HostOptional<int>.${present ? 'present(1)' : 'absent()'}',
      HostDefault<HostOptional<int>>.value(present ? const HostOptional.present(1) : const HostOptional.absent()),
    ),
  for (final tag in [-1, 0, 1])
    v<HostUnion>(
      'union([m.HostTypes.intValue])',
      () => HostTypes.union([HostTypes.intValue]),
      'm.HostUnion($tag, 1)',
      HostDefault<HostUnion>.value(HostUnion(tag, 1)),
      category: tag == 0 ? null : 'union tag',
    ),
];
String? defaultCategory(ValueCase record) {
  try {
    HostCallableShape(parameters: [record.runtime()], result: HostTypes.none);
    return null;
  } on InvalidHostDeclaration catch (error) {
    expect(error.parameterPath, record.path);
    if (error.reason.startsWith('Default representation differs')) return 'default representation';
    return switch (error.reason) {
      'Default has an invalid representation' => 'default representation',
      'Default is outside literal values' => 'literal membership',
      'Default has an invalid tuple length' => 'tuple length',
      'Default has an invalid union tag' => 'union tag',
      'Default exceeds portable int range' => 'portable int range',
      _ => throw StateError(error.reason),
    };
  }
}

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
    final root = Directory('${Platform.environment['DART_MONTY2_PATH'] ?? '../../dart_monty2'}/packages/dart_monty');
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

ExternalFunction bindHint<T>(String name, HostType<T> type) =>
    HostSignature.empty().returns(type).bindSync(name, (_, _) => throw 'never execute');

void main() {
  late DeclarationFixture fixture;
  setUp(() => fixture = DeclarationFixture()..setUp());
  tearDown(() => fixture.tearDown());
  test('async callable name requires a Python identifier', () async {
    await fixture.check(
      'm.HostSignature.empty().returns(m.HostTypes.intValue).bindAsync("bad-name", (_, _) async => 1);',
      'callable name',
      span: '"bad-name"',
    );
  });
  test('async binding participates in annotation shadowing', () async {
    await fixture.check(
      'm.HostBindings(functions: [m.HostSignature.empty().returns(m.HostTypes.intValue)'
          '.bindAsync("int", (_, _) async => 1)]);',
      'annotation shadowing',
      span: 'm.HostTypes.intValue',
    );
  });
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
  for (final (index, record) in valueCases.indexed) {
    test('default agreement $index ${record.descriptor}', () async {
      expect(defaultCategory(record), record.category);
      await fixture.check(
        '${shape("[m.HostParameter<${record.parameterType}>.keywordOnly('x', m.HostTypes.${record.descriptor}, defaultValue: ${record.marker})]")};',
        record.category,
        span: record.marker,
      );
    });
  }
  for (final name in ['int', 'list', 'Literal', 'unrelated']) {
    test('shadowed annotation agreement $name', () async {
      final type = name == 'list'
          ? HostTypes.list(HostTypes.intValue)
          : name == 'Literal'
          ? HostTypes.literal(HostTypes.intValue, [1])
          : HostTypes.intValue;
      final descriptor = name == 'list'
          ? 'm.HostTypes.list(m.HostTypes.intValue)'
          : name == 'Literal'
          ? 'm.HostTypes.literal(m.HostTypes.intValue, const [1])'
          : 'm.HostTypes.intValue';
      String? category;
      try {
        FrozenHostBindings(
          HostBindings(
            functions: [
              name == 'list'
                  ? bindHint(name, HostTypes.list(HostTypes.intValue))
                  : name == 'Literal'
                  ? bindHint(name, HostTypes.literal(HostTypes.intValue, [1]))
                  : bindHint(name, HostTypes.intValue),
            ],
          ),
        );
      } on InvalidHostDeclaration catch (error) {
        expect(error.reason, startsWith('Shadowed annotation:'));
        expect(error.parameterPath, type.annotation);
        category = 'annotation shadowing';
      }
      expect(category, name == 'unrelated' ? null : 'annotation shadowing');
      await fixture.check(
        'm.HostBindings(functions: [m.HostSignature.empty().returns($descriptor).bindSync("$name", (_, _) => throw "never execute")]);',
        category,
        span: descriptor,
      );
    });
  }
  for (final position in ['result', 'nested', 'variadic']) {
    test('runtime accepts omission at $position', () async {
      final optional = HostTypes.omittable(HostTypes.intValue);
      final type = position == 'nested' ? HostTypes.list(optional) : optional;
      HostCallableShape(
        parameters: position == 'variadic' ? [HostParameter<HostOptional<int>>.varArgs('x', optional)] : [],
        result: type,
      );
      final descriptor = position == 'nested'
          ? 'm.HostTypes.list(m.HostTypes.omittable(m.HostTypes.intValue))'
          : 'm.HostTypes.omittable(m.HostTypes.intValue)';
      await fixture.check(
        'm.HostCallableShape(parameters: ${position == 'variadic' ? "[m.HostParameter<m.HostOptional<int>>.varArgs('x', $descriptor)]" : '[]'}, result: $descriptor);',
        null,
      );
    });
  }
  for (final value in [
    'read()',
    'm.HostDefault<int>.value(read())',
    'const m.HostDefault<int>.value(1)..toString()',
    'm.HostDefault<int>.recipe(id: "x", version: 1, create: () => throw "never execute")',
  ]) {
    test('opaque default abstains $value', () async {
      await fixture.check(
        'dynamic read() => throw "never execute"; ${shape("[m.HostParameter<int>.keywordOnly('x', m.HostTypes.intValue, defaultValue: $value)]")};',
        null,
      );
    });
  }
  test('opaque binding context abstains from shadowing', () async {
    await fixture.check(
      'dynamic read() => []; m.HostBindings(functions: [m.HostSignature.empty().returns(m.HostTypes.intValue).bindSync("int", (_, _) => 1), ...read()]);',
      null,
    );
  });
  test('constant aliases retain default span', () async {
    await fixture.check(
      'const value = 3; final type = m.HostTypes.literal(m.HostTypes.intValue, const [1]); const marker = m.HostDefault<int>.value(value); ${shape("[m.HostParameter<int>.keywordOnly('x', type, defaultValue: marker)]")};',
      'literal membership',
      span: 'marker',
    );
  });
  for (final (type, marker) in [
    ('int', 'const m.HostDefault<String>.value("bad")'),
    ('int', 'const m.HostDefault<int>.value("bad")'),
    ('List<int>', 'const m.HostDefault<List<int>>.value(<int>["bad"])'),
  ]) {
    test('Dart assignment error suppresses dependent lint $marker', () async {
      fixture.newFile(
        fixture.testFile.path,
        '${header}void main() { ${shape("[m.HostParameter<$type>.keywordOnly('x', ${type == 'int' ? 'm.HostTypes.intValue' : 'm.HostTypes.list(m.HostTypes.intValue)'}, defaultValue: $marker)]")}; }',
      );
      final result = await fixture.resolveFile(fixture.testFile.path);
      expect(result.diagnostics.any((d) => d.diagnosticCode.severity.name == 'ERROR'), isTrue);
      expect(
        result.diagnostics.where((d) => d.diagnosticCode.lowerCaseName.endsWith('monty_invalid_declaration')),
        isEmpty,
      );
    });
  }
  for (final body in [
    "m.HostCallableShape(parameters: [], result: );",
    "m.HostCallableShape(parameters: [m.HostParameter.keywordOnly()], result: m.HostTypes.intValue);",
    'm.HostBindings(functions: [m.HostSignature.empty().returns().bindSync()]);',
  ]) {
    test('malformed declaration stays bounded $body', () async {
      fixture.newFile(fixture.testFile.path, '${header}void main() { $body }');
      final result = await fixture.resolveFile(fixture.testFile.path);
      expect(result.diagnostics.any((d) => d.diagnosticCode.severity.name == 'ERROR'), isTrue);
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
  test('declaration inside a cascade argument still reports', () async {
    await fixture.check(
      "<Object>[]..add(m.HostSignature.empty().returns(m.HostTypes.intValue).bindSync('bad-name', (_, _) => 1));",
      'callable name',
      span: "'bad-name'",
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
