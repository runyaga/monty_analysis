"""Reject the native build surfaces checked by the package gate."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

PACKAGE = Path(__file__).resolve().parents[1]


class HookGraphTests(unittest.TestCase):
    def test_graph_surfaces(self):
        for kind in ('clean', 'metadata', 'directory', 'symlink', 'native_assets_cli', 'native_toolchain_c'):
            with self.subTest(kind=kind), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                package = root / 'package'
                package.mkdir()
                (package / 'pubspec.yaml').write_text('name: fixture\n' + ('hooks:\n  build: hook.dart\n' if kind == 'metadata' else ''))
                if kind == 'directory':
                    (package / 'hook').mkdir()
                if kind == 'symlink':
                    (root / 'hook-target').mkdir()
                    (package / 'hook').symlink_to(root / 'hook-target', target_is_directory=True)
                config = root / 'package_config.json'
                name = kind if kind.startswith('native_') else 'fixture'
                config.write_text(json.dumps({'packages': [{'name': name, 'rootUri': package.as_uri()}]}))
                result = subprocess.run(['dart', '--suppress-analytics', 'run', 'test/hook_graph.dart', str(config)], cwd=PACKAGE, capture_output=True, text=True)
                self.assertEqual(result.returncode == 0, kind == 'clean', result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
