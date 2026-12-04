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

    def test_sync_handler_keeps_future_or(self):
        output = generate('def value() -> int: ...\nasync def later() -> int: ...')
        self.assertIn('required FutureOr<int> Function(_$SampleValueArgs args) value', output)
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


if __name__ == '__main__':
    unittest.main()
