"""Assert semantic facts and check-only behavior for the gate B corpus."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import unittest

HERE = Path(__file__).resolve().parent
BINARY = Path(sys.argv.pop(1)).resolve()
EXPECTED_VERSION = sys.argv.pop(1) if len(sys.argv) > 1 else '1.7.0'


class SignatureTests(unittest.TestCase):
    def extract(self, name):
        result = subprocess.run([str(BINARY), 'signatures', str(HERE / 'fixtures' / name)], capture_output=True, text=True, timeout=20)
        self.assertIn(result.returncode, (0, 1), result.stderr + result.stdout)
        value = json.loads(result.stdout)
        self.assertEqual(value['checker_version'], EXPECTED_VERSION)
        return value

    def test_source_hash(self):
        value = self.extract('clean.pyi')
        root = HERE.parents[1] / 'native/check_only'
        crate = root / 'comparison16' if EXPECTED_VERSION == '1.6.0' else root
        inputs = [root / 'src' / name for name in ('main.rs', 'signature_db.rs', 'signatures.rs')]
        inputs += [crate / 'Cargo.toml', crate / 'Cargo.lock']
        expected_hash = hashlib.sha256(b''.join(p.read_bytes() for p in inputs)).hexdigest()
        self.assertEqual(value['checker_source_hash'], expected_hash)
        diagnostic = subprocess.run([str(BINARY)], input=json.dumps({
            'schema': 1, 'source': 'x: int = 1', 'path': 'main.py',
        }), capture_output=True, text=True, timeout=20)
        self.assertEqual(diagnostic.returncode, 0, diagnostic.stderr)
        self.assertEqual(json.loads(diagnostic.stdout)['checker_source_hash'], expected_hash)


    def test_unsupported_declaration_parts(self):
        value = self.extract('unsupported_parts.pyi')
        source = (HERE / 'fixtures/unsupported_parts.pyi').read_bytes()
        spans = [source[item['span'][0]:item['span'][1]].decode() for item in value['unsupported']]
        for part in ('[T]', '(Base)', '@decorate', 'field: int'):
            self.assertIn(part, spans)
        self.assertEqual(spans.count('[T]'), 2)
        self.assertEqual(value['status'], 'partial')
        self.assertEqual([f['qualified_name'] for f in value['functions']], ['identity', 'decorate', 'Box.method'])

    def test_class_assignments(self):
        value = self.extract('class_assignments.pyi')
        source = (HERE / 'fixtures/class_assignments.pyi').read_bytes()
        spans = [source[item['span'][0]:item['span'][1]].decode() for item in value['unsupported']]
        self.assertEqual(spans, ['KIND = "http"', '__slots__ = ("x",)',
                                 'alias = fetch', 'type Result = int', 'VALUE = 1'])
        self.assertEqual(value['status'], 'partial')
        self.assertEqual([f['qualified_name'] for f in value['functions']], ['Client.fetch'])

    def test_type_alias(self):
        value = self.extract('type_alias.pyi')
        self.assertEqual(value['status'], 'extracted')
        self.assertEqual(value['unsupported'], [])
        params = value['functions'][0]['parameters']
        self.assertEqual(params[0]['resolved_annotation']['display'], 'Alias')
        self.assertEqual(params[1]['resolved_annotation']['display'], 'Items[int]')

    def test_surface(self):
        value = self.extract('surface.pyi')
        fs = value['functions']
        self.assertEqual(len(fs), 11)
        shape = fs[0]
        self.assertEqual([p['kind'] for p in shape['parameters']], [
            'positional_only', 'positional_or_keyword', 'var_positional',
            'keyword_only', 'keyword_only', 'var_keyword'])
        params = {p['name']: p for p in shape['parameters']}
        self.assertIsNone(params['a']['default'])
        self.assertEqual(params['b']['default']['source'], '"hi"')
        self.assertEqual(params['mode']['resolved_annotation']['display'], 'Literal["fast", "safe"]')
        self.assertEqual(params['maybe']['resolved_annotation']['display'], 'int | None')
        self.assertEqual(params['args']['resolved_binding_type']['display'], 'tuple[float, ...]')
        self.assertEqual(shape['return']['resolved_type']['display'], 'list[int | str]')
        self.assertEqual(fs[1]['parameters'][0]['resolved_annotation']['display'], 'dict[str, list[int | None]]')
        self.assertEqual(fs[2]['parameters'][0]['resolved_annotation']['display'], 'int | str')
        self.assertEqual(fs[2]['parameters'][1]['default']['source'], '...')
        self.assertEqual(fs[3]['parameters'][0]['default']['source'], '(1, "a")')
        picks = [f for f in fs if f['qualified_name'] == 'pick']
        self.assertEqual(len(picks), 2)
        self.assertIn('Overload[', picks[-1]['resolved_callable']['display'])
        methods = {f['qualified_name']: f for f in fs if f['qualified_name'].startswith('Client.')}
        self.assertEqual(len(methods), 4)
        self.assertEqual(methods['Client.fetch']['parameters'][2]['default']['source'], '3')
        self.assertEqual(methods['Client.create']['return']['resolved_type']['display'], 'Client')
        self.assertEqual(methods['Client.create']['parameters'][0]['resolved_binding_type']['display'], 'Self@create')
        self.assertEqual(methods['Client.parse']['resolved_callable']['display'], 'Unknown')
        self.assertEqual(len(value['diagnostics']), 2)
        self.assertTrue(all(d['id'] == 'unresolved-reference' for d in value['diagnostics']))
        self.assertTrue(fs[-1]['async'])

    def test_unresolved_and_conditional(self):
        value = self.extract('refusals.pyi')
        self.assertEqual(value['status'], 'partial')
        self.assertEqual(len(value['unsupported']), 1)
        self.assertEqual([f['qualified_name'] for f in value['functions']], ['opaque'])
        params = value['functions'][0]['parameters']
        self.assertEqual(params[0]['resolved_annotation']['display'], 'Unknown')
        self.assertEqual(params[1]['resolved_annotation']['display'], 'Any')
        self.assertEqual(params[2]['default']['source'], 'factory()')

    def test_invalid_default(self):
        value = self.extract('invalid_default.pyi')
        self.assertEqual(value['status'], 'partial')
        self.assertEqual(value['diagnostics'][0]['id'], 'invalid-parameter-default')

    def test_no_execution(self):
        marker = Path('/tmp/1016-pyi-executed')
        self.assertFalse(marker.exists(), 'probe marker already exists')
        value = self.extract('no_execution.pyi')
        self.assertEqual(value['functions'][0]['qualified_name'], 'dangerous')
        self.assertEqual(value['functions'][0]['parameters'][0]['default']['status'], 'unevaluated')
        self.assertFalse(marker.exists())

    def test_clean_and_parse_failure(self):
        clean = self.extract('clean.pyi')
        self.assertEqual(clean['status'], 'extracted')
        result = subprocess.run([str(BINARY), 'signatures', str(HERE / 'fixtures/broken.pyi')], capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(json.loads(result.stdout)['status'], 'internal-error')


if __name__ == '__main__':
    unittest.main()
