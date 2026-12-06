"""Compile public-runtime consumers and reject a sync Future callback."""
import importlib.util
import json
import os
import shutil
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent
RUNTIME = Path(os.environ.get('DART_MONTY2_PATH', ROOT.parents[3] / 'dart_monty2')).expanduser().resolve()
def unavailable(message):
    required = os.environ.get('MONTY_ANALYSIS_REQUIRE_RUNTIME') == '1'
    print(('FAIL: ' if required else 'SKIP: ') + message)
    raise SystemExit(1 if required else 0)


if not shutil.which('dart'):
    unavailable('runtime consumer requires dart on PATH')
if not (RUNTIME / 'packages/dart_monty/pubspec.yaml').is_file():
    unavailable('runtime consumer requires dart_monty2; set DART_MONTY2_PATH to its checkout')


def run(*args):
    if not args[1].endswith('.dill'):
        args = (args[0], '--suppress-analytics', *args[1:])
    result = subprocess.run(args, cwd=ROOT, text=True, capture_output=True)
    print('$ ' + ' '.join(args))
    print(result.stdout + result.stderr, end='')
    if result.returncode:
        raise SystemExit(result.returncode)


override = ROOT / 'pubspec_overrides.yaml'
original_override = override.read_bytes() if override.exists() else None
override.write_text('dependency_overrides:\n  dart_monty:\n    path: ' +
                    json.dumps(str(RUNTIME / 'packages/dart_monty')) + '\n')
try:
    run('dart', 'pub', 'get')
finally:
    if original_override is None:
        override.unlink(missing_ok=True)
    else:
        override.write_bytes(original_override)
run('dart', 'analyze', '--fatal-infos')
run('dart', 'compile', 'kernel', 'bin/probe.dart', '-o', '.dart_tool/probe.dill')
run('dart', '.dart_tool/probe.dill')
negative = ROOT / 'bin/reject_future.dart'
try:
    spec = importlib.util.spec_from_file_location('hostgen_emit', ROOT.parents[2] / 'lib/src/hostgen/emit.py')
    emitter = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(emitter)
    literal_probe = ROOT / 'bin/literal_probe.dart'
    try:
        for inline, form in ((True, 'functions'), (False, 'class')):
            source = """from typing import Literal, Optional
def literal(value: Literal['supplement.x', '('] = 'supplement.x') -> Literal['supplement.x', '(']: ...
def union(value: Literal['supplement.x'] | int) -> Literal['supplement.x'] | int: ...
def nested(value: list[dict[str, tuple[Literal['supplement.x']]]]) -> Optional[Literal['supplement.x']]: ...
"""
            job = dict(name='literal_probe', library='literal_probe.dart',
                       source=source, source_path='literal_probe.pyi', inline=inline,
                       form=form, integers='int')
            generated = emitter.Lowering(job).emit()
            factory = '_$literal_probeFunctions' if inline else '_$literal_probeModule'
            literal_probe.write_text("import 'package:dart_monty/dart_monty.dart';\n" + generated +
                f"\nvoid main() {{ {factory}($literal: (args) => args.value, " +
                "$union: (args) => args.value, $nested: (args) => null); }\n")
            run('dart', 'compile', 'kernel', str(literal_probe), '-o', '.dart_tool/literal_probe.dill')
            run('dart', '.dart_tool/literal_probe.dill')
            print(f'PASS: Literal supplement text compiles ({form})')
    finally:
        literal_probe.unlink(missing_ok=True)
    for annotation, default, message in (
            ('list[int]', '[9007199254740993]', 'portable range'),
            ('list[dict[str, tuple[int]]]', '[{"a": (-9007199254740993,)}]', 'portable range'),
            ('list[float]', '[' + str(10**400) + ']', 'must be finite')):
        job = dict(name='bounds', library='probe.dart', source_path='bounds.pyi',
                   source=f'def value(x: {annotation} = {default}) -> None: ...',
                   inline=True, form='functions', integers='int')
        try:
            emitter.Lowering(job).emit()
        except ValueError as error:
            if message not in str(error):
                raise
        else:
            raise SystemExit(f'Expected nested numeric default rejection: {annotation}')
    print('PASS: nested numeric defaults reject portable int and float overflow')
    from identifier_probe import verify_identifiers
    verify_identifiers(emitter, ROOT, RUNTIME, run)
    for form in ('functions', 'class'):
        for annotation, dart_type, value in [('int', 'int', '1'),
                ('None', '()', '()'), ('Any', 'MontyValue', 'const MontyNone()'),
                ('int', 'BigInt', "BigInt.one"),
                ('int | str', 'HostUnion', 'const HostUnion(0, 1)'),
                ('Token', 'Token', 'const Token()'),
                ('Optional[list[int]]', 'List<int>?', 'null'),
                ('list[int]', 'List<int>', '<int>[]'),
                ('set[str]', 'Set<String>', '<String>{}'),
                ('dict[int, str]', 'Map<int, String>', '<int, String>{}'),
                ('tuple[int, str]', 'List<Object?>', '<Object?>[1, "a"]'),
                ('Literal[True, False]', 'bool', 'true'),
                ('HostOptional[int]', 'HostOptional<int>', 'const HostOptional.absent()')]:
            job = dict(name='negative', library='reject_future.dart',
                       source=f'from typing import Any, Optional, Literal\ndef value() -> {annotation}: ...',
                       source_path='negative.pyi', inline=True, form=form,
                       integers='BigInt' if dart_type == 'BigInt' else 'int',
                       codecs={'Token': {'type': 'Token', 'member': 'codec'}} if annotation == 'Token' else {})
            generated = emitter.Lowering(job).emit()
            if form == 'functions':
                invocation = f'Future<{dart_type}> callback(_$NegativeValueArgs args) async {{ {"return " + value + ";" if value else ""} }}\nvoid main() {{ _$negativeFunctions({"supplement: throw UnimplementedError(), " if annotation == "Token" else ""}$value: callback); }}'
                code = 'ARGUMENT_TYPE_NOT_ASSIGNABLE'
            else:
                invocation = f'final class Bad implements _$NegativeHost {{ @override Future<{dart_type}> value(_$NegativeValueArgs args) async {{ {"return " + value + ";" if value else ""} }} }}\nvoid main() {{}}'
                code = 'INVALID_OVERRIDE'
            token = 'final class Token { const Token(); }\n' if annotation == 'Token' else ''
            negative.write_text("import 'package:dart_monty/dart_monty.dart';\n" + token + generated + '\n' + invocation)
            result = subprocess.run(['dart', '--suppress-analytics', 'analyze', '--format', 'machine', str(negative)], cwd=ROOT,
                                    text=True, capture_output=True)
            output = result.stdout + result.stderr
            errors = [line for line in output.splitlines() if line.startswith('ERROR|')]
            if result.returncode == 0 or len(errors) != 1 or code not in errors[0] or f'Future<{dart_type}>' not in errors[0]:
                raise SystemExit('Expected a sync Future type error:\n' + output)
            print(errors[0])
            print(f'PASS: analyzer rejects generated sync callback returning Future<{dart_type}> ({form})')
finally:
    negative.unlink(missing_ok=True)
