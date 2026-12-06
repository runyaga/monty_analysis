"""Generate, analyze, construct and bind the supported and adversarial surface."""
import ast
import copy
import importlib.util
import io
import json
import os
import re
import tempfile
import unittest
from pathlib import Path


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def example(lowering, annotation):
    shape, children = lowering.type_parts(annotation)
    typ = lowering.descriptor(annotation).typ
    if ast.unparse(lowering.resolve(annotation)) in lowering.codecs:
        return f'const {typ}()'
    if shape == 'nullable':
        return 'null'
    if shape == 'union':
        return f'HostUnion(0, {example(lowering, children[0])})'
    if shape == 'tuple':
        return '<Object?>[' + ', '.join(example(lowering, child) for child in children) + ']'
    if shape in ('list', 'set', 'dict'):
        return f'<{lowering.descriptor(children[0]).typ}>[]' if shape == 'list' else (
            f'<{lowering.descriptor(children[0]).typ}>{{}}' if shape == 'set' else
            f'<{lowering.descriptor(children[0]).typ}, {lowering.descriptor(children[1]).typ}>{{}}')
    value = ast.literal_eval(children[0]) if shape == 'Literal' else {
        'int': 1, 'float': 1.5, 'str': 'x', 'bytes': b'x', 'bool': True,
        'None': None, 'Any': None}[shape]
    return lowering.literal_expression(annotation, value, annotation)


def verify_construction(repo, root, runtime, run):
    tests = load(repo / 'test/test_emit.py', 'construction_tests')
    emitter = tests.emit
    captured = {}
    original = emitter.Lowering.emit

    def capture(lowering):
        output = original(lowering)
        if type(lowering) is emitter.Lowering:
            key = json.dumps(lowering.job, sort_keys=True)
            artifacts = emitter.presentations(lowering)
            names = sorted(fn.name for fn in lowering.scalar_functions())
            raw_names = sorted(fn.name for fn in ast.parse(artifacts['raw.pyi']).body
                               if isinstance(fn, ast.FunctionDef))
            declared = sorted(row['name'] for row in json.loads(artifacts['declarations.json'])['declarations'])
            assert names == raw_names == declared, lowering.job
            defaults = {}
            for member, origin in list(lowering.member_origins.items()):
                if origin[0] == 'default':
                    function, parameter = origin[1].split('.')
                    fn = next(fn for fn in lowering.tree.body if getattr(fn, 'name', None) == function)
                    arg = next(arg for arg, _, _ in lowering.scalar_parameters(fn) if arg.arg == parameter)
                    lowering.context = origin[1]
                    defaults[lowering.identifier(member, arg, exact=True)] = example(lowering, arg.annotation)
            captured[key] = (copy.deepcopy(lowering.job), output, dict(lowering.members), defaults)
        return output

    emitter.Lowering.emit = capture
    try:
        # The consumer test invokes this verifier and must not recurse.
        tests.ScalarDeclarationTest.test_public_runtime_consumer = lambda self: None
        result = unittest.TextTestRunner(stream=io.StringIO()).run(
            unittest.defaultTestLoader.loadTestsFromModule(tests))
        if not result.wasSuccessful():
            raise AssertionError(result.errors + result.failures)
        # Cross annotation shapes with every parameter kind and default position.
        annotations = ['int', 'str', 'bool', 'float', 'bytes', 'None', 'Any',
                       'int | None', 'list[int]', 'set[str]', 'dict[int, str]',
                       'tuple[int, Any | None]', 'tuple[()]', 'Literal[1, 2]',
                       'int | str', 'list[int | str]', 'Token', 'list[Token | str]']
        for policy in ('int', 'BigInt'):
            for annotation in annotations:
                for parameters in (f'value: {annotation}', f'value: {annotation}, /',
                                   f'*, value: {annotation}', f'*value: {annotation}',
                                   f'**value: {annotation}', f'value: {annotation} = ...'):
                    job = dict(name='matrix', library='probe.dart', source_path='matrix.pyi',
                               source='from typing import Any, Literal\n' +
                               f'def f({parameters}) -> {annotation}: ...',
                               inline=True, form='functions', integers=policy,
                               codecs={'Token': {'type': 'Token', 'member': 'codec'}})
                    emitter.Lowering(job).emit()
        identifiers = load(root / 'identifier_probe.py', 'identifier_cases')
        count = identifiers.generate_identifiers(emitter, runtime)
    finally:
        emitter.Lowering.emit = original

    with tempfile.TemporaryDirectory(prefix='construction-', dir=root / '.dart_tool') as temporary:
        directory = Path(temporary)
        imports, calls = [], []
        for index, (job, output, members, defaults) in enumerate(captured.values()):
            factory = re.search(r'^(HostBindings|ExternalModule) (_\$\w+)\(', output, re.M)
            assert factory, job
            return_type, factory_name = factory.groups()
            callbacks = re.findall(r'^  required .* Function\(HostCall call, .* args\) ([\w$]+),', output, re.M)
            arguments = [f'{name}: (_, _) => throw StateError("unused callback")' for name in callbacks]
            types = sorted({policy['type'] for policy in job.get('codecs', {}).values()})
            declarations = ''.join(f'final class {typ} {{ const {typ}(); }}\n' for typ in types)
            supplement = re.search(r'required (_\$\w+Supplement) supplement,', output)
            if supplement:
                fields = []
                for name, typ in members.items():
                    if typ.startswith('HostCodec<'):
                        value_type = typ[len('HostCodec<'):].split(',')[0]
                        value = f'_Codec<{value_type}>(() => const {value_type}())'
                    else:
                        value = typ + '.recipe(id: ' + emitter.quote(name) + ', version: 1, create: () => ' + defaults[name] + ')'
                    fields.append(f'{name}: {value}')
                arguments.insert(0, 'supplement: ' + supplement[1] + '(' + ', '.join(fields) + ')')
            invocation = factory_name + '(' + ', '.join(arguments) + ')'
            if return_type == 'ExternalModule':
                invocation = 'HostBindings(modules: [' + invocation + '])'
            path = directory / f'case_{index}.dart'
            # Each case owns its library so private generated names retain their scope.
            expected = emitter.quote('\n'.join(sorted(fn.name for fn in ast.parse(job['source']).body
                                                      if isinstance(fn, ast.FunctionDef))))
            path.write_text("// ignore_for_file: unused_import, unused_element, camel_case_types\n"
                            "import 'dart:typed_data';\n"
                            "import 'package:dart_monty/dart_monty.dart';\n" +
                            output.replace('// ignore_for_file: unused_element\n', '') + '\n' + declarations + '''
final class _Codec<T> implements HostCodec<T, MontyValue> {
  const _Codec(this.create);
  final T Function() create;
  @override
  MontyValue encode(T value) => const MontyString('token');
  @override
  T decode(MontyValue value) => create();
}
''' + 'HostBindings construct() {\nfinal bindings = ' + invocation + ''';
final names = [for (final function in bindings.functions) function.name,
  for (final module in bindings.modules)
    ...moduleNames(module)]..sort();
''' + "if (names.join('\\n') != " + expected + ") throw StateError('registered names differ');\n" +
                '''return bindings;
}
Iterable<String> moduleNames(ExternalModule module) sync* {
  yield* module.functions.map((function) => function.name);
  for (final child in module.modules) { yield* moduleNames(child); }
}
''')
            imports.append(f"import 'case_{index}.dart' as case{index};")
            calls.append(f'case{index}.construct')
        main = directory / 'main.dart'
        main.write_text("import 'dart:io';\nimport 'package:dart_monty/dart_monty.dart';\n" +
                        '\n'.join(imports) + '\nFuture<void> main() async {\n' +
                        'final cases = <HostBindings Function()>[' + ','.join(calls) + '];\n' + '''
await Monty.withPool((pool) async {
  for (var index = 0; index < cases.length; index++) {
    try {
      final bindings = cases[index]();
      await pool.withSession((session) async {
        final value = await session.feedRun('42');
        if (value != const MontyInt(42)) throw StateError('$value');
      }, hostBindings: bindings);
    } catch (error, stack) {
      stderr.writeln('Construction case $index failed: $error');
      Error.throwWithStackTrace(error, stack);
    }
  }
}, maxProcesses: 1, workerLocation: Platform.environment['DART_MONTY_WORKER']);
print('PASS: ${cases.length} generated cases construct and bind in real sessions');
}
''')
        (directory / 'cases.json').write_text(json.dumps([case[0] for case in captured.values()], indent=2))
        run('dart', '--suppress-analytics', 'analyze', '--fatal-infos', str(directory))
        run('dart', '--suppress-analytics', 'compile', 'kernel', str(main), '-o', str(directory / 'probe.dill'))
        run('dart', str(directory / 'probe.dill'))
    print(f'PASS: {count} adversarial identifier spellings with defaults and variadics in both forms and registration modes')
