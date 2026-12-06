"""Compare real generated and hand-written checkouts, with reversible controls.

A tool keeps runtime proof outside the optional generator's production API.
Only temporary fixture copies change. The emitter reads contracts as AST data.
"""
import argparse
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[1]
DEFAULT_FIXTURE = REPO / 'test/fixtures/runtime_consumer'
FIELDS = ('name', 'kind', 'type', 'default', 'async')
TRUNCATION = 'truncate-items'
TRUNCATION_PATH = ['binding', 'sample.probes[2].cardinality-3', 'result']
FIELD_PATHS = {
    'name': ['declarations', 0, 'name'],
    'kind': ['declarations', 0, 'shape', 'parameters', 0, 'kind'],
    'type': ['declarations', 0, 'shape', 'parameters', 2, 'type'],
    'default': ['declarations', 0, 'shape', 'parameters', 0, 'default'],
    'async': ['declarations', 0, 'shape', 'async'],
}
ASYNC_PATH = FIELD_PATHS['async']
ASYNC_GENERATION_DIAGNOSTIC = (
    'async declarations require bindAsync and HostRecovery, absent from the '
    'dart_monty public API. Use a synchronous def until the runtime exports both names')


def emitter():
    spec = importlib.util.spec_from_file_location(
        'agreement_emit', REPO / 'lib/src/hostgen/emit.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def command(args, cwd, env):
    return subprocess.run(args, cwd=cwd, env=env, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)


def replace_once(source, before, after):
    if source.count(before) != 1:
        raise ValueError(f'Mutation requires one occurrence of {before!r}')
    return source.replace(before, after, 1)


def mutate(source, side, field):
    if side == 'manual' and field == TRUNCATION:
        return replace_once(source, 'other, items, flag',
                            'other, items.take(1).toList(), flag')
    edits = {
        'pyi': {
            'name': ('def sample(', 'def renamed('),
            'kind': ('7, /, other', '7, other'),
            'type': ('*items: int', '*items: float'),
            'default': ('= 7', '= 8'),
            'async': ('def sample(', 'async def sample('),
        },
        'manual': {
            'name': (".bindSync('sample'", ".bindSync('renamed'"),
            'kind': ('HostParameter.positionalOnly(',
                     'HostParameter.positionalOrKeyword('),
            'type': (".varArgs('items', HostTypes.intValue)",
                     ".varArgs('items', HostTypes.floatValue)"),
            'default': ('HostDefault<int>.value(7)', 'HostDefault<int>.value(8)'),
            'async': ('.bindSync(', '.bindAsync('),
        },
    }
    return replace_once(source, *edits[side][field])


class Agreement:
    def __init__(self, fixture, directory, env):
        self.fixture = fixture
        self.directory = directory
        self.env = env
        self.emit = emitter()
        self.contract = directory / 'contract.pyi'
        self.manual = directory / 'manual.dart.txt'
        self.contract.write_bytes((fixture / 'agreement/contract.pyi').read_bytes())
        self.manual.write_bytes((fixture / 'agreement/manual.dart.txt').read_bytes())
        self.package_config = fixture / '.dart_tool/package_config.json'
        self.template = (REPO / 'tool/agreement_observer.dart.txt').read_text()
        self.adapter = (fixture / 'agreement/generated.dart.txt').read_text()

    def generate(self):
        job = dict(name='agreement', library='observer.dart',
                   source_path=str(self.contract), source=self.contract.read_text(),
                   inline=False, form='functions', integers='int')
        lowering = self.emit.Lowering(job)
        generated = lowering.emit()
        # The callback adapter belongs to the fixture, independent of declarations.
        callbacks = re.findall(
            r'^  required .* Function\(HostCall call, .* args\) ([\w$]+),',
            generated, re.M)
        if len(callbacks) != 1:
            raise ValueError('Agreement fixture requires one callback adapter')
        adapter = self.adapter.replace('CALLBACK', callbacks[0])
        declarations = generated + '\n' + adapter + '\n' + self.manual.read_text()
        observer = self.template.replace('// AGREEMENT_DECLARATIONS', declarations)
        (self.directory / 'observer.dart').write_text(observer)
        probes = self.emit.agreement_probes(job)
        (self.directory / 'probes.json').write_text(json.dumps(probes))
        # Preserve each regenerated presentation beside the executable proof.
        for suffix, text in self.emit.presentations(lowering).items():
            (self.directory / ('contract.' + suffix)).write_text(text)

    def run(self):
        try:
            self.generate()
        except ValueError as error:
            if str(error).partition('MONTY_UNSUPPORTED_SOURCE ')[2] == ASYNC_GENERATION_DIAGNOSTIC:
                return 1, 'DECLARATION REJECTION ' + json.dumps({
                    'path': ASYNC_PATH, 'phase': 'generation',
                    'diagnostic': ASYNC_GENERATION_DIAGNOSTIC}) + '\n'
            return 1, 'GENERATION REJECTION agreement.sample: ' + str(error) + '\n'
        compiled = command([
            'dart', '--suppress-analytics', 'compile', 'kernel',
            '--packages=' + str(self.package_config),
            str(self.directory / 'observer.dart'), '-o',
            str(self.directory / 'observer.dill'),
        ], self.fixture, self.env)
        if compiled.returncode:
            # H5 has no async binder. Its compiler diagnostic names the refused API.
            if async_rejection_only(compiled.stdout):
                return 1, ('DECLARATION REJECTION ' + json.dumps({
                    'path': ASYNC_PATH, 'phase': 'compiler'}) + '\n' + compiled.stdout)
            return 2, 'BUILD FAILURE:\n' + compiled.stdout
        observed = command([
            'dart', str(self.directory / 'observer.dill'),
            str(self.directory / 'probes.json'),
        ], self.fixture, self.env)
        return observed.returncode, observed.stdout


def report(label, result):
    code, output = result
    print(f'RUN {label} exit={code}', flush=True)
    print(output, end='' if output.endswith('\n') else '\n', flush=True)
    return code


def async_rejection_only(output):
    errors = re.findall(r'^.*Error: (.*)$', output, re.M)
    return (len(errors) == 1 and
            errors[0].startswith("The method 'bindAsync' isn't defined"))


def detected(field, result):
    code, output = result
    if code != 1 or 'RUNTIME FAILURE' in output or 'BUILD FAILURE' in output:
        return False
    if field == 'async':
        lines = output.splitlines()
        if not lines or not lines[0].startswith('DECLARATION REJECTION '):
            return False
        try:
            rejection = json.loads(lines[0][len('DECLARATION REJECTION '):])
        except ValueError:
            return False
        if rejection.get('path') != ASYNC_PATH:
            return False
        if rejection.get('phase') == 'generation':
            return (len(lines) == 1 and rejection.get('diagnostic') ==
                    ASYNC_GENERATION_DIAGNOSTIC)
        return (rejection.get('phase') == 'compiler' and
                'MODEL DIFFERENCE' not in output and async_rejection_only(output))
    differences = []
    for line in output.splitlines():
        if line.startswith('MODEL DIFFERENCE '):
            try:
                differences.append(json.loads(line[len('MODEL DIFFERENCE '):])['path'])
            except (ValueError, KeyError, TypeError):
                return False
    if field == TRUNCATION:
        return bool(differences) and all(path == TRUNCATION_PATH for path in differences)
    return bool(differences) and all(
        path == FIELD_PATHS.get(field) for path in differences)


def prove(agreement):
    if report('clean', agreement.run()):
        return 1
    for side in ('pyi', 'manual'):
        path = agreement.contract if side == 'pyi' else agreement.manual
        original = path.read_bytes()
        for field in FIELDS + ((TRUNCATION,) if side == 'manual' else ()):
            try:
                path.write_text(mutate(original.decode(), side, field))
                result = agreement.run()
                report(f'{side}.{field}.mutated', result)
                accepted = detected(field, result)
            finally:
                path.write_bytes(original)
                restored = agreement.run()
                report(f'{side}.{field}.restored', restored)
            if not accepted or restored[0]:
                print(f'FAIL: {side}.{field} mutation proof', flush=True)
                return 1
    print('PASS: clean, ten field mutations, truncation mutation and eleven restored runs', flush=True)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fixture', type=Path, default=DEFAULT_FIXTURE)
    parser.add_argument('--prove', action='store_true',
                        help='execute clean, each mutation and each restored control')
    parser.add_argument('--side', choices=('pyi', 'manual'), default='pyi')
    parser.add_argument('--mutation', choices=FIELDS)
    args = parser.parse_args()
    fixture = args.fixture.resolve()
    env = dict(os.environ)
    config = fixture / '.dart_tool/package_config.json'
    if not shutil.which('dart') or not config.exists():
        parser.error('Run runtime_consumer/verify.py to prepare Dart packages')
    worker = fixture / '.dart_tool/worker/release/dart_monty_worker'
    if not env.get('DART_MONTY_WORKER') and worker.exists():
        env['DART_MONTY_WORKER'] = str(worker)
    with tempfile.TemporaryDirectory(prefix='agreement-', dir=fixture / '.dart_tool') as temporary:
        agreement = Agreement(fixture, Path(temporary), env)
        if args.prove:
            return prove(agreement)
        if args.mutation:
            path = agreement.contract if args.side == 'pyi' else agreement.manual
            path.write_text(mutate(path.read_text(), args.side, args.mutation))
        label = f'{args.side}.{args.mutation}.mutated' if args.mutation else 'clean'
        return report(label, agreement.run())


if __name__ == '__main__':
    sys.exit(main())
