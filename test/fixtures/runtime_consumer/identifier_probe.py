"""Exercise SDK, runtime, language and normalized names through H5 factories."""
import ast
import keyword
import re
import shutil
from pathlib import Path


def generate_identifiers(emitter, runtime):
    sdk = Path(shutil.which('dart')).resolve().parents[1]
    if not (sdk / 'lib/core').is_dir():
        sdk = sdk / 'bin/cache/dart-sdk'
    declarations = re.compile(r'\b(?:class|enum|mixin|typedef|extension type)\s+([A-Za-z]\w*)')
    core = {name for path in (sdk / 'lib/core').glob('*.dart')
            for name in declarations.findall(path.read_text())}
    runtime_names = {name for path in (runtime / 'packages/dart_monty/lib').rglob('*.dart')
                     for name in declarations.findall(path.read_text())}
    assert core and runtime_names
    names = sorted({name + '_' if keyword.iskeyword(name) else name
                    for name in core | runtime_names | emitter.KEYWORDS | emitter.OBJECT_MEMBERS | {
                        'String', 'Map', 'List', 'int', 'double', 'bool', 'num', 'Uint8List',
                        'runtime_type', 'hash_code', 'no_such_method', 'to_string',
                        'prefix', 'prefix_value', 'prefixValue', 'Prefix', 'value', 'Value',
                        'args', 'callback', 'shape', 'signature', 'functions', 'supplement',
                        'override', 'deprecated', 'pragma', 'raw0', 'value0', 'entry', 'item',
                        'µ', 'ﬁ', 'café', '_private', '_',
                    }})
    assert len(names) >= 575, len(names)
    for start in range(0, len(names), 40):
        aliases, functions, used = {}, [], set()
        for index, spelling in enumerate(names[start:start + 40], start):
            name = ast.parse(f'def {spelling}(): ...').body[0].name
            stem = emitter.title(emitter.camel(name))
            if stem in used or not re.fullmatch('[a-zA-Z][a-zA-Z0-9]*', emitter.camel(name)):
                aliases[name] = f'name{index}'
            used.add(stem)
            functions.extend([
                f'def {spelling}({spelling}: Optional[list[dict[int, tuple[Literal["a", "b"], set[bool]]]]] = ..., raw: bytes = b"", count: int = 1, flag: bool = False, real: float = 1.0, tagged: Any = None) -> str: ...',
                f'def value_case_{index}({spelling}: str = "value") -> str: ...',
                f'def recipe_case_{index}({spelling}: Any = ...) -> str: ...',
                f'def args_case_{index}(*{spelling}: str) -> str: ...',
                f'def kwargs_case_{index}(**{spelling}: str) -> str: ...',
            ])
        for inline in (True, False):
            selected = []
            for function in functions:
                name = ast.parse(function).body[0].name
                if any(not node.arg.isascii() for node in ast.walk(ast.parse(function)) if isinstance(node, ast.arg)) or not name.isascii():
                    try:
                        emitter.Lowering(dict(name='identifiers', library='probe.dart', source=function,
                            source_path='identifiers.pyi', inline=inline, form='functions', aliases=aliases)).emit()
                    except ValueError as error:
                        assert 'ASCII identifiers' in str(error), str(error)
                    else:
                        raise AssertionError(f'Accepted Unicode identifier: {name}')
                elif inline and name in emitter.INLINE_BUILTIN_NAMES:
                    try:
                        emitter.Lowering(dict(name='identifiers', library='probe.dart', source=function,
                            source_path='identifiers.pyi', inline=True, form='functions')).emit()
                    except ValueError as error:
                        assert 'shadows a Python builtin' in str(error), str(error)
                    else:
                        raise AssertionError(f'Accepted inline builtin: {name}')
                elif name in {'Any', 'Literal', 'list', 'dict', 'tuple', 'set', 'bool', 'bytes', 'int', 'float', 'str'}:
                    try:
                        emitter.Lowering(dict(name='identifiers', library='probe.dart',
                            source='from typing import Any, Optional, Literal\n' + function,
                            source_path='identifiers.pyi', inline=inline, form='functions',
                            aliases=aliases)).emit()
                    except ValueError as error:
                        assert 'shadows a declared annotation' in str(error), str(error)
                    else:
                        raise AssertionError(f'Accepted annotation shadow: {name}')
                else:
                    selected.append(function)
            source = 'from typing import Any, Optional, Literal\n' + '\n'.join(selected)
            for form in ('functions', 'class'):
                job = dict(name='identifiers', library='probe.dart', source=source,
                           source_path='identifiers.pyi', inline=inline, form=form,
                           integers='int', aliases=aliases)
                output = emitter.Lowering(job).emit()
                for fn in ast.parse(source).body:
                    if isinstance(fn, ast.FunctionDef):
                        assert emitter.quote(fn.name) in output, fn.name
    return len(names)
