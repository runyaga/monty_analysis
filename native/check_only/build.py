"""Build and select native development-tool assets from pinned locks."""
import hashlib
import json
from pathlib import Path
import platform
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
REVISION = '46a2daa8a6273216bd3969d23576bfcfa998b460'
TARGETS = {
    'linux-x64': 'x86_64-unknown-linux-gnu',
    'linux-arm64': 'aarch64-unknown-linux-gnu',
    'macos-arm64': 'aarch64-apple-darwin',
    'windows-x64': 'x86_64-pc-windows-msvc',
}


def select():
    assets = {}
    for key, target in TARGETS.items():
        name = 'monty-check-only' + ('.exe' if key.startswith('windows') else '')
        path = Path('assets') / key / name
        binary = ROOT / path
        assets[key] = {
            'path': path.as_posix(), 'target': target,
            'checker_version': '1.7.0', 'checker_revision': REVISION,
            'sha256': hashlib.sha256(binary.read_bytes()).hexdigest() if binary.exists() else None,
        }
    (ROOT / 'assets.json').write_text(json.dumps({'schema': 1, 'assets': assets}, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    if '--build' in sys.argv:
        os_name = {'Darwin': 'macos', 'Linux': 'linux', 'Windows': 'windows'}[platform.system()]
        arch = 'arm64' if platform.machine().lower() in ('arm64', 'aarch64') else 'x64'
        key = f'{os_name}-{arch}'
        cargo = shutil.which('cargo')
        if cargo is None:
            sys.exit('cargo is absent from PATH')
        subprocess.run([cargo, 'fetch', '--locked', '--manifest-path', str(ROOT / 'Cargo.toml')],
                       check=True, cwd=ROOT)
        subprocess.run([cargo, 'fetch', '--locked', '--manifest-path',
                        str(ROOT / 'comparison/Cargo.toml')], check=True, cwd=ROOT)
        build = subprocess.run([cargo, 'build', '--locked', '--release',
                                '--target-dir', str(ROOT / 'target'),
                                '--message-format=json-render-diagnostics',
                                '--manifest-path', str(ROOT / 'Cargo.toml')],
                               check=True, cwd=ROOT, stdout=subprocess.PIPE, text=True,
                               encoding='utf-8', errors='replace')
        artifacts = [json.loads(line) for line in build.stdout.splitlines()]
        executables = [row['executable'] for row in artifacts
                       if row.get('reason') == 'compiler-artifact'
                       and row['target']['name'] == 'monty-check-only' and row.get('executable')]
        if len(executables) != 1:
            sys.exit('expected exactly one monty-check-only executable from Cargo')
        name = 'monty-check-only' + ('.exe' if os_name == 'windows' else '')
        destination = ROOT / 'assets' / key / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(executables[0], destination)
    if '--stage' in sys.argv:
        os_name = {'Darwin': 'macos', 'Linux': 'linux', 'Windows': 'windows'}[platform.system()]
        arch = 'arm64' if platform.machine().lower() in ('arm64', 'aarch64') else 'x64'
        key = f'{os_name}-{arch}'
        if key not in TARGETS:
            sys.exit(f'unsupported host: {key}')
        name = 'monty-check-only' + ('.exe' if os_name == 'windows' else '')
        destination = ROOT / 'assets' / key / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / 'target' / 'release' / name, destination)
    select()
