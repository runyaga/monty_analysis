"""Generate public bindings and invoke them in real runtime sessions."""
import ast
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from construction_probe import verify_construction

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parents[2]
RUNTIME = Path(os.environ.get('DART_MONTY2_PATH', ROOT.parents[3] / 'dart_monty2')).expanduser().resolve()
def unavailable(message):
    required = os.environ.get('MONTY_ANALYSIS_REQUIRE_RUNTIME') == '1'
    print(('FAIL: ' if required else 'SKIP: ') + message)
    raise SystemExit(1 if required else 0)


if not shutil.which('dart'):
    unavailable('runtime consumer requires dart on PATH')
if not (RUNTIME / 'packages/dart_monty/pubspec.yaml').is_file():
    unavailable('runtime consumer requires dart_monty2; set DART_MONTY2_PATH to its checkout')


worker_env = dict(os.environ)

def run(*args):
    result = subprocess.run(args, cwd=ROOT, text=True, capture_output=True, env=worker_env)
    print('$ ' + ' '.join(args))
    print(result.stdout + result.stderr, end='')
    if result.returncode:
        raise SystemExit(result.returncode)


if not worker_env.get('DART_MONTY_WORKER'):
    target = ROOT / '.dart_tool/worker'
    run('cargo', 'build', '--locked', '--release', '--bin', 'dart_monty_worker',
        '--manifest-path', str(RUNTIME / 'packages/dart_monty/native/worker/Cargo.toml'),
        '--target-dir', str(target))
    worker_env['DART_MONTY_WORKER'] = str(target / 'release/dart_monty_worker')
print('Worker: ' + worker_env['DART_MONTY_WORKER'])


override = ROOT / 'pubspec_overrides.yaml'
original = override.read_bytes() if override.exists() else None
override.write_text('dependency_overrides:\n  dart_monty:\n    path: ' +
                    json.dumps(str(RUNTIME / 'packages/dart_monty')) + '\n')
try:
    run('dart', '--suppress-analytics', 'pub', 'get')
    run('dart', '--packages=' + str(REPO / '.dart_tool/package_config.json'),
        str(REPO / 'bin/hostgen.dart'))
    manifest = json.loads((ROOT / 'hostgen.manifest.json').read_text())
    names = {declaration['name'] for path in (ROOT / 'hostgen').rglob('*.declarations.json')
             for declaration in json.loads(path.read_text())['declarations']}
    assert sorted(names) == manifest['declaredNames'], 'manifest membership differs from declarations'
    raw_names = {node.name for path in (ROOT / 'hostgen').rglob('*.raw.pyi')
                 for node in ast.parse(path.read_text()).body if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))}
    assert raw_names == names, 'raw stubs differ from declarations'
    assert '_hidden' in names, 'private module function missing from manifest'
    run('dart', '--suppress-analytics', 'analyze', '--fatal-infos')
    run('dart', '--suppress-analytics', 'compile', 'kernel', 'bin/probe.dart', '-o', '.dart_tool/probe.dill')
    run('dart', '.dart_tool/probe.dill')
    run(sys.executable, str(REPO / 'tool/runtime_agreement.py'), '--prove')
    verify_construction(REPO, ROOT, RUNTIME, run)
    with tempfile.TemporaryDirectory(prefix='hostgen-negative-', dir=ROOT / '.dart_tool') as temporary:
        negative = Path(temporary)
        for source in (ROOT / 'bin').glob('*.dart'):
            shutil.copyfile(source, negative / source.name)
        owner = negative / 'probe.dart'
        source = owner.read_text()
        needle = 'return args.first * 10 + args.second;'
        assert needle in source
        owner.write_text(source.replace(needle, 'return Future<int>.value(1);', 1))
        result = subprocess.run(['dart', '--suppress-analytics', 'compile', 'kernel',
            '--packages=' + str(ROOT / '.dart_tool/package_config.json'), str(owner),
            '-o', str(negative / 'negative.dill')], cwd=ROOT, text=True, capture_output=True)
        output = result.stdout + result.stderr
        if result.returncode == 0 or "Future<int>" not in output or "return type 'int'" not in output:
            raise SystemExit('Expected sync Future callback rejection:\n' + output)
        print('PASS: generated sync callback rejects Future<int>')

finally:
    if original is None:
        override.unlink(missing_ok=True)
    else:
        override.write_bytes(original)
