"""Require field-specific mutation evidence and restored controls."""
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    'runtime_agreement', Path(__file__).parents[1] / 'tool/runtime_agreement.py')
agreement = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(agreement)


class AgreementTest(unittest.TestCase):
    def diff(self, path):
        return 'MODEL DIFFERENCE ' + json.dumps({'path': path}) + '\n'

    def test_only_exact_mutated_field_proves_detection(self):
        root = ['declarations', 0, 'shape', 'parameters', 0]
        for field in ('name', 'kind', 'type', 'default', 'async'):
            good = self.diff(agreement.FIELD_PATHS[field])
            self.assertTrue(agreement.detected(field, (1, good)))
            for path in (root + ['type', 'kind'], root + [field, 'value'],
                         ['declarations', 0, 'docs'],
                         root[:-1] + [99, field]):
                bad = self.diff(path)
                self.assertFalse(agreement.detected(field, (1, bad)))
                self.assertFalse(agreement.detected(field, (1, good + bad)))
        self.assertFalse(agreement.detected('name', (1, self.diff(root + ['kind']))))
        good = self.diff(agreement.TRUNCATION_PATH)
        self.assertTrue(agreement.detected(agreement.TRUNCATION, (1, good)))
        bad = self.diff(agreement.TRUNCATION_PATH + ['value'])
        self.assertFalse(agreement.detected(agreement.TRUNCATION, (1, bad)))
        self.assertFalse(agreement.detected(agreement.TRUNCATION, (1, good + bad)))

    def test_async_rejection_does_not_prove_model_difference(self):
        output = 'DECLARATION REJECTION ' + json.dumps({
            'path': agreement.FIELD_PATHS['async'], 'phase': 'compiler'}) + '\n'
        self.assertFalse(agreement.detected('async', (1, output)))

    def test_variadic_probe_cardinalities(self):
        import ast
        fixture = agreement.DEFAULT_FIXTURE / 'agreement/contract.pyi'
        job = dict(name='agreement', library='observer.dart', source_path=str(fixture),
                   source=fixture.read_text(), inline=False, form='functions', integers='int')
        rows = agreement.emitter().agreement_probes(job)['probes']
        for parameter, counts in [('items', (0, 1, 3)), ('options', (0, 1, 2))]:
            for count in counts:
                row = next(row for row in rows if row['parameter'] == parameter
                           and row['case'] == f'cardinality-{count}')
                call = ast.parse(row['call'], mode='eval').body
                actual = (max(0, len(call.args) - 2) if parameter == 'items'
                          else len([kw for kw in call.keywords if kw.arg not in ('other', 'flag')]))
                self.assertEqual(actual, count)
                self.assertEqual(row['expected'], 'accepted')

    def test_runtime_and_build_errors_never_prove_detection(self):
        for field in agreement.FIELDS:
            for category in ('RUNTIME FAILURE', 'BUILD FAILURE'):
                for code in (1, 2):
                    with self.subTest(field=field, category=category, code=code):
                        self.assertFalse(agreement.detected(field, (code,
                            f'{category} agreement.sample.{field}\nMODEL DIFFERENCE')))

    def test_wrong_field_and_clean_exit_never_prove_detection(self):
        self.assertFalse(agreement.detected('kind', (1,
            'MODEL DIFFERENCE agreement.sample.shape.parameters[0].type.annotation: int != float')))
        self.assertFalse(agreement.detected('async', (1, 'GENERATION REJECTION sample: invalid syntax')))
        self.assertFalse(agreement.detected('default', (0,
            'MODEL DIFFERENCE agreement.sample.default.value: 7 != 8')))

    def test_extra_keywords_avoid_declared_names(self):
        import ast
        job = dict(name='agreement', library='observer.dart', source_path='contract.pyi',
                   source='def f(unexpected: int, unexpected_extra: int, **options: int) -> str: ...',
                   inline=False, form='functions', integers='int')
        rows = agreement.emitter().agreement_probes(job)['probes']
        for row in rows:
            keywords = [kw.arg for kw in ast.parse(row['call'], mode='eval').body.keywords]
            self.assertEqual(len(keywords), len(set(keywords)))

    def test_all_mutations_change_only_the_selected_fixture(self):
        fixture = agreement.DEFAULT_FIXTURE / 'agreement'
        for side, filename in [('pyi', 'contract.pyi'), ('manual', 'manual.dart.txt')]:
            original = (fixture / filename).read_text()
            for field in agreement.FIELDS:
                with self.subTest(side=side, field=field):
                    self.assertNotEqual(agreement.mutate(original, side, field), original)

    def test_failed_detection_still_restores_and_executes(self):
        with tempfile.TemporaryDirectory() as temporary:
            class Runner:
                contract = Path(temporary) / 'contract.pyi'
                manual = Path(temporary) / 'manual.dart.txt'
                seen = []

                def run(self):
                    self.seen.append(self.contract.read_text())
                    return (2, 'RUNTIME FAILURE') if len(self.seen) == 2 else (0, 'PASS')

            runner = Runner()
            original = 'def sample(): ...'
            runner.contract.write_text(original)
            with patch('builtins.print'):
                self.assertEqual(agreement.prove(runner), 1)
            self.assertEqual(runner.contract.read_text(), original)
            self.assertEqual(runner.seen, [original, 'def renamed(): ...', original])


class ObserverRegressionTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixture = agreement.DEFAULT_FIXTURE
        if not (cls.fixture / '.dart_tool/package_config.json').exists():
            raise unittest.SkipTest('Runtime consumer packages are required')
        cls.env = dict(os.environ)
        worker = cls.fixture / '.dart_tool/worker/release/dart_monty_worker'
        if not cls.env.get('DART_MONTY_WORKER') and worker.exists():
            cls.env['DART_MONTY_WORKER'] = str(worker)

    def test_async_callbacks_resolve_values_and_conversion_errors(self):
        with tempfile.TemporaryDirectory(dir=self.fixture / '.dart_tool') as temporary:
            runner = agreement.Agreement(self.fixture, Path(temporary), self.env)
            for side, path in [('pyi', runner.contract), ('manual', runner.manual)]:
                path.write_text(agreement.mutate(path.read_text(), side, 'async'))
            result = runner.run()
            self.assertEqual(result[0], 0, result[1])
            self.assertIn('45 binding probes', result[1])
            self.assertNotIn('RUNTIME FAILURE', result[1])

    def test_typed_values_and_failed_probe_comparison(self):
        with tempfile.TemporaryDirectory(dir=self.fixture / '.dart_tool') as temporary:
            directory = Path(temporary)
            runner = agreement.Agreement(self.fixture, directory, self.env)
            runner.generate()
            source = (directory / 'observer.dart').read_text()
            source = source[:source.index('Future<void> main(')] + r'''
void main() {
  void distinct(Object? a, Object? b) {
    if (jsonEncode(canonical(a)) == jsonEncode(canonical(b))) {
      throw StateError('Canonical values collide');
    }
  }
  distinct(7, '7');
  distinct(null, 'null');
  distinct(1, '1');
  distinct([7, null], ['7', 'null']);
  distinct({'x': [1]}, {'x': ['1']});
  distinct(const MontyInt(1), const MontyString('1'));
  distinct(MontyTuple([MontyInt(1)]),
      MontyTuple([MontyString('1')]));
  distinct(MontyTuple([MontyString('TypeError'), MontyString('one')]),
      MontyTuple([MontyString('ValueError'), MontyString('one')]));
  distinct(MontyTuple([MontyString('TypeError'), MontyString('one')]),
      MontyTuple([MontyString('TypeError'), MontyString('two')]));
  final signature = HostSignature.parameter(
    const HostParameter.positionalOnly('x', HostTypes.intValue,
      defaultValue: HostDefault<int>.value(7)),
  ).returns(HostTypes.string);
  final model = shapeModel(signature.shape);
  if (!jsonEncode(model).contains('runtimeType')) {
    throw StateError('Default lacks a type');
  }
  final integerLiterals = typeModel(HostTypes.literal<int>(HostTypes.intValue, [1]));
  final stringLiterals = typeModel(HostTypes.literal<String>(HostTypes.string, ['1']));
  final literal = (integerLiterals['literals'] as List).single;
  if (literal is! Map || literal['runtimeType'] != 'MontyInt') {
    throw StateError('Literal lacks a type');
  }
  if (jsonEncode(integerLiterals['literals']) ==
      jsonEncode(stringLiterals['literals'])) {
    throw StateError('Literal types collide');
  }
  for (final failedSide in [true, false]) {
    final success = <String, Object?>{'binding': {'probe': {'result': 'ok'}}};
    final failure = <String, Object?>{'binding': <String, Object?>{}};
    compareSnapshots(failedSide ? failure : success, failedSide ? success : failure);
  }
  if (exitCode != 0) throw StateError('Failed probes produce differences');
}
'''
            (directory / 'observer.dart').write_text(source)
            result = agreement.command([
                'dart', '--packages=' + str(runner.package_config),
                str(directory / 'observer.dart')], self.fixture, self.env)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.assertNotIn('MODEL DIFFERENCE', result.stdout)

    def test_runtime_failure_skips_probe_and_never_detects_mutation(self):
        with tempfile.TemporaryDirectory(dir=self.fixture / '.dart_tool') as temporary:
            runner = agreement.Agreement(self.fixture, Path(temporary), self.env)
            runner.manual.write_text(runner.manual.read_text().replace(
                'return record(', "if (items.length == 3) throw StateError('probe failure');\n      return record("))
            result = runner.run()
            self.assertEqual(result[0], 2, result[1])
            self.assertIn('RUNTIME FAILURE manual.', result[1])
            self.assertNotIn('MODEL DIFFERENCE', result[1])
            self.assertFalse(agreement.detected(agreement.TRUNCATION, result))

    def test_caught_rejection_messages_compare_by_value(self):
        with tempfile.TemporaryDirectory(dir=self.fixture / '.dart_tool') as temporary:
            runner = agreement.Agreement(self.fixture, Path(temporary), self.env)
            runner.template = agreement.replace_once(
                runner.template, 'str(error))', 'str(error) + "$side")')
            result = runner.run()
            self.assertEqual(result[0], 1, result[1])
            self.assertIn('MODEL DIFFERENCE', result[1])
            self.assertNotIn('RUNTIME FAILURE', result[1])
            self.assertIn('generated', result[1])
            self.assertIn('manual', result[1])

    def test_hand_written_truncation_is_detected(self):
        with tempfile.TemporaryDirectory(dir=self.fixture / '.dart_tool') as temporary:
            runner = agreement.Agreement(self.fixture, Path(temporary), self.env)
            original = runner.manual.read_bytes()
            runner.manual.write_text(agreement.mutate(original.decode(), 'manual', agreement.TRUNCATION))
            result = runner.run()
            self.assertTrue(agreement.detected(agreement.TRUNCATION, result), result)
            self.assertIn('cardinality-3', result[1])
            runner.manual.write_bytes(original)
            restored = runner.run()
            self.assertEqual(restored[0], 0, restored[1])
