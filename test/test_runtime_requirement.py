"""The runtime consumer fails when CI requires an absent checkout."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class RuntimeRequirementTest(unittest.TestCase):
    def test_missing_runtime_respects_requirement(self):
        script = Path(__file__).parent / 'fixtures/runtime_consumer/verify.py'
        with tempfile.TemporaryDirectory() as missing:
            for required, code, prefix in [('0', 0, 'SKIP:'), ('1', 1, 'FAIL:')]:
                with self.subTest(required=required):
                    result = subprocess.run(
                        [sys.executable, str(script)], text=True, capture_output=True,
                        env={**os.environ, 'DART_MONTY2_PATH': missing,
                             'MONTY_ANALYSIS_REQUIRE_RUNTIME': required})
                    self.assertEqual(result.returncode, code, result.stdout + result.stderr)
                    self.assertTrue(result.stdout.startswith(prefix), result.stdout)
