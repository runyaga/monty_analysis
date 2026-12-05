"""Regressions for asynchronous handler lowering and class exposure."""
import importlib.util
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SPEC = importlib.util.spec_from_file_location(
    'hostgen_emit', Path(__file__).parents[1] / 'lib/src/hostgen/emit.py')
emit = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(emit)


def generate(source):
    return emit.Lowering(dict(name='sample', library='lib/sample.dart',
                              source=source, source_path='sample.pyi',
                              inline=True, form='functions', integers='int')).emit()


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
        output = generate('def value() -> int: ...\nasync def later() -> int: ...')
        self.assertIn('required int Function(_$SampleValueArgs args) value', output)
        self.assertNotIn('FutureOr', output)
        self.assertIn('required Future<int> Function(_$SampleLaterArgs args) later', output)

    def test_class_callbacks_await_in_async_closures(self):
        output = generate('''
class Counter:
    @classmethod
    def label(cls) -> str: ...
    @staticmethod
    def twice(value: int) -> int: ...
    @property
    def current(self) -> int: ...
    def add(self) -> int: ...
    @classmethod
    async def later(cls) -> list[int]: ...
''')
        self.assertIn("'label': (p, k) => _$encodeMember(counterLabel", output)
        self.assertIn("'twice': (p, k) => _$encodeMember(counterTwice", output)
        self.assertIn("'current': (self) => _$encodeMember(counterCurrent", output)
        self.assertIn("'add': (self, p, k) => _$encodeMember(counterAdd", output)
        self.assertIn("'later': (p, k) async =>", output)
        self.assertIn('if (result is Future<T>) return (() async => encode(await result))();', output)
        self.assertIn('required FutureOr<String> Function(HostClass<_$SampleCounter>', output)

    def test_container_result_is_awaited_before_conversion(self):
        output = generate('''
def values() -> list[list[int]]: ...
async def mapping() -> dict[str, list[int]]: ...
from typing import overload
@overload
def choose(value: str) -> list[str]: ...
@overload
def choose(value: bool) -> list[str]: ...
class Counter:
    @staticmethod
    async def items() -> list[int]: ...
''')
        for handler in ('values', 'choose1', 'choose2', 'counterItems'):
            self.assertRegex(output, r'\(await ' + handler + r'\([^\n]+\)\)\.map\(')
        self.assertRegex(output, r'\(await mapping\([^\n]+\)\)\.entries')

    def test_instance_eager_fields_stay_off_class_policy(self):
        output = generate('''
class Restricted:
    __monty_exposure__ = {'init': False, 'eager_attrs': ['eager'],
                          'lazy_attrs': [], 'allowed_methods': []}
    eager: int
    hidden: int
''')
        self.assertIn('policies: ExposurePolicies(eagerAttrs: const ExposurePolicy.none(),', output)
        self.assertIn("instancePolicies: ExposurePolicies(eagerAttrs: ExposurePolicy.named(['eager']),", output)
        self.assertIn("'eager': (self) =>", output)
        self.assertNotIn("'hidden': (self) =>", output)


class ScalarDeclarationTest(unittest.TestCase):
    def test_scalar_descriptors_use_runtime_representations(self):
        output = generate("""
from typing import Any
def types(i: int, s: str, b: bool, f: float, raw: bytes,
          empty: None, tagged: Any, opaque: object) -> None: ...
""")
        for typ, descriptor in [('int', 'intValue'), ('String', 'string'),
                                ('bool', 'boolean'), ('double', 'floatValue'),
                                ('Uint8List', 'bytes'), ('()', 'none'),
                                ('MontyValue', 'any')]:
            self.assertIn(f'HostParameter<{typ}>.positionalOrKeyword(', output)
            self.assertIn('HostTypes.' + descriptor, output)
        self.assertIn('result: HostTypes.none', output)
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
        self.assertIn('result: HostTypes.bigInt', output)
        self.assertIn('required BigInt Function(', output)
        self.assertNotIn('BindingCodec', output)

    def test_alias_import_and_docs(self):
        output = generate("""
from typing import Any as Value
async def fetch(value: Value) -> bytes:
    \"\"\"Return the payload.\"\"\"
    ...
""")
        self.assertIn('final MontyValue value;', output)
        self.assertIn("String? get docs => 'Return the payload.';", output)
        self.assertIn('result: HostTypes.bytes', output)
        self.assertIn('isAsync: true', output)
        self.assertIn('required Future<Uint8List> Function(', output)

    def test_name_collisions_still_fail(self):
        for source in ('def value() -> int: ...\ndef Value() -> int: ...',
                       'def get_value() -> int: ...\ndef getValue() -> int: ...',
                       'def read(first_name: str, firstName: str) -> str: ...'):
            with self.subTest(source=source), self.assertRaisesRegex(ValueError, 'collision'):
                generate(source)

    def test_no_contract_code_executes(self):
        output = generate('def value() -> int:\n    raise RuntimeError("must not run")')
        self.assertIn('result: HostTypes.intValue', output)
        self.assertNotIn('RuntimeError', output)

    def test_shapes_need_no_callbacks(self):
        output = generate('def value() -> int: ...')
        self.assertIn('final _$SampleValueShape = HostCallableShape(', output)
        self.assertIn('HostCallableShape get shape => _$SampleValueShape;', output)
        self.assertIn('const _$SampleValueDeclaration(this.callback);', output)

    def test_class_form_uses_the_same_callback_contract(self):
        job = dict(name='sample', library='sample.dart', source_path='sample.pyi',
                   source='def value(x: int) -> int: ...', inline=True,
                   form='class', integers='int')
        output = emit.Lowering(job).emit()
        self.assertIn('abstract interface class _$SampleHost {', output)
        self.assertIn('int value(_$SampleValueArgs args);', output)
        self.assertNotIn('FutureOr', output)

    def test_empty_surface(self):
        output = generate('')
        self.assertIn('Map<String, _$SampleDeclaration> _$sampleFunctions() {', output)

    def test_later_surfaces_keep_the_existing_path(self):
        for source in ('def value(x: int = 1) -> int: ...',
                       'def value(*xs: int) -> int: ...',
                       'def value() -> list[int]: ...'):
            with self.subTest(source=source):
                self.assertIn('BindingSession', generate(source))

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


if __name__ == '__main__':
    unittest.main()
