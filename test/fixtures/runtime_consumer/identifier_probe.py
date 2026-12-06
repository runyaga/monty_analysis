"""Generate collision probes from SDK types, runtime declarations, and language names."""
import keyword
import re
import shutil
from pathlib import Path


def verify_identifiers(emitter, root, runtime, run):
    sdk = Path(shutil.which('dart')).resolve().parents[1]
    if not (sdk / 'lib/core').is_dir():
        sdk = sdk / 'bin/cache/dart-sdk'
    core = sdk / 'lib/core'
    declarations = re.compile(r'\b(?:class|enum|mixin|typedef|extension type)\s+([A-Za-z]\w*)')
    core_names = {name for path in core.glob('*.dart')
                  for name in declarations.findall(path.read_text())}
    runtime_names = {name for path in (runtime / 'packages/dart_monty/lib').rglob('*.dart')
                     for name in declarations.findall(path.read_text())}
    if not core_names or not runtime_names:
        raise AssertionError('SDK and runtime declaration probes must contain names')
    dart_words = set('abstract as assert async augment await base break case catch class const continue covariant default deferred do dynamic else enum export extends extension external factory false final finally for Function get hide if implements import in inout interface is late library mixin native new null of on operator out part patch required rethrow return sealed set show source static super switch sync this throw true try type typedef var void when while with yield'.split())
    if not dart_words <= emitter.KEYWORDS:
        raise AssertionError('The identifier policy omits Dart language names')
    names = sorted(core_names | runtime_names | dart_words | emitter.OBJECT_MEMBERS | {
        'String', 'Map', 'List', 'int', 'double', 'bool', 'num', 'Uint8List',
        'runtime_type', 'hash_code', 'no_such_method', 'to_string',
        'prefix', 'prefix_value', 'prefixValue', 'Prefix', 'value', 'Value',
        'args', 'callback', 'shape', 'signature', 'functions', 'supplement',
        'override', 'deprecated', 'pragma', 'raw0', 'value0', 'entry', 'item',
    })
    names = sorted({name + '_' if keyword.iskeyword(name) else name for name in names})
    aliases, used, functions = {}, set(), []
    for index, name in enumerate(names):
        stem = emitter.title(emitter.camel(name))
        if stem in used:
            aliases[name] = f'case{index}Name'
        used.add(stem)
        functions.append(f'def {name}({name}: Optional[list[dict[int, tuple[Literal["a", "b"], set[bool]]]]] = ..., raw: bytes = b"", count: int = 1, flag: bool = False, real: float = 1.0, tagged: Any = None) -> str: ...')
        functions.append(f'def value_case_{index}({name}: str = "value") -> str: ...')
        functions.append(f'def recipe_case_{index}({name}: Any = ...) -> str: ...')
        functions.append(f'def args_case_{index}(*{name}: str) -> str: ...')
        functions.append(f'def kwargs_case_{index}(**{name}: str) -> str: ...')
    source = 'from typing import Any, Optional, Literal\n' + '\n'.join(functions) + '\n'
    stub = root / '.dart_tool/identifier_names.pyi'
    stub.write_text(source)
    probe = root / 'bin/identifier_probe.dart'
    try:
        for inline in (True, False):
            for form in ('functions', 'class'):
                job = dict(name='identifiers', library='identifier_probe.dart',
                           source=stub.read_text(), source_path=str(stub),
                           inline=inline, form=form, integers='int', aliases=aliases)
                generated = emitter.Lowering(job).emit()
                for name in names:
                    if emitter.quote(name) not in generated:
                        raise AssertionError('Missing Python name: ' + name)
                # Referencing each private declaration keeps fatal unused infos meaningful.
                symbols = re.findall(r'^(?:abstract interface class|final class|final) ([\w$]+)', generated, re.M)
                symbols += re.findall(r'^[\w<>?, ()$]+ (_\$\w+)\(', generated, re.M)
                factory = '_$identifiers' + ('Functions' if inline else 'Module')
                implementation = ''
                if form == 'class':
                    methods = re.search(r'abstract interface class _\$IdentifiersHost \{\n(.*?)\n\}', generated, re.S).group(1)
                    implementation = 'final class IdentifierHost implements _$IdentifiersHost {\n' + ''.join(
                        "  @override\n  @deprecated\n  @pragma('vm:prefer-inline')\n" + line.rstrip(';') + " => '';\n"
                        for line in methods.splitlines()) + '}\n'
                probe.write_text("import 'dart:typed_data';\nimport 'package:dart_monty/dart_monty.dart';\n" +
                                 generated + '\n' + implementation + '\nvoid main() { print([' + ', '.join(symbols + [factory]) + ']); }\n')
                run('dart', 'analyze', '--fatal-infos', str(probe))
                print(f'PASS: {len(names)} identifier names with defaults and variadics ({form}, inline={inline})')
        for inline in (True, False):
            for form in ('functions', 'class'):
                job = dict(name='identifiers', library='identifier_probe.dart',
                           source='class café:\n    raw: bytes\n',
                           source_path=str(stub), inline=inline, form=form,
                           aliases={'café': 'cafe'})
                generated = emitter.Lowering(job).emit()
                if "values['café']" not in generated or "HostClass<_$IdentifiersCafe>('café'" not in generated:
                    raise AssertionError('Missing Python class name: café')
                # The runtime lacks deferred metadata APIs, so analyze the class locals in isolation.
                declaration = re.search(r'final class _\$IdentifiersCafe \{.*?\n\}', generated, re.S).group(0)
                class_locals = re.search(r'  late final HostClass<.*?bindingValueIdentities\[.*?;', generated, re.S).group(0)
                class_locals = '\n'.join(line.split(', declaration:', 1)[0] + ','
                                   if ', declaration:' in line else line
                                   for line in class_locals.splitlines())
                probe.write_text("import 'package:dart_monty/dart_monty.dart';\n" +
                                 declaration + '\nvoid main() {\n  final values = <String, MontyValue>{};\n' +
                                 '  final bindingValueIdentities = <MontyValue, String>{};\n' + class_locals + '\n}\n')
                run('dart', 'analyze', '--fatal-infos', str(probe))
                print(f'PASS: aliased non-ASCII deferred class ({form}, inline={inline})')
    finally:
        probe.unlink(missing_ok=True)
        stub.unlink(missing_ok=True)
