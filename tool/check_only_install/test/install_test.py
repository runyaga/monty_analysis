"""Exercise installation and failure paths against an actual prebuilt worker."""
import functools
import hashlib
import http.server
import json
import os
import shlex
from pathlib import Path
import platform
import subprocess
import sys
import tempfile
import threading
import time
import unittest

PACKAGE = Path(__file__).resolve().parents[1]
ROOT = PACKAGE.parents[1]
BINARY = Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 else ROOT / 'native/check_only/target/release/monty-check-only'
EXPECTED_VERSION = sys.argv.pop(1) if len(sys.argv) > 1 else '1.7.0'
REVISION = {'1.7.0': '46a2daa8a6273216bd3969d23576bfcfa998b460',
            '1.6.0': '3f89dcbf82071896efb5e3ded507db4191e8d829'}[EXPECTED_VERSION]
HOST = {'Darwin': 'macos', 'Linux': 'linux', 'Windows': 'windows'}[platform.system()] + '-' + ('arm64' if platform.machine().lower() in ('arm64', 'aarch64') else 'x64')
FIXTURE = ROOT / 'experiments/1016-pyi-signatures/fixtures/surface.pyi'


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass


class InstallerTests(unittest.TestCase):
    @unittest.skipIf(os.name == 'nt', 'fake worker uses a POSIX shell')
    def test_preflight_and_worker_lifecycle(self):
        with tempfile.TemporaryDirectory(prefix='1016-worker-') as tmp:
            root = Path(tmp)
            marker = root / 'executed'
            worker = root / 'worker'
            response = {'schema': 1, 'checker_version': EXPECTED_VERSION,
                        'checker_revision': REVISION,
                        'status': 'internal-error', 'error': 'early exit'}
            body = json.dumps(response)
            worker.write_text('#!/bin/sh\ntouch ' + shlex.quote(str(marker)) + '\nprintf "%s\\n" ' + shlex.quote(body) + '\nexit 2\n')
            asset = {'path': 'worker', 'sha256': hashlib.sha256(worker.read_bytes()).hexdigest(),
                     'checker_version': response['checker_version'],
                     'checker_revision': response['checker_revision']}

            def run(entry, input_text=None, timeout_ms='1000'):
                path = root / 'manifest.json'
                path.write_text(json.dumps({'schema': 1, 'assets': {HOST: entry}}))
                launcher = [os.environ['INSTALLER_EXE']] if 'INSTALLER_EXE' in os.environ else ['dart', '--suppress-analytics', 'run', str(PACKAGE / 'bin/check_only_install.dart')]
                return subprocess.run([*launcher, '--manifest', str(path), '--cache', str(root / 'cache'), '--'],
                                      input=input_text, capture_output=True, text=True, cwd=PACKAGE, timeout=15,
                                      env={**os.environ, 'CHECK_ONLY_WORKER_TIMEOUT_MS': timeout_ms})

            for field in ('sha256', 'checker_version', 'checker_revision'):
                for bad in (None, '', 'invalid'):
                    entry = {**asset, field: bad}
                    rejected = run(entry)
                    self.assertEqual(rejected.returncode, 2, rejected.stderr)
                    self.assertFalse(marker.exists(), rejected.stderr)
                entry = {key: value for key, value in asset.items() if key != field}
                self.assertEqual(run(entry).returncode, 2)
                self.assertFalse(marker.exists())
            for entry in ({**asset, 'sha256': '0' * 64},
                          {**asset, 'checker_revision': '0' * 40}):
                self.assertEqual(run(entry).returncode, 2)
                self.assertFalse(marker.exists())
            early = run(asset, 'x' * 4_000_000)
            self.assertEqual(early.returncode, 2, early.stderr)
            self.assertEqual(json.loads(early.stdout), response)
            self.assertTrue(marker.exists())
            worker.write_text('#!/bin/sh\nprintf "%s\\n" ' + shlex.quote(body) + '\nsleep 5\n')
            asset['sha256'] = hashlib.sha256(worker.read_bytes()).hexdigest()
            start = time.monotonic()
            hanging = run(asset, 'x' * 4_000_000, timeout_ms='200')
            self.assertLess(time.monotonic() - start, 3)
            self.assertEqual(hanging.returncode, 2, hanging.stderr)
            self.assertIn('worker timed out', hanging.stderr)
            self.assertEqual(json.loads(hanging.stdout), response)
            invalid_bodies = ('', 'not json', '{"schema":1}',
                              json.dumps({**response, 'checker_version': '0.0.0'}),
                              json.dumps({**response, 'checker_revision': '0' * 40}))
            for output in invalid_bodies:
                with self.subTest(timeout_output=output):
                    worker.write_text('#!/bin/sh\nprintf "%s" ' + shlex.quote(output) + '\nprintf "worker diagnostic\\n" >&2\nsleep 5\n')
                    asset['sha256'] = hashlib.sha256(worker.read_bytes()).hexdigest()
                    rejected = run(asset, timeout_ms='200')
                    self.assertEqual(rejected.returncode, 2)
                    self.assertEqual(rejected.stdout, '')
                    self.assertIn('worker diagnostic', rejected.stderr)
                    self.assertLess(rejected.stderr.index('worker diagnostic'), rejected.stderr.index('check_only_install:'))
            worker.write_text("#!/bin/sh\nprintf '%s\\n' '{\"schema\":1}'\n")
            asset['sha256'] = hashlib.sha256(worker.read_bytes()).hexdigest()
            missing = run(asset)
            self.assertEqual(missing.returncode, 2)
            self.assertIn('pin mismatch', missing.stderr)
            self.assertEqual(missing.stdout, '')
            for output in ('', 'not json', '{"schema":1}'):
                with self.subTest(output=output):
                    worker.write_text('#!/bin/sh\nprintf "%s" ' + shlex.quote(output) + '\nprintf "worker diagnostic\\n" >&2\nexit 2\n')
                    asset['sha256'] = hashlib.sha256(worker.read_bytes()).hexdigest()
                    failed = run(asset)
                    self.assertEqual(failed.returncode, 2)
                    self.assertIn('worker diagnostic', failed.stderr)
                    self.assertLess(failed.stderr.index('worker diagnostic'), failed.stderr.index('check_only_install:'))
            print(f'PASS {EXPECTED_VERSION} pre-launch fields and hash, early-exit stdout, blocked stdin timeout, missing response pins, invalid timeout stdout')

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
                    'checker_version': EXPECTED_VERSION,
                    'checker_revision': REVISION,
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
                asset['checker_version'] = '1.7.0' if EXPECTED_VERSION == '1.6.0' else '1.6.0'
                mismatch = run(['signatures', str(FIXTURE)])
                self.assertEqual(mismatch.returncode, 2)
                self.assertIn('pin mismatch', mismatch.stderr)
                asset['checker_version'] = EXPECTED_VERSION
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
