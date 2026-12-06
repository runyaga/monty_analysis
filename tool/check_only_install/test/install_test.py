"""Exercise installation and failure paths against an actual prebuilt worker."""
import functools
import hashlib
import http.server
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile
import threading
import unittest

PACKAGE = Path(__file__).resolve().parents[1]
ROOT = PACKAGE.parents[1]
BINARY = Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 else ROOT / 'native/check_only/target/release/monty-check-only'
HOST = {'Darwin': 'macos', 'Linux': 'linux', 'Windows': 'windows'}[platform.system()] + '-' + ('arm64' if platform.machine().lower() in ('arm64', 'aarch64') else 'x64')
FIXTURE = ROOT / 'experiments/1016-pyi-signatures/fixtures/surface.pyi'


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass


class InstallerTests(unittest.TestCase):
    def test_install_and_refusals(self):
        with tempfile.TemporaryDirectory(prefix='1016-install-') as tmp:
            root = Path(tmp)
            payload = BINARY.read_bytes()
            (root / 'worker').write_bytes(payload)
            server = None
            thread = None
            if os.environ.get('INSTALL_TEST_HTTP') == '1':
                server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(QuietHandler, directory=tmp))
                thread = threading.Thread(target=server.serve_forever, daemon=True)
                thread.start()
            try:
                manifest = {'schema': 1, 'assets': {HOST: {
                    'url': f'http://127.0.0.1:{server.server_port}/worker' if server else (root / 'worker').as_uri(),
                    'sha256': hashlib.sha256(payload).hexdigest(),
                    'checker_version': '1.7.0',
                    'checker_revision': '46a2daa8a6273216bd3969d23576bfcfa998b460',
                }}}
                path = root / 'assets.json'
                cache = root / 'cache'

                def run(worker_args, input_text=None):
                    path.write_text(json.dumps(manifest))
                    launcher = [os.environ['INSTALLER_EXE']] if 'INSTALLER_EXE' in os.environ else ['dart', '--suppress-analytics', 'run', str(PACKAGE / 'bin/check_only_install.dart')]
                    return subprocess.run([*launcher, '--manifest', str(path),
                        '--cache', str(cache), '--', *worker_args],
                        input=input_text, text=True, capture_output=True, cwd=PACKAGE, timeout=90)

                first = run(['signatures', str(FIXTURE)])
                self.assertEqual(first.returncode, 1, first.stderr)
                self.assertIn('installed', first.stderr)
                self.assertEqual(len(json.loads(first.stdout)['functions']), 11)
                self.assertTrue(next(cache.glob(f'{HOST}-*')).stat().st_mode & 0o100)
                if server:
                    server.shutdown()
                (root / 'worker').unlink()
                cached = run(['signatures', str(FIXTURE)])
                self.assertEqual(cached.returncode, 1, cached.stderr)
                self.assertNotIn('installed', cached.stderr)
                self.assertEqual(first.stdout, cached.stdout)
                clean = run([], json.dumps({'schema': 1, 'source': 'x: int = 1', 'path': 'main.py'}))
                self.assertEqual(clean.returncode, 0, clean.stderr)
                self.assertEqual(json.loads(clean.stdout)['status'], 'clean')
                diagnosed = run([], json.dumps({'schema': 1, 'source': 'x: int = "bad"', 'path': 'main.py'}))
                self.assertEqual(diagnosed.returncode, 1, diagnosed.stderr)
                self.assertEqual(json.loads(diagnosed.stdout)['status'], 'diagnostics')
                asset = manifest['assets'][HOST]
                asset['checker_version'] = '1.6.0'
                mismatch = run(['signatures', str(FIXTURE)])
                self.assertEqual(mismatch.returncode, 2)
                self.assertIn('pin mismatch', mismatch.stderr)
                asset['checker_version'] = '1.7.0'
                cached_file = next(cache.glob(f'{HOST}-*'))
                cached_file.write_bytes(b'corrupt')
                corrupt = run(['signatures', str(FIXTURE)])
                self.assertEqual(corrupt.returncode, 2)
                self.assertIn('cached binary sha256 mismatch', corrupt.stderr)
                (root / 'worker').write_bytes(payload)
                asset.pop('url')
                asset['path'] = 'worker'
                asset['sha256'] = '0' * 64
                bad_hash = run(['signatures', str(FIXTURE)])
                self.assertEqual(bad_hash.returncode, 2)
                self.assertIn('sha256 mismatch', bad_hash.stderr)
                self.assertFalse(any(cache.glob('install-*')))
                asset['sha256'] = None
                self.assertIn('valid sha256', run([]).stderr)
                manifest['assets'] = {}
                self.assertIn('no asset', run([]).stderr)
                print('PASS provision, execute, chmod, offline cache, stdin, exit status, pin, corrupt cache, wrong hash, missing hash, missing platform')
            finally:
                if server:
                    server.shutdown()
                    server.server_close()
                    thread.join()


if __name__ == '__main__':
    unittest.main()
