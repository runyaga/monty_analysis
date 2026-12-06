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
import functools
import operator
import typing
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


def expected_result(lowering, annotation):
    """Describe the Python value encoded from the probe callback's result."""
    name = ast.unparse(lowering.resolve(annotation))
    if name in lowering.codecs:
        identity = lowering.nominal_name(lowering.resolve(annotation))
        return repr(dict(__host_type__=identity, __codec_id__=identity,
                         __codec_version__=1, payload='token'))
    shape, children = lowering.type_parts(annotation)
    if shape in ('nullable', 'None', 'Any'):
        return 'None'
    if shape == 'union':
        return expected_result(lowering, children[0])
    if shape == 'tuple':
        return '(' + ''.join(expected_result(lowering, child) + ',' for child in children) + ')'
    if shape in ('list', 'set', 'dict'):
        return {'list': '[]', 'set': 'set()', 'dict': '{}'}[shape]
    if shape == 'Literal':
        return ast.unparse(children[0])
    return {'int': '1', 'float': '1.5', 'str': "'x'", 'bytes': "b'x'", 'bool': 'True'}[shape]


def declared_hint(lowering, annotation):
    """Resolve supported annotations with CPython types, without contract execution."""
    shape, children = lowering.type_parts(annotation)
    scalar = {'int': int, 'float': float, 'str': str, 'bytes': bytes,
              'bool': bool, 'None': type(None), 'Any': typing.Any}
    if shape in scalar:
        return scalar[shape]
    if shape == 'Literal':
        return typing.Literal[tuple(ast.literal_eval(child) for child in children)]
    values = [declared_hint(lowering, child) for child in children]
    if shape == 'HostOptional':
        return values[0]
    if shape == 'nullable':
        return values[0] | type(None)
    if shape == 'union':
        return functools.reduce(operator.or_, values)
    container = {'list': list, 'set': set, 'dict': dict, 'tuple': tuple}[shape]
    return container[tuple(values)]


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
            dependencies = {name: Path(path).read_text()
                            for name, path in lowering.job.get('dependencies', {}).items()}
            captured[key] = (copy.deepcopy(lowering.job), output, dict(lowering.members), defaults, dependencies)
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
                       'int | str', 'list[int | str]']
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
        # Builtin declarations cross source and rendered annotation references.
        for inline in (True, False):
            for form in ('functions', 'class'):
                cases = [(name, annotation) for name, annotation in (
                    ('float', 'float'), ('int', 'int'), ('str', 'str'), ('bool', 'bool'),
                    ('list', 'list[int]'), ('dict', 'dict[str, int]'), ('set', 'set[int]'),
                    ('tuple', 'tuple[int]'), ('bytes', 'bytes'), ('object', 'object'),
                    ('type', 'type'), ('len', 'len'))]
                cases += [('float', value) for value in ('Literal[1e999]', 'Literal[-1e999]',
                          'list[Literal[1e999]]', 'Literal[1.5]', 'Literal["float"]')]
                cases += [('len', 'int'), ('type', 'str'), ('object', 'bytes')]
                for name, annotation in cases:
                    for aliased in (False, True):
                        source = 'from typing import Literal, TypeAlias\n'
                        if aliased:
                            source += f'T: TypeAlias = {annotation}\n'
                        source += f'def {name}() -> None: ...\ndef f(x: {"T" if aliased else annotation}) -> None: ...'
                        job = dict(name='shadow_probe', library='probe.dart', source_path='shadow.pyi',
                                   source=source, inline=inline, form=form)
                        try:
                            emitter.Lowering(job).emit()
                        except ValueError as error:
                            assert any(text in str(error) for text in (
                                'shadows', 'unsupported parameter type', 'object has no runtime descriptor')), str(error)
                for annotation in ('Literal[1e999]', 'Literal[-1e999]'):
                    emitter.Lowering(dict(name='infinity_probe', library='probe.dart',
                        source_path='infinity.pyi', source='from typing import Literal\n' +
                        f'def f(x: {annotation}) -> None: ...', inline=inline, form=form)).emit()
        identifiers = load(root / 'identifier_probe.py', 'identifier_cases')
        count = identifiers.generate_identifiers(emitter, runtime)
        # Every dotted position crosses runtime validation and public filtering.
        for inline in (True, False):
            for form in ('functions', 'class'):
                for name in ('tools', '_tools', 'tools._nested', '_tools._nested._leaf',
                             'tools.nested.leaf'):
                    emitter.Lowering(dict(name=name, library='probe.dart', source_path='names.pyi',
                        source='def _hidden(x: int) -> int: ...\ndef visible() -> str: ...',
                        inline=inline, form=form, aliases={'_hidden': 'hidden'})).emit()
                for segment in sorted(emitter.SANDBOX_MODULE_NAMES | {'def', 'bad-name', ''}):
                    for name in (segment, f'{segment}.branch.leaf',
                                 f'tools.{segment}.leaf', f'tools.branch.{segment}'):
                        job = dict(name=name, library='probe.dart', source_path='names.pyi',
                                   source='def f() -> int: ...', inline=inline, form=form)
                        if segment in emitter.SANDBOX_MODULE_NAMES and inline:
                            emitter.Lowering(job).emit()
                        else:
                            try:
                                emitter.Lowering(job).emit()
                            except ValueError as error:
                                assert 'invalid module name' in str(error), str(error)
                            else:
                                raise AssertionError(f'Accepted invalid module: {name}')
                if not inline:
                    for name in ('tools.__all__', 'tools.__all__.leaf', 'tools.branch.__all__'):
                        try:
                            emitter.Lowering(dict(name=name, library='probe.dart', source_path='names.pyi',
                                source='', inline=False, form=form)).emit()
                        except ValueError as error:
                            assert '__all__ is reserved' in str(error), str(error)
                        else:
                            raise AssertionError(f'Accepted reserved module: {name}')
    finally:
        emitter.Lowering.emit = original

    with tempfile.TemporaryDirectory(prefix='construction-', dir=root / '.dart_tool') as temporary:
        directory = Path(temporary)
        imports, calls, scripts, stub_cases = [], [], [], []
        for index, (job, output, members, defaults, dependencies) in enumerate(captured.values()):
            for dependency, source in dependencies.items():
                path = directory / f'dependency_{index}_{dependency}.pyi'
                path.write_text(source)
                job['dependencies'][dependency] = str(path)
            lowering = emitter.Lowering(job)
            lowering.emit()
            functions = lowering.scalar_functions()
            artifacts = emitter.presentations(lowering)
            stub_cases.extend(artifacts[suffix] for suffix in ('raw.pyi', 'narrowed.pyi', 'bare.pyi'))
            factory = re.search(r'^(HostBindings|ExternalModule) (_\$\w+)\(', output, re.M)
            assert factory, job
            return_type, factory_name = factory.groups()
            callbacks = re.findall(r'^  required .* Function\(HostCall call, .* args\) ([\w$]+),', output, re.M)
            assert len(callbacks) == len(functions), job
            arguments = []
            for name, fn in zip(callbacks, functions):
                lowering.context = fn.name + '.return'
                arguments.append(f'{name}: (_, _) => {example(lowering, fn.returns)}')
            nominal_values = {name: expected_result(lowering, ast.Name(id=name))
                              for name in lowering.codecs}
            probes = emitter.agreement_probes(job, nominal_values)['probes']
            by_name = {row['declaration']: row for row in probes if row['case'] == 'declared-call'}
            assert set(by_name) == {fn.name for fn in functions}, job
            script = ['from typing import get_type_hints']
            if not job['inline']:
                script.append('import ' + job['name'])
            for fn in functions:
                hints = {arg.arg: declared_hint(lowering, arg.annotation)
                         for arg, _, _ in lowering.scalar_parameters(fn)}
                hints['return'] = declared_hint(lowering, fn.returns)
                expected_hints = '{' + ', '.join(
                    repr(key) + ': ' + ('type(None)' if value is type(None) else
                                       value.__name__ if value in (int, float, bool, str, bytes) else repr(str(value)))
                    for key, value in hints.items()) + '}'
                target = fn.name if job['inline'] else job['name'] + '.' + fn.name
                script.append(f'assert get_type_hints({target}) == {expected_hints}, {target!r}')
                call = by_name[fn.name]['call']
                if not job['inline']:
                    call = job['name'] + '.' + call
                script.append(f'assert {call} == {expected_result(lowering, fn.returns)}, {fn.name!r}')
            script.append('42')
            scripts.append(emitter.quote('\n'.join(script)))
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
                        'final cases = <HostBindings Function()>[' + ','.join(calls) + '];\n' +
                        'final scripts = <String>[' + ','.join(scripts) + '];\n' +
                        'final stubs = <String>[' + ','.join(emitter.quote(stub) for stub in stub_cases) + '];\n' + '''
await Monty.withPool((pool) async {
  final scannerBindings = HostBindings(modules: [ExternalModule.declared('_scanner')]);
  for (var index = 0; index < stubs.length; index++) {
    try {
      await pool.withSession((session) async {
        await session.feedRun('42');
      }, hostBindings: scannerBindings, typeCheckStubs: stubs[index]);
    } catch (error, stack) {
      stderr.writeln('Stub case $index failed: $error');
      stderr.writeln(stubs[index]);
      Error.throwWithStackTrace(error, stack);
    }
  }
  print('PASS: ${stubs.length} generated raw, narrowed and bare stubs pass runtime scanning');
  for (var index = 0; index < cases.length; index++) {
    try {
      final bindings = cases[index]();
      await pool.withSession((session) async {
        final value = await session.feedRun(scripts[index]);
        if (value != const MontyInt(42)) throw StateError('$value');
      }, hostBindings: bindings);
    } catch (error, stack) {
      stderr.writeln('Construction case $index failed: $error');
      stderr.writeln(scripts[index]);
      Error.throwWithStackTrace(error, stack);
    }
  }
}, maxProcesses: 1, workerLocation: Platform.environment['DART_MONTY_WORKER']);
print('PASS: ${cases.length} generated cases construct, bind, call and check declared hints for every function');
}
''')
        (directory / 'cases.json').write_text(json.dumps([case[0] for case in captured.values()], indent=2))
        run('dart', '--suppress-analytics', 'analyze', '--fatal-infos', str(directory))
        run('dart', '--suppress-analytics', 'compile', 'kernel', str(main), '-o', str(directory / 'probe.dill'))
        run('dart', str(directory / 'probe.dill'))
    print(f'PASS: {count} adversarial identifier spellings with defaults and variadics in both forms and registration modes')
