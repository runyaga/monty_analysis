"""Require field-specific mutation evidence and restored controls."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    'runtime_agreement', Path(__file__).parents[1] / 'tool/runtime_agreement.py')
agreement = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(agreement)


class AgreementTest(unittest.TestCase):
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
