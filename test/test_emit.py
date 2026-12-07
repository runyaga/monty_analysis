"""Regressions for asynchronous handler lowering and class exposure."""
import importlib.util
import ast
import json
import os
import shutil
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


SPEC = importlib.util.spec_from_file_location(
    'hostgen_emit', Path(__file__).parents[1] / 'lib/src/hostgen/emit.py')
emit = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(emit)


def generate(source):
    return emit.Lowering(dict(name='sample', library='lib/sample.dart',
                              source=source, source_path='sample.pyi',
                              inline=True, form='functions', integers='int')).emit()


class StubScannerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location(
            'scanner_probe', Path(__file__).parent / 'fixtures/runtime_consumer/construction_probe.py')
        cls.probe = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.probe)

    def test_scanner_acceptance_boundaries(self):
        for name, source, accepted in self.probe.scanner_rule_cases():
            with self.subTest(rule=name, source=source):
                if accepted:
                    emit.StubScanner(source).scan()
                else:
                    with self.assertRaises(emit.StubScanError):
                        emit.StubScanner(source).scan()

    def test_unused_aliases_import_modules_and_nested_constructs(self):
        accepted, rejected = self.probe.generate_scanner_inputs(emit)
        self.assertGreater(accepted, 0)
        self.assertGreater(rejected, accepted)

    def test_literal_container_default_matrix(self):
        accepted, rejected = self.probe.generate_container_defaults(emit)
        self.assertGreater(accepted, 0)
        self.assertGreater(rejected, 0)

    def test_converted_container_collision_diagnostic(self):
        for annotation, default in (
                ('set[float | str]', '{9007199254740992, 9007199254740993}'),
                ('dict[float | str, int]', '{9007199254740992: 1, 9007199254740993: 2}'),
                ('set[tuple[float]]', '{(9007199254740992,), (9007199254740993,)}'),
                ('list[set[float]] | str', '[{9007199254740992, 9007199254740993}]')):
            with self.subTest(annotation=annotation), self.assertRaisesRegex(
                    ValueError, r'sample.pyi:1:.*collide after runtime conversion.*Use distinct'):
                generate(f'def f(x: {annotation} = {default}) -> None: ...')

    def test_union_default_can_preserve_keys_in_another_arm(self):
        output = generate('from typing import Any\n'
                          'def f(x: set[float] | set[Any] = {9007199254740992, 9007199254740993}) -> None: ...')
        self.assertIn('HostUnion(1, <MontyValue>', output)

    def test_unknown_ast_construct_fails_closed(self):
        class FutureExpression(ast.expr):
            _fields = ()

        lowering = emit.Lowering(dict(name='sample', library='sample.dart', source_path='sample.pyi',
                                      source='def f() -> int: ...', inline=True, form='functions'))
        node = ast.copy_location(FutureExpression(), lowering.tree.body[0])
        with self.assertRaisesRegex(ValueError, r'sample.pyi:1:1:.*FutureExpression'):
            lowering.validate_stub_ast(node)

    def test_rendering_disagreement_fails_generation(self):
        lowering = emit.Lowering(dict(name='sample', library='sample.dart', source_path='sample.pyi',
                                      source='def f() -> int: ...', inline=True, form='functions'))
        unparse = ast.unparse
        with mock.patch.object(emit.ast, 'unparse', side_effect=lambda node:
                               'Unused: TypeAlias = f"bad"' if isinstance(node, ast.Module) else unparse(node)):
            with self.assertRaisesRegex(ValueError, r'generated raw.pyi:.*line 1: interpolated string'):
                emit.presentations(lowering)

    def test_every_presentation_gets_scanned(self):
        lowering = emit.Lowering(dict(name='sample', library='sample.dart', source_path='sample.pyi',
                                      source='def f() -> int: ...', inline=True, form='functions'))
        with mock.patch.object(emit, 'StubScanner', wraps=emit.StubScanner) as scanner:
            artifacts = emit.presentations(lowering)
        self.assertEqual([call.args[0] for call in scanner.call_args_list],
                         [artifacts[suffix] for suffix in ('raw.pyi', 'narrowed.pyi', 'bare.pyi')])


class EmitTest(unittest.TestCase):
    def test_lane_d_generation_is_byte_identical(self):
        driver = Path(__file__).parent / 'fixtures/lane_d_generate.py'
        script = '''
import runpy
import sys
from pathlib import Path
lane = runpy.run_path(sys.argv[1])
lane['generate'](Path(sys.argv[2]))
'''
        with tempfile.TemporaryDirectory() as temporary:
            outputs = []
            for seed in ('1', '2'):
                target = Path(temporary) / seed
                target.mkdir()
                subprocess.run(
                    [sys.executable, '-c', script, str(driver), str(target)],
                    env={**os.environ, 'PYTHONHASHSEED': seed}, check=True,
                    capture_output=True)
                outputs.append({path.name: path.read_bytes()
                                for path in target.iterdir()})
            self.assertEqual(set(outputs[0]), {
                'native_lane_d_test.g.dart', 'raw.pyi', 'narrowed.pyi',
                'bare.pyi', 'declarations.json'})
            self.assertEqual(outputs[0], outputs[1])
            self.assertEqual(
                outputs[0]['native_lane_d_test.g.dart'],
                (driver.parent / 'native_lane_d_test.g.dart').read_bytes())

    def test_sync_handler_rejects_future_signature(self):
        output = generate('def value() -> int: ...')
        self.assertIn('required int Function(HostCall call, _$SampleValueArgs args) $value', output)
        self.assertNotIn('FutureOr', output)

    def test_async_emission_in_inline_and_module_forms(self):
        for inline in (True, False):
            for form in ('functions', 'class'):
                for annotation in ('int', 'list[str]', 'HostOptional[int]'):
                    with self.subTest(inline=inline, form=form, annotation=annotation):
                        output = emit.Lowering(dict(name='sample', library='sample.dart',
                            source_path='sample.pyi', inline=inline, form=form, integers='int',
                            source=f'async def later(value: {annotation}) -> int: ...')).emit()
                        self.assertIn(".bindAsync('later',", output)
                        self.assertIn('required Future<int> Function(HostCall call, _$SampleLaterArgs args)', output)
                        self.assertIn('HostCallableShape(parameters: _$SampleLaterSignature.shape.parameters, '
                                      'result: _$SampleLaterSignature.shape.result, isAsync: true)', output)
                        self.assertNotIn('.bindSync(', output)
                        if form == 'class':
                            self.assertIn('Future<int> later(HostCall call, _$SampleLaterArgs args);', output)

    def test_async_shape_with_supplement(self):
        output = generate('async def later(value: int = ...) -> int: ...')
        self.assertIn('HostCallableShape _$SampleLaterShape(_$SampleSupplement supplement)', output)
        self.assertIn('parameters: _$SampleLaterSignature(supplement).shape.parameters', output)
        self.assertIn('result: _$SampleLaterSignature(supplement).shape.result, isAsync: true', output)
        self.assertIn("_$SampleLaterSignature(supplement).bindAsync('later',", output)

    def test_omittable_requires_whole_non_variadic_parameter(self):
        for annotation in ('HostOptional[int]', 'list[HostOptional[int]]',
                           'dict[str, HostOptional[int]]', 'tuple[HostOptional[int]]',
                           'HostOptional[int] | str', 'Optional[HostOptional[int]]',
                           'HostOptional[HostOptional[int]]'):
            for source in (f'def f() -> {annotation}: ...',
                           f'def f(*value: {annotation}) -> None: ...',
                           f'def f(**value: {annotation}) -> None: ...'):
                with self.subTest(source=source), self.assertRaisesRegex(
                        ValueError, 'HostOptional\\[T\\] requires a whole non-variadic parameter'):
                    generate(source)
        for annotation in ('list[HostOptional[int]]', 'Optional[HostOptional[int]]',
                           'HostOptional[HostOptional[int]]'):
            with self.subTest(annotation=annotation), self.assertRaisesRegex(ValueError, 'whole non-variadic'):
                generate(f'def f(value: {annotation}) -> None: ...')
        with self.assertRaisesRegex(ValueError, 'whole non-variadic'):
            generate('from typing import TypeAlias\nT: TypeAlias = HostOptional[int]\ndef f() -> T: ...')

    def test_normalized_names_and_duplicates(self):
        output = emit.Lowering(dict(name='sample', library='sample.dart',
            source_path='sample.pyi', source='def ﬁ(ﬁ: int) -> int: ...',
            inline=True, form='functions', aliases={'fi': 'value'})).emit()
        self.assertIn("bindSync('fi'", output)
        for source in ('def µ() -> int: ...', 'def café() -> int: ...',
                       'def f(défault: int) -> int: ...'):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'ASCII identifiers.*Rename the Python identifier'):
                generate(source)
        with self.assertRaisesRegex(ValueError, 'duplicate parameter name: x'):
            generate('def f(x: int, x: int) -> int: ...')
        with self.assertRaisesRegex(ValueError, 'ASCII identifiers'):
            generate('def f(µ: int, μ: int) -> int: ...')
        with self.assertRaisesRegex(ValueError, 'MONTY_SYNTAX.*NFKC|invalid function name: None'):
            generate('def Ｎｏｎｅ() -> int: ...')
        with self.assertRaisesRegex(ValueError, 'module name normalizes to'):
            emit.Lowering(dict(name='µ', library='sample.dart', source_path='sample.pyi',
                source='def f() -> int: ...', inline=False))

    def test_classes_require_hand_written_declarations(self):
        with self.assertRaisesRegex(ValueError, 'classes require hand-written declarations'):
            generate('class C: ...')

    def test_overloads_require_hand_written_declarations(self):
        with self.assertRaisesRegex(ValueError, '@overload require hand-written declarations'):
            generate('from typing import overload\n@overload\ndef f(x: int) -> list[int]: ...')

    def test_class_fields_require_hand_written_declarations(self):
        with self.assertRaisesRegex(ValueError, 'classes require hand-written declarations'):
            generate('class C:\n    value: int')


class ScalarDeclarationTest(unittest.TestCase):
    def test_scalar_descriptors_use_runtime_representations(self):
        output = generate("""
from typing import Any
def types(i: int, s: str, b: bool, f: float, raw: bytes,
          empty: None, tagged: Any) -> None: ...
""")
        for typ, descriptor in [('int', 'intValue'), ('String', 'string'),
                                ('bool', 'boolean'), ('double', 'floatValue'),
                                ('Uint8List', 'bytes'), ('()', 'none'),
                                ('MontyValue', 'any')]:
            self.assertIn(f'HostParameter<{typ}>.positionalOrKeyword(', output)
            self.assertIn('HostTypes.' + descriptor, output)
        self.assertIn('.returns(HostTypes.none)', output)
        for obsolete in ('HostAnnotation(', 'HostDeclaration(',
                         'ExternalFunction(', 'BindingCodec', 'BindingSession'):
            self.assertNotIn(obsolete, output)

    def test_parameter_order_and_python_names(self):
        output = generate('def greet(first_name: str, /, count: int, *, loud: bool) -> str: ...')
        expected = ["HostParameter<String>.positionalOnly('first_name', HostTypes.string)",
                    "HostParameter<int>.positionalOrKeyword('count', HostTypes.intValue)",
                    "HostParameter<bool>.keywordOnly('loud', HostTypes.boolean)"]
        self.assertEqual(sorted(expected, key=output.index), expected)
        self.assertIn('final String firstName;', output)
        self.assertIn('const _$SampleGreetArgs(this.firstName, this.count, this.loud);', output)

    def test_integer_policy_applies_to_each_descriptor(self):
        job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                   source='def count(value: int) -> int: ...', inline=True,
                   form='functions', integers={'default': 'BigInt', 'count.value': 'int'})
        output = emit.Lowering(job).emit()
        self.assertIn("HostParameter<int>.positionalOrKeyword('value', HostTypes.intValue)", output)
        self.assertIn('.returns(HostTypes.bigInt)', output)
        self.assertIn('required BigInt Function(', output)
        self.assertNotIn('BindingCodec', output)

    def test_integer_mapping_without_default_uses_bigint(self):
        job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                   source='def count(value: int) -> int: ...', inline=True,
                   form='functions', integers={'count.value': 'int'})
        output = emit.Lowering(job).emit()
        self.assertIn("HostParameter<int>.positionalOrKeyword('value', HostTypes.intValue)", output)
        self.assertIn('.returns(HostTypes.bigInt)', output)

    def test_alias_import_and_docs(self):
        output = generate('from typing import Any as Value\ndef fetch(value: Value) -> bytes:\n    """Return the payload."""\n    ...')
        self.assertIn('final MontyValue value;', output)
        self.assertIn("docstring: 'Return the payload.'", output)
        self.assertIn('.returns(HostTypes.bytes)', output)

    def test_name_collisions_still_fail(self):
        for source in ('def value() -> int: ...\ndef Value() -> int: ...',
                       'def get_value() -> int: ...\ndef getValue() -> int: ...',
                       'def read(first_name: str, firstName: str) -> str: ...'):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'collision'):
                generate(source)

    def test_identifier_policy_covers_aliases_and_ambiguous_scopes(self):
        for form in ('functions', 'class'):
            job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                       source='def to_string(String: str, runtime_type: int, int: int) -> str: ...',
                       inline=True, form=form, integers='int')
            output = emit.Lowering(job).emit()
            for field in ('final String $String;', 'final int $runtimeType;', 'final int $int;'):
                self.assertIn(field, output)
            self.assertIn("positionalOrKeyword('String',", output)
            if form == 'class':
                self.assertIn('String $toString(', output)
        for source in (
                'class A:\n    runtime_type: int\n    runtimeType: int',
                'class Foo: ...\nclass foo: ...',
                'class A:\n    x: int\n    x: int',
                'class FArgs: ...\ndef f() -> list[int]: ...',
                'from typing import overload\n@overload\ndef f(x: str) -> list[int]: ...\n@overload\ndef f(x: bool) -> list[int]: ...\ndef f1() -> list[int]: ...',
                'class C: ...\ndef state() -> int | str: ...'):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'hand-written declarations'):
                generate(source)

    def test_generated_and_policy_names_share_collision_checks(self):
        for alias in ('==', '_$SampleFArgs', '$f'):
            job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                       source='def f() -> str: ...', inline=True, form='class',
                       aliases={'f': alias})
            with self.subTest(alias=alias), self.assertRaisesRegex(ValueError, 'explicit reversible alias'):
                emit.Lowering(job).emit()
        with self.assertRaisesRegex(ValueError, 'supplement member collision.*choose'):
            generate('def a_b(c: int = ...) -> int: ...\ndef a(b_c: int = ...) -> int: ...')
        with self.assertRaisesRegex(ValueError, 'collision.*choose'):
            generate('def f(first_name: int, firstName: int) -> int: ...')
        lowering = emit.Lowering(dict(name='sample', library='sample.dart',
            source_path='sample.pyi', source='', inline=True, form='functions'))
        with self.assertRaisesRegex(ValueError, 'collision.*choose'):
            lowering.checked_output('final class _$ABArgs {}\nfinal class _$ABArgs {}')

    def test_library_jobs_reject_shared_generated_names(self):
        import json
        jobs = [dict(name=name, library='sample.dart', source_path='sample.pyi',
                     source='def f() -> str: ...', inline=True, form='functions')
                for name in ('a_b', 'aB')]
        with tempfile.TemporaryDirectory() as temporary:
            result = subprocess.run([sys.executable, str(Path(emit.__file__).resolve())],
                                    input=json.dumps(dict(jobs=jobs, hashes={})), cwd=temporary,
                                    text=True, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('MONTY_NAME_COLLISION', result.stderr)
            self.assertIn('choose distinct aliases', result.stderr)
            self.assertEqual(list(Path(temporary).iterdir()), [])

    def test_codec_type_names_escape_in_fields(self):
        with self.assertRaisesRegex(ValueError, 'nominal codec sample.T.*Replace.*remove its codec'):
            emit.Lowering(dict(name='sample', library='sample.dart',
                source_path='sample.pyi', source='def f(tiny: T) -> T: ...',
                inline=True, form='functions',
                codecs={'T': {'type': 'tiny', 'member': 'codec'}})).emit()

    def test_no_contract_code_executes(self):
        output = generate('def value() -> int:\n    raise RuntimeError("must not run")')
        self.assertIn('.returns(HostTypes.intValue)', output)
        self.assertNotIn('RuntimeError', output)

    def test_shapes_need_no_callbacks(self):
        output = generate('def value() -> int: ...')
        self.assertIn('final _$SampleValueShape = _$SampleValueSignature.shape;', output)
        self.assertIn('HostSignature.empty().returns(HostTypes.intValue)', output)
        self.assertIn(".bindSync('value'", output)
        self.assertNotIn('ValueDeclaration', output)

    def test_class_form_uses_the_same_callback_contract(self):
        job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                   source='def value(x: int) -> int: ...', inline=True,
                   form='class', integers='int')
        output = emit.Lowering(job).emit()
        self.assertIn('abstract interface class _$SampleHost {', output)
        self.assertIn('int value(HostCall call, _$SampleValueArgs args);', output)
        self.assertNotIn('FutureOr', output)

    def test_empty_surface(self):
        output = generate('')
        self.assertIn('HostBindings _$sampleFunctions() {', output)

    def test_later_surfaces_require_hand_written_declarations(self):
        for source in ('class C: ...', 'from typing import overload\n@overload\ndef value() -> int: ...'):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'hand-written declarations'):
                generate(source)

    def test_public_runtime_consumer(self):
        fixture = Path(__file__).parent / 'fixtures/runtime_consumer'
        result = subprocess.run([sys.executable, str(fixture / 'verify.py')], text=True, capture_output=True)
        if 'SKIP:' in result.stdout and not os.environ.get('MONTY_ANALYSIS_REQUIRE_RUNTIME'):
            self.skipTest(result.stdout)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('PASS: generated and hand-written modules', result.stdout)
        self.assertIn('PASS: clean, ten field mutations, truncation mutation and eleven restored runs', result.stdout)

    def test_object_requires_an_explicit_descriptor(self):
        with self.assertRaisesRegex(ValueError, 'object has no runtime descriptor; use typing.Any'):
            generate('def f(x: object) -> None: ...')

    def test_routing_preserves_context_and_defers_object_validation(self):
        for parameters in ('x: object, items: list[int | str]',
                           'items: list[int | str], x: object'):
            with self.subTest(parameters=parameters):
                lowering = emit.Lowering(dict(
                    name='sample', library='sample.dart', source_path='sample.pyi',
                    source=f'def f({parameters}) -> None: ...',
                    inline=True, form='functions', integers='int'))
                lowering.context = 'unchanged'
                self.assertIsNotNone(lowering.scalar_functions())
                self.assertEqual(lowering.context, 'unchanged')
                with self.assertRaisesRegex(ValueError, 'object has no runtime descriptor'):
                    lowering.emit()
        lowering = emit.Lowering(dict(
            name='sample', library='sample.dart', source_path='sample.pyi',
            source='def f(x: object, y: object) -> object: ...',
            inline=True, form='functions', integers='int'))
        self.assertIsNotNone(lowering.scalar_functions())
        with self.assertRaisesRegex(ValueError, 'sample.pyi:1:10:.*object has no runtime descriptor'):
            lowering.emit()

    def test_registration_boundary_owns_the_holder_interface(self):
        class ShapesOnly(emit.Lowering):
            def emit_scalar_registration(self, entries, base, module_name, module_docs):
                return []

        output = ShapesOnly(dict(
            name='sample', library='sample.dart', source_path='sample.pyi',
            source='def f() -> int: ...', inline=True, form='functions')).emit()
        self.assertIn('final _$SampleFShape = _$SampleFSignature.shape;', output)
        self.assertNotIn('abstract interface class _$SampleDeclaration', output)

    def test_none_callbacks_use_empty_records(self):
        output = generate('def value() -> None: ...')
        self.assertIn('required () Function(HostCall call, _$SampleValueArgs args) $value', output)

    def test_scalar_aliases_preserve_python_names(self):
        job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                   source='def switch(class_: int) -> int: ...', inline=True,
                   form='functions', integers='int', aliases={'switch': 'switchValue', 'class_': 'classValue'})
        output = emit.Lowering(job).emit()
        self.assertIn('required int Function(HostCall call, _$SampleSwitchValueArgs args) $switchValue', output)
        self.assertIn(".bindSync('switch'", output)
        self.assertIn("positionalOrKeyword('class_', HostTypes.intValue)", output)
        self.assertNotIn('BindingSession', output)
        self.assertNotIn('Supplement', output)

    def test_module_names_fail_before_emission(self):
        for name in ('math-tools', '123', 'bad..name', 'tools.def', 'tools.bad-name', 'tools.sub.123'):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'invalid module name.*Use a Python identifier'):
                emit.Lowering(dict(name=name, library='sample.dart', source_path='sample.pyi', source='', inline=False, form='functions'))

    def test_python_keyword_module_name_fails(self):
        with self.assertRaisesRegex(ValueError, 'pubspec.yaml:8:5: MONTY_UNSUPPORTED_SOURCE invalid module name: def.*not a Python keyword'):
            emit.Lowering(dict(name='def', library='sample.dart', source_path='sample.pyi',
                               source='', inline=False, form='functions',
                               option_locations={'name': dict(path='pubspec.yaml', line=8, column=5)}))

    def test_python_keyword_function_name_fails(self):
        # Python normalizes fullwidth identifiers before storing AST names.
        for declaration in ('def', 'async def'):
            with self.subTest(declaration=declaration), self.assertRaisesRegex(
                    ValueError, 'sample.pyi:1:1: MONTY_UNSUPPORTED_SOURCE invalid function name: def.*not a Python keyword'):
                generate(f'{declaration} ｄｅｆ() -> int: ...')

    def test_python_keyword_parameter_name_fails(self):
        for parameters in ('ｄｅｆ: int', 'ｄｅｆ: int, /', '*, ｄｅｆ: int',
                           '*ｄｅｆ: int', '**ｄｅｆ: int', 'ｄｅｆ: int = 1'):
            for declaration in ('def', 'async def'):
                with self.subTest(parameters=parameters, declaration=declaration), self.assertRaisesRegex(
                        ValueError, r'sample.pyi:1:\d+: MONTY_UNSUPPORTED_SOURCE invalid parameter name: def.*not a Python keyword'):
                    generate(f'{declaration} f({parameters}) -> int: ...')

    def test_sandbox_module_name_fails(self):
        for part in emit.SANDBOX_MODULE_NAMES:
            for name in (part, f'tools.{part}', f'tools.{part}.leaf', f'tools.sub.{part}'):
                with self.subTest(name=name), self.assertRaisesRegex(
                        ValueError, 'invalid module name.*Choose a name not provided by the sandbox'):
                    emit.Lowering(dict(name=name, library='sample.dart', source_path='sample.pyi',
                                       source='', inline=False, form='functions'))

    def test_sandbox_names_allow_inline_functions(self):
        for name in emit.SANDBOX_MODULE_NAMES:
            for source in ('def f() -> int: ...', 'def f() -> list[int]: ...'):
                with self.subTest(name=name, source=source):
                    output = emit.Lowering(dict(
                        name=name, library='sample.dart', source_path='sample.pyi',
                        source=source, inline=True, form='functions')).emit()
                    self.assertIn(f'_${name}Functions(', output)

    def test_mixed_library_jobs_fail_without_outputs(self):
        jobs = [dict(name=name, library='sample.dart', source_path='sample.pyi', source=source,
                     inline=True, form='functions') for name, source in
                [('scalar', 'def f() -> int: ...'), ('classes', 'class C: ...')]]
        import json
        with tempfile.TemporaryDirectory() as temporary:
            result = subprocess.run([sys.executable, str(Path(emit.__file__).resolve())],
                                    input=json.dumps(dict(jobs=jobs, hashes={})), cwd=temporary,
                                    text=True, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('classes require hand-written declarations', result.stderr)
            self.assertEqual(list(Path(temporary).iterdir()), [])

    def test_module_metadata_reaches_registration(self):
        output = emit.Lowering(dict(name='tools', library='sample.dart', source_path='sample.pyi',
            source='"""Tools documentation."""\ndef f() -> int: ...', inline=False, form='functions')).emit()
        self.assertIn("ExternalModule.declared('tools'", output)
        self.assertIn("docstring: 'Tools documentation.'", output)

    def test_scalar_goldens(self):
        fixture = Path(__file__).parent / 'fixtures/runtime_consumer'
        source = (fixture / 'surface.pyi').read_text()
        for inline, name in ((True, 'surface'), (False, 'module')):
            with self.subTest(inline=inline):
                job = dict(name=name, library='bin/probe.dart', source=source,
                           source_path='surface.pyi', inline=inline,
                           form='functions', integers='int')
                output = "// GENERATED by hostgen. Do not edit.\npart of 'probe.dart';\n" + emit.Lowering(job).emit() + '\n'
                self.assertEqual(output, (fixture / f'bin/{name}.g.dart').read_text())


class DefaultsDeclarationTest(unittest.TestCase):
    def test_defaults_and_variadics_goldens(self):
        fixture = Path(__file__).parent / 'fixtures/runtime_consumer'
        for inline, name in ((True, 'defaults'), (False, 'defaults_module')):
            with self.subTest(inline=inline):
                job = dict(name=name, library='bin/probe.dart',
                           source=(fixture / 'defaults.pyi').read_text(),
                           source_path='defaults.pyi', inline=inline,
                           form='functions', integers={'default': 'int',
                               'big.value': 'BigInt', 'big.items': 'BigInt',
                               'big.return': 'BigInt'})
                output = "// GENERATED by hostgen. Do not edit.\npart of 'probe.dart';\n" + emit.Lowering(job).emit() + '\n'
                self.assertEqual(output, (fixture / f'bin/{name}.g.dart').read_text())
                self.assertNotIn('BindingSession', output)

    def test_defaults_align_with_parameter_kinds(self):
        output = generate('def f(a: int, b: int = 2, /, c: int = 3, *, d: int, e: int = 4) -> int: ...')
        for name, kind, marker in [('a', 'positionalOnly', None),
                                   ('b', 'positionalOnly', 2),
                                   ('c', 'positionalOrKeyword', 3),
                                   ('d', 'keywordOnly', None),
                                   ('e', 'keywordOnly', 4)]:
            suffix = f', defaultValue: HostDefault<int>.value({marker})' if marker else ''
            self.assertIn(f"HostParameter<int>.{kind}('{name}', HostTypes.intValue{suffix})", output)

    def test_variadics_have_element_descriptors_and_collection_fields(self):
        output = generate('def f(*items: bytes, **options: int) -> None: ...')
        self.assertIn('final List<Uint8List> items;', output)
        self.assertIn('final Map<String, int> options;', output)
        self.assertIn("HostSignature.varArgs('items', HostTypes.bytes)", output)
        self.assertIn(".varKeywords('options', HostTypes.intValue)", output)
        self.assertNotIn('defaultValue:', output)

    def test_bigint_defaults_and_variadics_use_parameter_policy(self):
        output = emit.Lowering(dict(name='sample', library='sample.dart',
            source_path='sample.pyi', inline=True, form='functions',
            source='def f(x: int = 123456789012345678901234567890, *items: int, **options: int) -> int: ...',
            integers={'default': 'BigInt', 'f.options': 'int'})).emit()
        self.assertIn("HostDefault<BigInt>.value(BigInt.parse('123456789012345678901234567890'))", output)
        self.assertIn('final List<BigInt> items;', output)
        self.assertIn('final Map<String, int> options;', output)

    def test_recipe_markers_are_typed_and_pass_through_unchanged(self):
        output = generate('from typing import Any\ndef f(x: int = ..., *, y: Any = {}) -> int: ...')
        self.assertIn('final HostDefault<int> fXDefault;', output)
        self.assertIn('create: () => MontyDict([])', output)
        self.assertIn('defaultValue: supplement.fXDefault', output)
        self.assertNotIn('fXDefault()', output)
        self.assertIn("_$SampleFSignature(supplement).bindSync('f'", output)
        self.assertIn('HostCallableShape _$SampleFShape(_$SampleSupplement supplement)', output)

    def test_invalid_defaults_fail_with_source_locations(self):
        for default, annotation, message in [('None', 'int', 'default does not match'),
                ('"wrong"', 'float', 'default does not match'),
                ('9007199254740993', 'int', 'portable range'),
                ('10' + '0' * 310, 'float', 'must be finite'),
                ('factory()', 'int', 'literal or ellipsis')]:
            with self.subTest(default=default), self.assertRaisesRegex(ValueError, 'sample.pyi:1:.*' + message):
                generate(f'def f(x: {annotation} = {default}) -> int: ...')

    def test_tagged_scalar_defaults(self):
        for default, expression in [('None', 'const MontyNone()'),
                ('False', 'const MontyBool(false)'), ('2', 'const MontyInt(2)'),
                ('1.5', 'const MontyFloat(1.5)'), ('"ok"', "const MontyString('ok')"),
                ('b"x"', 'MontyBytes([120])'),
                ('18446744073709551616', "MontyBigInt(BigInt.parse('18446744073709551616'))")]:
            with self.subTest(default=default):
                self.assertIn(f'HostDefault<MontyValue>.value({expression})',
                              generate(f'from typing import Any\ndef f(x: Any = {default}) -> None: ...'))

    def test_tagged_integer_defaults_use_portable_boundary(self):
        for sign in (-1, 1):
            for magnitude in ((1 << 53) - 1, 1 << 53, (1 << 53) + 1):
                value = sign * magnitude
                with self.subTest(value=value):
                    expression = (f'const MontyInt({value})' if magnitude <= 1 << 53
                                  else f"MontyBigInt(BigInt.parse('{value}'))")
                    output = generate(f'from typing import Any\ndef f(x: Any = {value}) -> None: ...')
                    self.assertIn(f'HostDefault<MontyValue>.value({expression})', output)

    def test_incompatible_recipe_defaults_fail_before_supplements(self):
        for annotation in ('int', 'str', 'bool', 'float', 'bytes', 'None'):
            for default in ('[]', '{}', '{1}', '([],)', '(...,)'):
                with self.subTest(annotation=annotation, default=default):
                    lowering = emit.Lowering(dict(name='sample', library='sample.dart',
                        source_path='sample.pyi', inline=True, form='functions', integers='int',
                        source=f'def f(x: {annotation} = {default}) -> None: ...'))
                    with self.assertRaisesRegex(ValueError,
                            r'sample.pyi:1:.*default does not match .*compatible literal.*annotation'):
                        lowering.emit()
                    self.assertNotIn('fXDefault', lowering.members)

    def test_variadic_names_participate_in_collision_checks(self):
        with self.assertRaisesRegex(ValueError, 'Dart name collision'):
            generate('def f(first_name: int, *firstName: int) -> int: ...')

    def test_numeric_defaults_use_canonical_representations(self):
        for annotation, default, expression in [('int', 'True', 'HostDefault<int>.value(1)'),
                ('float', 'False', 'HostDefault<double>.value(0.0)'),
                ('float', '2', 'HostDefault<double>.value(2.0)'),
                ('float', '1e999', 'HostDefault<double>.value(double.infinity)'),
                ('float', '-1e999', 'HostDefault<double>.value(double.negativeInfinity)')]:
            with self.subTest(annotation=annotation, default=default):
                self.assertIn(expression, generate(f'def f(x: {annotation} = {default}) -> None: ...'))

    def test_nested_mutable_default_uses_a_recipe(self):
        output = generate('from typing import Any\ndef f(x: Any = ([],)) -> None: ...')
        self.assertIn('create: () => MontyTuple([MontyList([])])', output)

    def test_supplement_callback_uses_escaped_factory_parameter(self):
        output = generate('def supplement(x: int = ...) -> int: ...')
        self.assertIn('$supplement(call, _$SampleSupplementArgs(value))', output)

    def test_recipe_names_use_function_and_parameter_aliases(self):
        output = emit.Lowering(dict(name='sample', library='sample.dart',
            source_path='sample.pyi', inline=True, form='functions',
            source='def cafe(default_value: int = ...) -> int: ...',
            aliases={'cafe': 'cafe', 'default_value': 'defaultValue'}, integers='int')).emit()
        self.assertIn('final HostDefault<int> cafeDefaultValueDefault;', output)
        self.assertIn('defaultValue: supplement.cafeDefaultValueDefault', output)

    def test_class_with_variadic_function_requires_hand_written_declarations(self):
        with self.assertRaisesRegex(ValueError, 'classes require hand-written declarations'):
            generate('class C: ...\ndef f(*items: int) -> int: ...')

    def test_default_supplement_name_collisions_fail(self):
        with self.assertRaisesRegex(ValueError, 'supplement member collision.*choose'):
            generate('def f_a(x: int = ...) -> int: ...\ndef f(a_x: int = ...) -> int: ...')


class RecursiveDeclarationTest(unittest.TestCase):
    def test_nested_nullable_uses_one_wrapper(self):
        for annotation in ('Optional[Optional[int]]', 'Optional[int | None]',
                           'Optional[int] | None', 'Union[Optional[int], None]'):
            with self.subTest(annotation=annotation):
                output = generate(f'def f(x: {annotation} = 1) -> {annotation}: ...')
                self.assertIn('final int? x;', output)
                self.assertIn('HostTypes.nullable(HostTypes.intValue)', output)
                self.assertNotIn('HostTypes.nullable(HostTypes.nullable(', output)

    def test_recursive_numeric_bounds(self):
        for annotation, default, message in (
                ('list[int]', '[9007199254740993]', 'portable range'),
                ('set[int]', '{9007199254740993}', 'portable range'),
                ('dict[int, str]', '{9007199254740993: "a"}', 'portable range'),
                ('list[dict[str, tuple[Optional[int]]]]',
                 '[{"a": (9007199254740993,)}]', 'portable range'),
                ('list[float]', '[' + str(10**400) + ']', 'must be finite')):
            with self.subTest(annotation=annotation):
                lowering = emit.Lowering(dict(name='sample', library='sample.dart',
                    source_path='sample.pyi', inline=True, form='functions', integers='int',
                    source=f'def f(x: {annotation} = {default}) -> None: ...'))
                with self.assertRaisesRegex(ValueError, 'sample.pyi:1:.*' + message):
                    lowering.emit()
                self.assertNotIn('fXDefault', lowering.members)
        for policy in ('int', 'BigInt'):
            for value in (-9007199254740992, 9007199254740992):
                output = emit.Lowering(dict(name='sample', library='sample.dart',
                    source_path='sample.pyi', inline=True, form='functions', integers=policy,
                    source=f'def f(x: list[int] = [{value}]) -> None: ...')).emit()
                self.assertIn(f'HostDefault<List<{policy}>>.recipe', output)
        output = emit.Lowering(dict(name='sample', library='sample.dart',
            source_path='sample.pyi', inline=True, form='functions',
            integers={'default': 'int', 'f.x': 'BigInt'},
            source='def f(x: list[int] = [9007199254740993]) -> None: ...')).emit()
        self.assertIn('HostTypes.list(HostTypes.bigInt)', output)

    def test_omittable_ellipsis_default_is_rejected(self):
        with self.assertRaisesRegex(ValueError, r'sample.pyi:1:.*ADR.*Remove = \.\.\.'):
            generate('def f(x: HostOptional[int] = ...) -> None: ...')

    def test_required_positional_after_omittable_is_rejected(self):
        for parameters in ('x: HostOptional[int], y: int',
                           'x: HostOptional[int], /, y: int',
                           'x: HostOptional[int], y: int, /'):
            with self.subTest(parameters=parameters), self.assertRaisesRegex(
                    ValueError, r'sample.pyi:1:.*required positional.*keyword-only'):
                generate(f'def f({parameters}) -> None: ...')
        for parameters in ('x: HostOptional[int], *, y: int',
                           'y: int, x: HostOptional[int]'):
            self.assertIn('HostTypes.omittable', generate(f'def f({parameters}) -> None: ...'))

    def test_bare_tuple_requires_explicit_elements(self):
        for annotation in ('tuple', 'list[tuple]'):
            with self.subTest(annotation=annotation), self.assertRaisesRegex(
                    ValueError, r'sample.pyi:1:.*bare tuple.*tuple\[\(\)\].*tuple\[int, str\]'):
                generate(f'def f() -> {annotation}: ...')

    def test_literal_text_does_not_require_supplement(self):
        for annotation in ("Literal['supplement.x', '(']", "Literal['supplement.x'] | int",
                           "list[Literal['supplement.x']]", "tuple[Literal['supplement.x']]",
                           "dict[str, Literal['supplement.x']]", "Optional[Literal['supplement.x']]"):
            for source in (f'def value(x: {annotation}) -> None: ...',
                           f'def value() -> {annotation}: ...'):
                with self.subTest(source=source):
                    output = generate('from typing import Literal, Optional\n' + source)
                    self.assertNotIn('Supplement', output)
                    self.assertIn('final _$SampleValueSignature =', output)

    def test_union_runtime_descriptors(self):
        for annotation in ('int | str', 'Union[int, str]', 'typing.Union[int, str]',
                           'U[int, str]', 'Union[int, Union[str, bytes]]',
                           'list[int] | set[str]', 'list[int] | list[str]',
                           'Literal[1, 2] | Literal["a", "b"]',
                           'int | bool', 'int | float', 'int | int', 'Any | int'):
            with self.subTest(annotation=annotation):
                output = generate('from typing import Union as U\n' +
                                  f'def f(value: {annotation}) -> {annotation}: ...')
                self.assertIn('final HostUnion value;', output)
                self.assertIn('HostTypes.union([', output)
                self.assertNotIn('BindingCodec', output)
                self.assertNotIn('sealed class', output)

    def test_union_none_is_nullable(self):
        for annotation in ('int | str | None', 'None | int | str',
                           'Optional[int | str]', 'Union[int, str, None]',
                           'Union[Optional[int], str]', 'Optional[Optional[int | str]]'):
            with self.subTest(annotation=annotation):
                output = generate(f'def f(value: {annotation} = None) -> {annotation}: ...')
                self.assertIn('final HostUnion? value;', output)
                self.assertIn('HostTypes.nullable(HostTypes.union([HostTypes.intValue, HostTypes.string]))', output)
                self.assertIn('HostDefault<HostUnion?>.value(null)', output)
                self.assertNotIn('HostTypes.none', output)

    def test_union_defaults_validate_each_arm(self):
        cases = [('int | str', '"a"', "HostUnion(1, 'a')"),
                 ('Literal[1] | Literal[2]', '2', 'HostUnion(1, 2)'),
                 ('int | bool', 'True', 'HostUnion(1, true)'),
                 ('float | int', '1', 'HostUnion(1, 1)'),
                 ('float | int', 'True', 'HostUnion(0, 1.0)'),
                 ('int | int', '1', 'HostUnion(0, 1)'),
                 ('Any | bool', 'True', 'HostUnion(1, true)'),
                 ('int | Literal[True]', 'True', 'HostUnion(1, true)'),
                 ('Literal[2] | float', '1', 'HostUnion(1, 1.0)'),
                 ('Optional[int | str]', '"a"', "HostUnion(1, 'a')"),
                 ('int | Any', '(1,)', 'HostUnion(1, MontyTuple([const MontyInt(1)]))')]
        for annotation, default, expected in cases:
            with self.subTest(annotation=annotation):
                self.assertIn(expected, generate(f'def f(value: {annotation} = {default}) -> None: ...'))
        for annotation, default in [('int | str', '[]'),
                ('Literal[1] | Literal[2]', '3'), ('int | str', 'None'),
                ('list[int] | set[str]', '["bad"]'),
                ('int | str', '9007199254740993'),
                ('list[int | str]', '[1, []]')]:
            with self.subTest(annotation=annotation), self.assertRaisesRegex(ValueError, 'union default matches no arm'):
                generate(f'def f(value: {annotation} = {default}) -> None: ...')
        output = generate('def f(value: list[int] | set[str] = []) -> None: ...')
        self.assertIn('create: () => HostUnion(0, <int>[])', output)

    def test_optional_requires_one_type(self):
        with self.assertRaisesRegex(ValueError, 'Optional requires one type'):
            generate('def f() -> Optional[int, str]: ...')

    def test_empty_union_fails_at_generation(self):
        for annotation in ('Union[()]', 'Union[int, Union[()]]', 'Optional[Union[()]]',
                           'int | Union[()]', 'list[int | Union[()]]',
                           'dict[str, Union[()] | int]', 'int | U[()]'):
            with self.subTest(annotation=annotation), self.assertRaisesRegex(ValueError, 'union must be nonempty.*at least one arm'):
                generate(f'from typing import Union as U\ndef f() -> {annotation}: ...')

    def test_top_level_values_are_not_type_aliases(self):
        for source in ("VERSION: str = '1.0'\ndef f() -> str: ...",
                       'X: int\ndef f(value: X) -> None: ...',
                       'X: int = 1\ndef f(value: X) -> None: ...'):
            with self.subTest(source=source), self.assertRaisesRegex(
                    ValueError, r'sample.pyi:1:.*top-level annotated values.*Remove.*TypeAlias'):
                generate(source)

    def test_explicit_type_aliases(self):
        for imports, marker in (('from typing import TypeAlias', 'TypeAlias'),
                                ('from typing import TypeAlias as TA', 'TA'),
                                ('import typing as t', 't.TypeAlias')):
            with self.subTest(marker=marker):
                output = generate(f'{imports}\nX: {marker} = int | str\ndef f(value: X) -> X: ...')
                self.assertIn('final HostUnion value;', output)
        with self.assertRaisesRegex(ValueError, 'type alias requires a value.*TypeAlias = T'):
            generate('from typing import TypeAlias\nX: TypeAlias\ndef f(value: X) -> None: ...')

    def test_scanner_forms(self):
        source = ('"module " "docs"\nfrom typing import TypeAlias, Literal\n'
                  'Count: TypeAlias = int\n'
                  'def f(value: Count) -> Literal["a" "b"]:\n'
                  '    "function " "docs"\n    raise RuntimeError("unused")')
        lowering = emit.Lowering(dict(name='sample', library='sample.dart', source_path='sample.pyi',
                                      source=source, inline=True, form='functions'))
        lowering.emit()
        artifacts = emit.presentations(lowering)
        for suffix in ('raw.pyi', 'narrowed.pyi', 'bare.pyi'):
            text = artifacts[suffix]
            self.assertNotIn('raise', text)
            self.assertIn('function docs', text)
            ast.parse(text)
        self.assertIn("Literal['ab']", artifacts['raw.pyi'])
        for name in ('type', 'match', 'case', '_'):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'cannot classify type alias.*Rename'):
                generate(f'from typing import TypeAlias\n{name}: TypeAlias = int\ndef f() -> int: ...')
        for source in ('type T = int', 'type T[A] = list[A]'):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'Use Name: TypeAlias = T'):
                generate(source + '\ndef f() -> int: ...')
        for source in ('type T = U = int', 'type T =', '"a" b"b"',
                       'async class C: ...', 'async if True: ...', 'import (typing)',
                       'from typing import [Any]', 'True = 1', 'def = 1'):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'MONTY_SYNTAX'):
                generate(source)
        for source in ('import typing as 𝒅𝒆𝒇\ndef f() -> int: ...',
                       'from typing import Any as 𝒅𝒆𝒇\ndef f() -> int: ...'):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'invalid import binding.*Rename'):
                generate(source)

    def test_h6_annotation_rejections(self):
        for annotation in ('None | None', 'Optional[None]', 'Union[None, None]'):
            with self.subTest(annotation=annotation), self.assertRaisesRegex(ValueError, 'None-only unions.*Use None'):
                generate(f'def f() -> {annotation}: ...')
        with self.assertRaisesRegex(ValueError, '4300 decimal digits.*Use int'):
            generate('def f() -> Literal[0x' + 'f' * 3600 + ']: ...')
        for name, annotation in (('int', 'int'), ('list', 'list[str]'),
                                 ('Any', 'Any'), ('Literal', 'Literal[1]')):
            job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                       source=f'def {name}() -> None: ...\ndef f() -> {annotation}: ...',
                       inline=False, form='functions')
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'shadows a declared annotation.*Rename'):
                emit.Lowering(job).emit()

    def test_rendered_annotation_names(self):
        cases = [('float', 'Literal[1e999]'), ('float', 'list[Literal[-1e999]]'),
                 ('str', 'dict[int, str | None]'), ('Any', 'Any'),
                 ('Optional', 'Optional[int]'), ('Literal', 'Literal["int"]')]
        for name, annotation in cases:
            job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                source='from typing import Any, Literal, Optional, TypeAlias\n' +
                       f'def {name}() -> None: ...\nT: TypeAlias = {annotation}\n' +
                       'def f(x: T) -> None: ...', inline=False, form='functions')
            with self.subTest(name=name), self.assertRaisesRegex(
                    ValueError, 'shadows a declared annotation.*Rename'):
                emit.Lowering(job).emit()
        for declaration in ('float: TypeAlias = int', 'import math as float',
                            'from typing import Any as float'):
            with self.subTest(declaration=declaration), self.assertRaisesRegex(ValueError, 'name float shadows.*Rename'):
                emit.Lowering(dict(name='sample', library='sample.dart', source_path='sample.pyi',
                    source='from typing import Literal, TypeAlias\n' + declaration + '\n'
                           'def f(x: Literal[1e999]) -> None: ...', inline=False, form='functions')).emit()
        lowering = emit.Lowering(dict(name='sample', library='sample.dart', source_path='sample.pyi',
            source='from typing import Literal\ndef f(x: Literal[1e999]) -> None: ...',
            inline=False, form='functions'))
        self.assertIn('double.infinity', lowering.emit())
        self.assertEqual(lowering.annotation_names(ast.parse('Literal[None]', mode='eval').body),
                         {'Literal', 'None'})
        self.assertEqual(lowering.annotation_names(ast.parse('Literal["float"]', mode='eval').body),
                         {'Literal'})
        literal = lowering.tree.body[1].args.args[0].annotation.slice
        literal.value = float('nan')
        with self.assertRaisesRegex(ValueError, 'NaN literals.*Use float'):
            lowering.emit()

    def test_nominal_codec_supplements(self):
        for inline in (True, False):
            for form in ('functions', 'class'):
                for annotation in ('Token', 'list[Token | str]', 'Optional[Token]',
                                   'dict[str, Token]', 'Token | str'):
                    job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                        source=f'def f(value: {annotation}) -> Token: ...',
                        inline=inline, form=form,
                        codecs={'Token': {'type': 'Token', 'member': 'codec'}})
                    with self.subTest(inline=inline, form=form, annotation=annotation), self.assertRaisesRegex(
                            ValueError, r'sample.pyi:1:.*nominal codec sample.Token.*Replace.*remove its codec'):
                        emit.Lowering(job).emit()

    def test_nominal_defaults_require_recipes(self):
        for default in ('None', '1', '"payload"', '[]', '...'):
            with self.subTest(default=default), self.assertRaisesRegex(ValueError, 'nominal codec sample.Token'):
                emit.Lowering(dict(name='sample', library='sample.dart', source_path='sample.pyi',
                    source=f'def f(value: Token = {default}) -> None: ...', inline=True,
                    form='functions', codecs={'Token': {'type': 'Token', 'member': 'codec'}})).emit()

    def test_nominal_recursive_defaults_and_names(self):
        for annotation, default in (('Token | str', '"ok"'), ('Optional[Token]', 'None'),
                                    ('list[Token]', '[]'), ('dict[str, Token]', '{}')):
            with self.subTest(annotation=annotation), self.assertRaisesRegex(ValueError, 'nominal codec sample.Token'):
                emit.Lowering(dict(name='sample', library='sample.dart', source_path='sample.pyi',
                    source=f'def f(value: {annotation} = {default}) -> None: ...',
                    inline=True, form='functions',
                    codecs={'Token': {'type': 'Token', 'member': 'codec'}})).emit()

    def test_imported_nominal_identity_and_dependency(self):
        with tempfile.TemporaryDirectory() as temporary:
            dependency = Path(temporary) / 'models.pyi'
            dependency.write_text('class Token: ...')
            job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                source='from models import Token as T\ndef f() -> T: ...', inline=True,
                form='functions', codecs={'T': {'type': 'Token', 'member': 'codec'}},
                dependencies={'models': str(dependency)})
            with self.assertRaisesRegex(ValueError, 'nominal codec models.Token'):
                emit.Lowering(job).emit()
            job['dependencies'] = {}
            with self.assertRaisesRegex(ValueError, 'unresolved dependency models.Token'):
                emit.Lowering(job).emit()

    def test_dotted_nominal_identity_and_dependency(self):
        with tempfile.TemporaryDirectory() as temporary:
            dependency = Path(temporary) / 'models.pyi'
            dependency.write_text('class Token: ...')
            for module in ('left', 'right', 'models', 'package.models'):
                for statement, annotation in ((f'import {module} as models', 'models.Token'),
                                               (f'import {module}', f'{module}.Token')):
                    job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                        source=f'{statement}\ndef f() -> {annotation}: ...', inline=True,
                        form='functions', codecs={annotation: {'type': 'Token', 'member': 'codec'}},
                        dependencies={module: str(dependency)})
                    with self.subTest(module=module, statement=statement):
                        with self.assertRaisesRegex(ValueError, f'nominal codec {module}.Token'):
                            emit.Lowering(job).emit()
                        for dependencies in ({}, {module: str(dependency)}):
                            dependency.write_text('class Other: ...')
                            job['dependencies'] = dependencies
                            with self.assertRaisesRegex(ValueError, f'unresolved dependency {module}.Token'):
                                emit.Lowering(job).emit()
                        dependency.write_text('class Token: ...')

    def test_union_goldens(self):
        fixture = Path(__file__).parent / 'fixtures/runtime_consumer'
        for inline, name, form in ((True, 'unions', 'functions'), (False, 'unions_module', 'class')):
            with self.subTest(inline=inline):
                output = emit.Lowering(dict(name=name, library='bin/probe.dart',
                    source=(fixture / 'unions.pyi').read_text(), source_path='unions.pyi',
                    inline=inline, form=form, integers='int',
                    codecs={})).emit()
                self.assertEqual("// GENERATED by hostgen. Do not edit.\npart of 'probe.dart';\n" + output + '\n',
                                 (fixture / f'bin/{name}.g.dart').read_text())

    def test_type_goldens(self):
        fixture = Path(__file__).parent / 'fixtures/runtime_consumer'
        for inline, name in ((True, 'types'), (False, 'types_module')):
            with self.subTest(inline=inline):
                output = emit.Lowering(dict(name=name, library='bin/probe.dart',
                    source=(fixture / 'types.pyi').read_text(), source_path='types.pyi',
                    inline=inline, form='functions', integers='int')).emit()
                self.assertEqual("// GENERATED by hostgen. Do not edit.\npart of 'probe.dart';\n" + output + '\n',
                                 (fixture / f'bin/{name}.g.dart').read_text())
                self.assertNotIn('BindingSession', output)

    def test_nullable_forms_and_aliases(self):
        for annotation in ('Optional[list[int]]', 'list[int] | None',
                           'None | list[int]', 'Union[None, list[int]]',
                           'typing.Optional[list[int]]', 'O[list[int]]'):
            with self.subTest(annotation=annotation):
                output = generate('from typing import Optional as O\n' +
                                  f'def f(x: {annotation} = None) -> {annotation}: ...')
                self.assertIn('final List<int>? x;', output)
                self.assertIn('HostTypes.nullable(HostTypes.list(HostTypes.intValue))', output)
                self.assertIn('HostDefault<List<int>?>.value(null)', output)

    def test_nullable_scalar_defaults(self):
        for annotation, default, expression in [('int', '2', '2'),
                ('bool', 'False', 'false'), ('str', '"a"', "'a'")]:
            output = generate(f'def f(x: {annotation} | None = {default}) -> None: ...')
            typ = {'int': 'int', 'bool': 'bool', 'str': 'String'}[annotation]
            self.assertIn(f'HostDefault<{typ}?>.value({expression})', output)

    def test_literals_preserve_base_and_integer_policy(self):
        for annotation, descriptor in [('Literal[1, 2]', 'HostTypes.intValue'),
                ('Literal[True, False]', 'HostTypes.boolean'),
                ('Literal["a", "b"]', 'HostTypes.string')]:
            with self.subTest(annotation=annotation):
                self.assertIn('HostTypes.literal(' + descriptor,
                              generate(f'def f() -> {annotation}: ...'))
        output = emit.Lowering(dict(name='sample', library='sample.dart',
            source_path='sample.pyi', source='def f() -> Literal[1, 2]: ...',
            inline=True, form='functions', integers='BigInt')).emit()
        self.assertIn("HostTypes.literal(HostTypes.bigInt, [BigInt.parse('1'), BigInt.parse('2')])", output)

    def test_adr_constraints_reject_with_supported_shapes(self):
        for annotation, message in [('Literal[1, "a"]', 'one scalar base.*Literal'),
                ('Literal[True, 1]', 'one scalar base.*Literal'),
                ('tuple[int, ...]', 'fixed tuple.*list'),
                ('list[tuple[str, ...]]', 'fixed tuple.*list'),
                ('Optional[Literal[1, "a"]]', 'one scalar base.*Literal')]:
            with self.subTest(annotation=annotation), self.assertRaisesRegex(
                    ValueError, 'sample.pyi:1:.*ADR.*' + message):
                generate(f'def f() -> {annotation}: ...')

    def test_adr_errors_survive_deferred_routing(self):
        for annotation in ('Literal[1, "a"]', 'tuple[int, ...]'):
            with self.subTest(annotation=annotation), self.assertRaisesRegex(ValueError, 'ADR'):
                generate(f'def f(x: int | str) -> {annotation}: ...')

    def test_nullable_literal_default_checks_membership(self):
        with self.assertRaisesRegex(ValueError, 'declared Literal value'):
            generate('def f(x: Optional[Literal[1, 2]] = 3) -> None: ...')
        self.assertIn('HostDefault<int?>.value(2)',
                      generate('def f(x: Optional[Literal[1, 2]] = 2) -> None: ...'))

    def test_none_defaults_require_nullable_annotations(self):
        for annotation in ('list[int]', 'set[str]', 'dict[int, str]',
                           'tuple[()]', 'Literal[1]', 'HostOptional[int]'):
            with self.subTest(annotation=annotation), self.assertRaisesRegex(
                    ValueError, r'sample.pyi:1:.*Use Optional\[T\] or T \| None'):
                generate(f'def f(x: {annotation} = None) -> None: ...')

    def test_literal_defaults_require_a_declared_value(self):
        with self.assertRaisesRegex(ValueError, 'declared Literal value'):
            generate('def f(x: Literal[1, 2] = 3) -> None: ...')

    def test_container_defaults_use_typed_recipes(self):
        for annotation, default, typ in [('list[int]', '[1]', 'List<int>'),
                ('set[bool]', '{True}', 'Set<bool>'),
                ('dict[int, str]', '{1: "a"}', 'Map<int, String>'),
                ('tuple[int, str]', '(1, "a")', 'List<Object?>'),
                ('tuple[()]', '()', 'List<Object?>'),
                ('Optional[list[int]]', '[1]', 'List<int>?')]:
            with self.subTest(annotation=annotation):
                output = generate(f'def f(x: {annotation} = {default}) -> None: ...')
                self.assertIn(f'HostDefault<{typ}>.recipe', output)
                self.assertNotIn('supplement.fXDefault', output)
                self.assertNotIn('HostDefault<' + typ + '>.value', output)

    def test_literal_mutations_change_generated_defaults(self):
        for annotation, first, second in (
                ('list[int]', '[1]', '[2]'), ('set[str]', '{"a"}', '{"b"}'),
                ('dict[int, str]', '{1: "a"}', '{2: "b"}'),
                ('tuple[int, Any | None]', '(1, None)', '(2, "a")'),
                ('Optional[tuple[Any | None]]', '(None,)', '(1,)'),
                ('list[float]', '[1e999]', '[-1e999]'),
                ('Any', '([1],)', '([2],)')):
            outputs = [generate(f'def f(x: {annotation} = {value}) -> None: ...')
                       for value in (first, second)]
            with self.subTest(annotation=annotation):
                self.assertNotEqual(*outputs)
                self.assertTrue(all('create: () =>' in output for output in outputs))

    def test_recursive_defaults_reject_mismatches_before_supplements(self):
        cases = [
            ('list[int]', '["a"]'),
            ('int | None', '"a"'),
            ('Optional[list[int]]', '["a"]'),
            ('list[int]', '(1,)'),
            ('set[int]', '{"a"}'),
            ('dict[int, str]', '{"a": "b"}'),
            ('dict[int, str]', '{1: 2}'),
            ('tuple[int, str]', '(1, 2)'),
            ('tuple[int, str]', '(1,)'),
            ('tuple[()]', '(1,)'),
            ('list[dict[str, tuple[int, bool]]]', '[{"a": (1, 2)}]'),
            ('list[Literal[1, 2]]', '[3]'),
            ('list[Literal[1, 2]]', '[True]'),
            ('list[int]', '[...]'),
            ('HostOptional[int]', '1'),
        ]
        for annotation, default in cases:
            with self.subTest(annotation=annotation, default=default):
                lowering = emit.Lowering(dict(name='sample', library='sample.dart',
                    source_path='sample.pyi', inline=True, form='functions', integers='int',
                    source=f'def f(x: {annotation} = {default}) -> None: ...'))
                with self.assertRaisesRegex(ValueError,
                        r'sample.pyi:1:.*(default does not match|declared Literal value)'):
                    lowering.emit()
                self.assertNotIn('fXDefault', lowering.members)

    def test_recursive_defaults_accept_matching_values(self):
        for annotation, default in [
                ('list[int]', '[1]'),
                ('int | None', 'None'),
                ('Optional[Literal[1, 2]]', 'None'),
                ('Literal[None]', 'None'),
                ('list[int | None]', '[1, None]'),
                ('list[Literal[1, 2]]', '[1, 2]'),
                ('list[dict[str, tuple[int, bool]]]', '[{"a": (1, True)}]'),
                ('dict[int, list[str]]', '{1: ["a"]}'),
                ('list[Any]', '[1, "a", None, ...]'),
                ('list[int]', '[]'),
                ('set[str]', 'set()'),
                ('dict[int, str]', '{}')]:
            with self.subTest(annotation=annotation, default=default):
                self.assertIn('defaultValue:',
                              generate(f'def f(x: {annotation} = {default}) -> None: ...'))

    def test_omission_and_null_have_distinct_representations(self):
        output = generate('def f(*, x: HostOptional[Optional[list[int]]]) -> bool: ...')
        self.assertIn('final HostOptional<List<int>?> x;', output)
        self.assertIn('HostTypes.omittable(HostTypes.nullable(HostTypes.list(HostTypes.intValue)))', output)
        self.assertNotIn('defaultValue:', output)

    def test_recursive_routing_has_no_side_effects(self):
        for annotation in ('dict[int, list[tuple[str, set[bool]]]]',
                           'Optional[list[Literal[1, 2]]]', 'Literal[1, "a"]',
                           'tuple[int, ...]', 'list[int | str]'):
            lowering = emit.Lowering(dict(name='sample', library='sample.dart',
                source_path='sample.pyi', source=f'def f(x: {annotation}) -> None: ...',
                inline=True, form='functions', integers='int'))
            lowering.context = 'unchanged'
            snapshot = (dict(lowering.members), dict(lowering.identifier_scopes))
            selected = lowering.scalar_functions()
            self.assertEqual(lowering.context, 'unchanged')
            self.assertEqual(snapshot, (lowering.members, lowering.identifier_scopes))
            self.assertIsNotNone(selected)

if __name__ == '__main__':
    unittest.main()


class H5RegistrationTest(unittest.TestCase):
    def test_agreement_probes_follow_runtime_conversion(self):
        job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                   source='def f(count: int, /, label: str, *, items: list[int] = [1], maybe: int | None = None) -> None: ...',
                   inline=True, form='functions', integers='int')
        rows = emit.agreement_probes(job)['probes']
        by_case = {(row['parameter'], row['case']): row for row in rows}
        self.assertEqual(by_case['count', 'bool-for-int']['expected'], 'accepted')
        for boundary in (-9007199254740992, 9007199254740992, -9007199254740993, 9007199254740993):
            self.assertEqual(by_case['count', f'integer-{boundary}']['expected'],
                             'accepted' if abs(boundary) <= 2**53 else 'TypeError')
        self.assertEqual(by_case['maybe', 'none']['expected'], 'accepted')
        self.assertEqual(by_case['count', 'none']['expected'], 'TypeError')
        self.assertEqual(by_case['items', 'default']['expected'], 'accepted')
        self.assertIn('items=[1]', by_case['items', 'declared']['call'])
        for row in rows:
            self.assertNotIn('count=', row['call'])
            if row['parameter'] != 'label':
                self.assertIn("label='x'", row['call'])
            ast.parse(row['call'])
        job['integers'] = 'BigInt'
        self.assertTrue(all(row['expected'] == 'accepted' for row in emit.agreement_probes(job)['probes']
                            if row['case'].startswith('integer-')))
        job['source'] = 'async def f() -> int: ...'
        rows = emit.agreement_probes(job)['probes']
        self.assertTrue(rows)
        self.assertTrue(all(row['async'] for row in rows))
        self.assertTrue(all(row['call'].startswith('f(') for row in rows))
        self.assertTrue(all('await' not in row['call'] for row in rows))

    def test_module_paths_and_dart_keywords(self):
        for name in ('set', 'type', 'sync', '_internal', 'tools.nested',
                     '__main__', 'builtins', '__future__', '_'):
            output = emit.Lowering(dict(name=name, library='sample.dart', source_path='sample.pyi',
                source='def f() -> int: ...', inline=False, form='functions',
                aliases={'_': 'underscore'})).emit()
            self.assertIn(f"ExternalModule.declared('{name}'", output)

    def test_private_and_alias_names_match_registered_names(self):
        output = generate('from typing import TypeAlias\nCount: TypeAlias = int\ndef _private(x: Count) -> int: ...')
        self.assertIn(".bindSync('_private'", output)

    def test_module_exports_match_presentations(self):
        for name in ('tools', 'tools._nested', '_tools._nested.leaf'):
            job = dict(name=name, library='sample.dart', source_path='sample.pyi',
                       source='def _hidden(x: int) -> int: ...\ndef visible() -> str: ...',
                       inline=False, form='functions')
            lowering = emit.Lowering(job)
            output = lowering.emit()
            self.assertIn("all: ['_hidden', 'visible']", output)
            for part in name.split('.')[1:]:
                if part.startswith('_'):
                    self.assertIn(f"all: ['{part}']", output)
            artifacts = emit.presentations(lowering)
            self.assertEqual([n.name for n in ast.parse(artifacts['raw.pyi']).body],
                             ['_hidden', 'visible'])
            self.assertEqual([row['name'] for row in json.loads(artifacts['declarations.json'])['declarations']],
                             ['_hidden', 'visible'])

    def test_module_export_metadata_cannot_hide_declarations(self):
        for name, source in (('tools', 'def __all__() -> int: ...'),
                             ('tools.__all__', ''), ('tools.__all__.leaf', '')):
            with self.subTest(name=name, source=source), self.assertRaisesRegex(
                    ValueError, '__all__ is reserved.*Rename'):
                emit.Lowering(dict(name=name, source=source, source_path='sample.pyi',
                    library='sample.dart', inline=False, form='functions')).emit()

    def test_inline_builtins_require_module_registration(self):
        for name in ('AssertionError', 'int', 'set', 'print'):
            with self.subTest(name=name), self.assertRaisesRegex(
                    ValueError, 'shadows a Python builtin.*Use module registration or rename'):
                generate(f'def {name}(x: int) -> int: ...')

    def test_module_statements_require_hand_written_declarations(self):
        for source in ('from helpers import exported', '__all__ = ["f"]', 'version: int = 1'):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'hand-written|unsupported'):
                generate(source)
