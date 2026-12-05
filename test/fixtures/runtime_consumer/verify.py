"""Compile public-runtime consumers and reject a sync Future callback."""
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent


def run(*args):
    if not args[1].endswith('.dill'):
        args = (args[0], '--suppress-analytics', *args[1:])
    result = subprocess.run(args, cwd=ROOT, text=True, capture_output=True)
    print('$ ' + ' '.join(args))
    print(result.stdout + result.stderr, end='')
    if result.returncode:
        raise SystemExit(result.returncode)


run('dart', 'pub', 'get')
run('dart', 'analyze', '--fatal-infos')
run('dart', 'compile', 'kernel', 'bin/probe.dart', '-o', '.dart_tool/probe.dill')
run('dart', '.dart_tool/probe.dill')
negative = ROOT / 'bin/reject_future.dart'
try:
    # The generated constructor must reject a Future at its callback boundary.
    source = (ROOT / 'bin/probe.dart').read_text()
    source = source[:source.index('Future<void> main()')]
    source = source.replace("part 'surface.g.dart';", "")
    source = source.replace("part 'module.g.dart';", "")
    generated = (ROOT / 'bin/surface.g.dart').read_text()
    generated = generated.replace("part of 'probe.dart';", '')
    negative.write_text(source + generated + """
void main() {
  _$surfaceFunctions(
    greet: (args) => args.firstName,
    scalar: (args) => (),
    identity: (args) async => args.value,
    later: (args) async => Uint8List(0),
  );
}
""")
    result = subprocess.run(['dart', '--suppress-analytics', 'analyze', '--format', 'machine', str(negative)], cwd=ROOT,
                            text=True, capture_output=True)
    output = result.stdout + result.stderr
    errors = [line for line in output.splitlines() if line.startswith('ERROR|')]
    if result.returncode == 0 or len(errors) != 1 or 'ARGUMENT_TYPE_NOT_ASSIGNABLE' not in errors[0] or 'Future<int> Function(_$SurfaceIdentityArgs)' not in errors[0]:
        raise SystemExit('Expected a sync Future type error:\n' + output)
    print(errors[0])
    print('PASS: analyzer rejects generated sync callback returning Future<int>')
finally:
    negative.unlink(missing_ok=True)
