"""Frozen hostgen lowering. CPython parses contracts and never executes them."""
import ast
import json
import keyword
import math
import pathlib
import re
import shutil
import subprocess
import sys
import textwrap
import copy
from typing import NamedTuple


class Descriptor(NamedTuple):
    typ: str
    expression: str
    uses_supplement: bool = False
    is_const: bool = False


def camel(name):
    first, *rest = name.split('_')
    return first + ''.join(s[:1].upper() + s[1:] for s in rest)


def title(name):
    value = camel(name)
    return value[:1].upper() + value[1:]


def quote(value):
    return "'" + json.dumps(value, ensure_ascii=False)[1:-1].replace('\\"', '"').replace("'", "\\'").replace('$', r'\$') + "'"


KEYWORDS = set('abstract as assert async augment await base break case catch class const continue covariant default deferred do dynamic else enum export extends extension external factory false final finally for Function get hide if implements import in inout interface is late library mixin native new null of on operator out part patch required rethrow return sealed set show source static super switch sync this throw true try type typedef var void when while with yield'.split())

OBJECT_MEMBERS = {'toString', 'hashCode', 'runtimeType', 'noSuchMethod'}
CORE_ANNOTATIONS = {'override', 'deprecated', 'pragma'}
# Match MontyInt's inclusive exact range across Dart backends.
PORTABLE_INT_LIMIT = 1 << 53
# Dollar escapes separate Python names from types and generator-owned locals.
FACTORY_LOCALS = set('supplement session state values functions p k self cls generatedFunctions bindingError invokeHandler invokeAsyncHandler coroutine validateAlias tryBind bindingValueIdentities'.split())
LOCAL_NAMES = FACTORY_LOCALS | set('args value key item entry raw positionalKeywords keywordCount'.split())

# Match the runtime's python_rules.dart sandbox module names.
SANDBOX_MODULE_NAMES = set('asyncio base64 binascii bisect collections copy csv dataclasses datetime decimal functools gc hashlib itertools json math os pathlib posixpath random re sys time tomllib typing unicodedata'.split())


def runtime_annotation(node):
    if node is None:
        return 'null'
    source = ast.unparse(node)
    builtin = source in ('int', 'str', 'bool', 'float', 'bytes', 'list', 'dict', 'tuple', 'set', 'object', 'None')
    return f'HostAnnotation({quote(source)}, isBuiltin: {str(builtin).lower()})'


def runtime_declaration(fn):
    positional = fn.args.posonlyargs + fn.args.args
    defaults = [None] * (len(positional) - len(fn.args.defaults)) + fn.args.defaults
    params = [(arg, default, 'positionalOnly' if arg in fn.args.posonlyargs else 'positionalOrKeyword') for arg, default in zip(positional, defaults)]
    if fn.args.vararg:
        params.append((fn.args.vararg, None, 'variadicPositional'))
    params.extend((arg, default, 'keywordOnly') for arg, default in zip(fn.args.kwonlyargs, fn.args.kw_defaults))
    if fn.args.kwarg:
        params.append((fn.args.kwarg, None, 'variadicKeyword'))
    tail = 'null'
    for arg, default, kind in reversed(params):
        default_source = quote(ast.unparse(default)) if default is not None else 'null'
        tail = f'HostParameter({quote(arg.arg)}, type: {runtime_annotation(arg.annotation)}, kind: HostParameterKind.{kind}, defaultSource: {default_source}, next: {tail})'
    docs = ast.get_docstring(fn)
    return f'HostDeclaration({quote(fn.name)}, firstParameter: {tail}, returnType: {runtime_annotation(fn.returns)}, docs: {quote(docs) if docs else "null"}, isAsync: {str(isinstance(fn, ast.AsyncFunctionDef)).lower()})'


class Lowering:
    def __init__(self, job):
        self.job = job
        try:
            self.source = textwrap.dedent(job['source'])
            self.indents = [len(a) - len(b) for a, b in zip(job['source'].splitlines(), self.source.splitlines())]
            self.tree = ast.parse(self.source, filename=job['source_path'])
        except SyntaxError as error:
            raise ValueError(f'{job["source_path"]}:{(error.lineno or 1) + job.get("source_line", 0)}:{(error.offset or 1) + self.indents[(error.lineno or 1)-1]}: MONTY_SYNTAX {error.msg}') from error
        if not job['name'].isidentifier() or keyword.iskeyword(job['name']):
            self.config_error('name', f'invalid module name: {job["name"]}. Use a Python identifier that is not a Python keyword')
        if not job['inline'] and job['name'] in SANDBOX_MODULE_NAMES:
            self.config_error('name', f'invalid module name: {job["name"]}. Choose a name not provided by the sandbox')
        if not re.fullmatch(r'[a-zA-Z][a-zA-Z0-9_]*', job['name']) or camel(job['name']) in KEYWORDS:
            self.config_error('name', 'invalid module name: ' + job['name'] + '; use an ASCII identifier whose camelCase form is not a Dart keyword')
        for node in ast.walk(self.tree):
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                if not node.name.isidentifier() or keyword.iskeyword(node.name):
                    self.error(node, f'invalid function name: {node.name}. Use a Python identifier that is not a Python keyword')
            if isinstance(node, ast.arg):
                if not node.arg.isidentifier() or keyword.iskeyword(node.arg):
                    self.error(node, f'invalid parameter name: {node.arg}. Use a Python identifier that is not a Python keyword')
        self.identifier_scopes = {}
        self.members = {}
        self.recipe_members = {}
        self.member_origins = {}
        self.union_types = {}
        self.imports = {}
        self.module_imports = {}
        self.aliases = {}
        for node in self.tree.body:
            if isinstance(node, ast.Import):
                for name in node.names:
                    local = name.asname or name.name.split('.')[0]
                    self.module_imports[local] = name.name if name.asname else local
            if isinstance(node, ast.ImportFrom):
                for name in node.names:
                    self.imports[name.asname or name.name] = (node.module, name.name)
        for node in self.tree.body:
            if isinstance(node, ast.AnnAssign):
                if not self.is_type_alias(node):
                    self.error(node, 'top-level annotated values are unsupported. Remove the value from the contract or declare a type alias with TypeAlias')
                if node.value is None:
                    self.error(node, 'type alias requires a value. Use Name: TypeAlias = T')
                self.aliases[node.target.id] = node.value
        self.codecs = job.get('codecs', {})
        for annotation, policy in self.codecs.items():
            if set(policy) != {'type', 'member'}:
                self.config_error('codecs', 'forbidden signature override in codec')
            if annotation in ('int', 'str', 'bool', 'float', 'bytes', 'None', 'Any', 'object'):
                self.config_error('codecs', 'forbidden signature override of intrinsic annotation: ' + annotation)
            if any(word in policy['type'] for word in ('Future', 'Object', 'dynamic', 'void')):
                self.config_error('codecs', 'codec must expose a synchronous concrete Dart type')
        self.context = ''
        self.class_exposures = {}
        integers = job.get('integers', 'BigInt')
        self.integer_policies = integers if isinstance(integers, dict) else {}
        self.ints = self.integer_policies.get('default', 'int') if isinstance(integers, dict) else integers
        if self.ints not in ('int', 'BigInt') or any(v not in ('int', 'BigInt') for v in self.integer_policies.values()):
            self.config_error('integers', 'integers must be int or BigInt')
        allowed = {'name', 'library', 'source', 'source_path', 'source_line', 'inline', 'form', 'stubs', 'supplement', 'codecs', 'integers', 'aliases', 'dependencies', 'capabilities', 'option_locations', 'package', 'source_column'}
        for key in job:
            if key not in allowed:
                self.config_error(key, f'forbidden signature override or unknown option: {key}')

    def error(self, node, message):
        line = getattr(node, 'lineno', 1)
        offset = getattr(node, 'col_offset', 0)
        text = self.source.splitlines()[line-1] if self.source.splitlines() else ''
        prefix = text.encode('utf-8')[:offset].decode('utf-8')
        column = len(prefix.encode('utf-16-le')) // 2 + 1 + (self.indents[line-1] if self.indents else 0) + (self.job.get('source_column', 0) if line == 1 else 0)
        code = 'MONTY_NAME_COLLISION' if 'collision' in message else ('MONTY_AMBIGUOUS_OVERLOAD' if message.startswith('ambiguous overload') else ('MONTY_SIGNATURE_OVERRIDE' if 'signature override' in message else 'MONTY_UNSUPPORTED_SOURCE'))
        raise ValueError(f'{self.job["source_path"]}:{line + self.job.get("source_line", 0)}:{column}: {code} {message}')

    def config_error(self, key, message):
        location = self.job.get('option_locations', {}).get(key)
        if location is None: self.error(self.tree, message)
        code = 'MONTY_SIGNATURE_OVERRIDE' if 'signature override' in message else 'MONTY_UNSUPPORTED_SOURCE'
        raise ValueError(f'{location["path"]}:{location["line"]}:{location["column"]}: {code} {message}')

    def member(self, name, typ, origin=None, *, recipe=False):
        if name in self.member_origins and self.member_origins[name] != origin:
            self.error(self.tree, f'supplement member collision: {name}; choose distinct aliases or policy members')
        self.member_origins[name] = origin
        name = self.identifier(name, self.tree, exact=True)
        if name in self.members and self.members[name] != typ:
            self.error(self.tree, 'supplement member collision: ' + name + '; choose distinct policy members')
        self.members[name] = typ
        if recipe:
            self.recipe_members[name] = typ
        return 'supplement.' + name

    def identifier(self, raw, node, *, scope=None, stem=False, exact=False, reserved=(), generated=False, unique=False, dollar=False):
        """Escape external names and reject ambiguous names within each Dart scope."""
        alias = raw if exact else self.job.get('aliases', {}).get(raw, camel(raw))
        pattern = r'[_$a-zA-Z][_$a-zA-Z0-9]*' if generated else r'[a-zA-Z][a-zA-Z0-9]*'
        if generated and any(alias in re.findall(r'[_$a-zA-Z][_$a-zA-Z0-9]*', policy['type']) for policy in self.codecs.values()):
            self.error(node, f'Dart name collision: {alias} names a codec type; choose a distinct module name or alias')
        if not re.fullmatch(pattern, alias):
            if exact:
                self.error(node, f'invalid Dart policy name: {raw}; choose an ASCII identifier in the module or codec configuration')
            self.error(node, f'Dart name requires explicit reversible alias: {raw}; set aliases[{raw!r}] to an ASCII Dart name')
        if not stem and not generated:
            codec_names = {word for policy in self.codecs.values()
                           for word in re.findall(r'[a-zA-Z][a-zA-Z0-9]*', policy['type'])}
            if dollar or alias in KEYWORDS | OBJECT_MEMBERS | CORE_ANNOTATIONS | {'int', 'double', 'bool', 'num'} | codec_names or alias[0].isupper():
                alias = '$' + alias
        if alias in reserved:
            self.error(node, f'Dart name collision: {raw} uses a generator local; choose an alias')
        if scope is not None:
            names = self.identifier_scopes.setdefault(scope, {})
            if alias in names and (unique or names[alias] != raw):
                self.error(node, f'Dart name collision: {raw} and {names[alias]}; choose distinct aliases')
            names[alias] = raw
        if not exact and raw in self.job.get('aliases', {}):
            field = 'alias' + ''.join(c if c.isascii() and c.isalnum() else 'U' + format(ord(c), '04x') for c in title(raw))
            self.member(field, 'DartAlias', ('alias', raw))
        return alias

    def checked_output(self, output):
        scope = ('library', object())
        for line in output.splitlines():
            match = re.match(r'(?:abstract interface class|final class|sealed class|const|final) ([\w$]+)', line)
            if not match and line and not line[0].isspace():
                match = re.match(r'.+? ([\w$]+)\(', line)
            if match:
                self.identifier(match[1], self.tree, scope=scope, exact=True, generated=True, unique=True)
        return output

    def is_type_alias(self, node):
        if not isinstance(node, ast.AnnAssign) or not isinstance(node.target, ast.Name):
            return False
        marker = ast.unparse(node.annotation)
        if isinstance(node.annotation, ast.Name) and node.annotation.id in self.imports:
            module, name = self.imports[node.annotation.id]
            marker = module + '.' + name
        if isinstance(node.annotation, ast.Attribute) and isinstance(node.annotation.value, ast.Name):
            module = self.module_imports.get(node.annotation.value.id, node.annotation.value.id)
            marker = module + '.' + node.annotation.attr
        return marker in ('TypeAlias', 'typing.TypeAlias', 'typing_extensions.TypeAlias')

    def resolve(self, annotation):
        # Expand module-local aliases. Imports remain qualified, never silently Any.
        if isinstance(annotation, ast.Name) and annotation.id in self.aliases:
            return self.resolve(self.aliases[annotation.id])
        if isinstance(annotation, ast.Name) and annotation.id in self.imports:
            module, name = self.imports[annotation.id]
            if module in ('typing', 'collections.abc'):
                return ast.copy_location(ast.Name(id=name), annotation)
            path = self.job.get('dependencies', {}).get(module)
            if path:
                dependency = ast.parse(pathlib.Path(path).read_text())
                for node in dependency.body:
                    if self.is_type_alias(node) and node.target.id == name and node.value is not None:
                        return node.value
        return annotation

    def integer_policy(self):
        typ = self.integer_policies.get(self.context, self.ints)
        name = camel(self.context.replace('.', '_')) + 'Integer' if self.context in self.integer_policies else 'integer'
        return typ, self.member(name, f'BindingCodec<{typ}>', ('integer', self.context if self.context in self.integer_policies else 'default'))

    def lower(self, annotation):
        if annotation is None:
            self.error(self.tree, 'missing annotation')
        annotation = self.resolve(annotation)
        text = ast.unparse(annotation)
        if isinstance(annotation, ast.Subscript) and ast.unparse(annotation.value) in ('Union', 'Optional'):
            arms = list(annotation.slice.elts) if isinstance(annotation.slice, ast.Tuple) else [annotation.slice]
            if ast.unparse(annotation.value) == 'Optional': arms.append(ast.Constant(value=None))
            expression = arms[0]
            for arm in arms[1:]: expression = ast.BinOp(left=expression, op=ast.BitOr(), right=arm)
            return self.lower(ast.copy_location(expression, annotation))
        if isinstance(annotation, ast.Subscript) and ast.unparse(annotation.value) == 'Literal':
            values = list(annotation.slice.elts) if isinstance(annotation.slice, ast.Tuple) else [annotation.slice]
            literals = [ast.literal_eval(value) for value in values]
            if not literals or any(type(value) is not type(literals[0]) for value in literals):
                self.error(annotation, 'Literal requires one scalar type')
            intrinsic = {str: 'str', int: 'int', bool: 'bool'}.get(type(literals[0]))
            if intrinsic is None: self.error(annotation, 'unsupported Literal value')
            typ, decode = self.lower(ast.copy_location(ast.Name(id=intrinsic), annotation))
            allowed = ', '.join(quote(v) if isinstance(v, str) else str(v).lower() for v in literals)
            return typ, lambda value: f"checkedLiteral({decode(value)}, const {{{allowed}}})"
        if text == 'tuple':
            return 'MontyTuple', lambda value: f"switch ({value}) {{ final MontyTuple tuple => tuple, _ => bindingError('expected tuple') }}"
        if text == 'dict':
            annotation = ast.copy_location(ast.Subscript(value=ast.Name(id='dict'), slice=ast.Tuple(elts=[ast.Name(id='str'), ast.Name(id='Any')])), annotation)
            text = ast.unparse(annotation)
        if text in self.codecs:
            policy = self.codecs[text]
            typ = policy['type']
            member = self.member(policy['member'], f'BindingCodec<{typ}>')
            self.nominal_name(annotation)
            return typ, lambda value: f'{member}.decode({value})'
        if text == 'int':
            typ, member = self.integer_policy()
            return typ, lambda value: f'{member}.decode({value})'
        if text == 'float':
            return 'double', lambda value: f"switch ({value}) {{ MontyFloat(:final value) => value, MontyInt(:final value) => value.toDouble(), MontyBool(:final value) => value ? 1.0 : 0.0, MontyBigInt(:final value) when value.toDouble().isFinite => value.toDouble(), MontyBigInt() => bindingError('integer too large to convert to float'), _ => bindingError('expected float, got ${{pythonType({value})}}') }}"
        if text in ('str', 'bool', 'float', 'bytes', 'None', 'Any', 'object'):
            typ, pattern = {'str': ('String', 'MontyString'), 'bool': ('bool', 'MontyBool'), 'float': ('double', 'MontyFloat'), 'bytes': ('List<int>', 'MontyBytes'), 'None': ('MontyNone', None), 'Any': ('MontyValue', None), 'object': ('MontyValue', None)}[text]
            if text in ('Any', 'object'):
                return typ, lambda value: value
            if text == 'None':
                return typ, lambda value: f"switch ({value}) {{ final MontyNone none => none, _ => bindingError('expected None') }}"
            return typ, lambda value: f"switch ({value}) {{ {pattern}(:final value) => value, _ => bindingError('expected {text}, got ${{pythonType({value})}}') }}"
        if isinstance(annotation, ast.BinOp) and isinstance(annotation.op, ast.BitOr):
            if ast.unparse(annotation.right) == 'None':
                typ, decode = self.lower(annotation.left)
                return typ + '?', lambda value: f'{value} is MontyNone ? null : {decode(value)}'
            left_type, left = self.lower(annotation.left)
            right_type, right = self.lower(annotation.right)
            union = self.union_types.setdefault(text, ('_$' + title(self.job['name']) + 'Union' + str(len(self.union_types)), left_type, right_type))[0]
            return union, lambda value: f"switch (tryBind(() => {left(value)})) {{ final value? => {union}Left(value), null => switch (tryBind(() => {right(value)})) {{ final value? => {union}Right(value), null => bindingError('expected {text}') }} }}"
        if isinstance(annotation, ast.Subscript):
            base = ast.unparse(annotation.value)
            if base == 'list':
                typ, decode = self.lower(annotation.slice)
                return f'List<{typ}>', lambda value: f"switch ({value}) {{ MontyList(:final items) => items.map((item) => {decode('item')}).toList(), _ => bindingError('expected list') }}"
            if base in ('dict', 'Mapping') and isinstance(annotation.slice, ast.Tuple):
                key, val = annotation.slice.elts
                if ast.unparse(key) != 'str':
                    self.error(annotation, 'only string mapping keys are supported')
                typ, decode = self.lower(val)
                return f'Map<String, {typ}>', lambda value: f"switch ({value}) {{ MontyDict(:final pairs) => {{ for (final (key, item) in pairs) switch (key) {{ MontyString(:final value) => value, _ => bindingError('expected str key') }}: {decode('item')} }}, _ => bindingError('expected mapping') }}"
        self.error(annotation, f'cannot lower annotation {text}. Supply a typed codec')

    def encode(self, annotation, value):
        annotation = self.resolve(annotation)
        text = ast.unparse(annotation)
        if isinstance(annotation, ast.Subscript) and ast.unparse(annotation.value) in ('Union', 'Optional'):
            arms = list(annotation.slice.elts) if isinstance(annotation.slice, ast.Tuple) else [annotation.slice]
            if ast.unparse(annotation.value) == 'Optional': arms.append(ast.Constant(value=None))
            expression = arms[0]
            for arm in arms[1:]: expression = ast.BinOp(left=expression, op=ast.BitOr(), right=arm)
            return self.encode(ast.copy_location(expression, annotation), value)
        if isinstance(annotation, ast.Subscript) and ast.unparse(annotation.value) == 'Literal':
            _, decode = self.lower(annotation)
            return f'MontyValue.fromDart({decode("MontyValue.fromDart(" + value + ")")})'
        if text == 'tuple': return value
        if text == 'dict':
            annotation = ast.copy_location(ast.Subscript(value=ast.Name(id='dict'), slice=ast.Tuple(elts=[ast.Name(id='str'), ast.Name(id='Any')])), annotation)
        if isinstance(annotation, ast.BinOp) and ast.unparse(annotation.right) != 'None':
            union, _ = self.lower(annotation)
            left = self.encode(annotation.left, 'value')
            right = self.encode(annotation.right, 'value')
            return f'switch ({value}) {{ {union}Left(:final value) => {left}, {union}Right(:final value) => {right} }}'
        if text in self.codecs:
            member = self.member(self.codecs[text]['member'], f'BindingCodec<{self.codecs[text]["type"]}>')
            return f'{member}.encode({value})'
        if text == 'bytes':
            return f'MontyBytes({value})'
        if text == 'int':
            _, member = self.integer_policy()
            return f'{member}.encode({value})'
        if text in ('Any', 'object', 'None'):
            return value
        if isinstance(annotation, ast.BinOp) and ast.unparse(annotation.right) == 'None':
            return f'encodeNullable({value}, (value) => {self.encode(annotation.left, "value")})'
        if isinstance(annotation, ast.Subscript):
            if ast.unparse(annotation.value) == 'list':
                return f'MontyList(({value}).map((item) => {self.encode(annotation.slice, "item")}).toList())'
            if ast.unparse(annotation.value) in ('dict', 'Mapping'):
                val = annotation.slice.elts[1]
                return f'MontyDict([for (final entry in ({value}).entries) (MontyString(entry.key), {self.encode(val, "entry.value")})])'
        return f'MontyValue.fromDart({value})'

    def default(self, node, key):
        if node is None:
            return f'bindingError({quote(key + ": missing required argument")})'
        value = ast.literal_eval(node)
        if value is Ellipsis or isinstance(value, (list, dict, set)):
            return self.member(camel(key.replace('.', '_')) + 'Default', 'MontyValue Function()', ('default', key)) + '()'
        if value is None: return 'const MontyNone()'
        if isinstance(value, bool): return f'const MontyBool({str(value).lower()})'
        if isinstance(value, int): return f'const MontyInt({value})'
        if isinstance(value, str): return f'const MontyString({quote(value)})'
        self.error(node, 'unsupported default recipe')

    def descriptor(self, annotation, *, exact=False):
        """Build recursive descriptors with canonical runtime representations."""
        if annotation is None:
            return None
        annotation = self.resolve(annotation)
        shape, children = self.type_parts(annotation)
        if shape == 'union':
            if not children:
                self.error(annotation, 'union must be nonempty. Declare at least one arm')
            # Explicit arm types prevent covariant inference from widening descriptors to Object?.
            arms = [self.descriptor(child, exact=True) for child in children]
            elements = ', '.join(arm.expression for arm in arms)
            return Descriptor('HostUnion', f'HostTypes.union([{elements}])',
                              uses_supplement=any(arm.uses_supplement for arm in arms))
        text = ast.unparse(annotation)
        if text in self.codecs:
            policy = self.codecs[text]
            typ = policy['type']
            codec = self.member(policy['member'], f'HostCodec<{typ}, MontyValue>', ('codec', text), recipe=True)
            name = self.nominal_name(annotation)
            return Descriptor(typ, (f'HostTypes.nominal<{typ}, MontyValue>({quote(name)}, payload: HostTypes.any, '
                                    f'codec: {codec}, codecId: {quote(name)}, codecVersion: 1)'),
                              uses_supplement=True)
        if shape == 'nullable':
            while self.type_parts(children[0])[0] == 'nullable':
                children = self.type_parts(children[0])[1]
            child = self.descriptor(children[0])
            typ = child.typ
            generic = f'<{typ}>' if exact else ''
            return Descriptor(typ if typ.endswith('?') else typ + '?',
                              f'HostTypes.nullable{generic}({child.expression})', child.uses_supplement)
        if shape in ('list', 'set', 'HostOptional'):
            child = self.descriptor(children[0])
            typ = child.typ
            dart = {'list': 'List', 'set': 'Set', 'HostOptional': 'HostOptional'}[shape]
            operation = 'omittable' if shape == 'HostOptional' else shape
            generic = f'<{typ}>' if exact else ''
            return Descriptor(f'{dart}<{typ}>', f'HostTypes.{operation}{generic}({child.expression})',
                              child.uses_supplement)
        if shape == 'dict':
            key_descriptor = self.descriptor(children[0])
            value_descriptor = self.descriptor(children[1])
            key, value = key_descriptor.typ, value_descriptor.typ
            generic = f'<{key}, {value}>' if exact else ''
            return Descriptor(f'Map<{key}, {value}>',
                              f'HostTypes.map{generic}({key_descriptor.expression}, {value_descriptor.expression})',
                              key_descriptor.uses_supplement or value_descriptor.uses_supplement)
        if shape == 'tuple':
            parts = [self.descriptor(child, exact=True) for child in children]
            elements = ', '.join(part.expression for part in parts)
            return Descriptor('List<Object?>', f'HostTypes.tuple([{elements}])',
                              uses_supplement=any(part.uses_supplement for part in parts))
        if shape == 'Literal':
            values = [ast.literal_eval(child) for child in children]
            base = {str: 'str', int: 'int', bool: 'bool', float: 'float', bytes: 'bytes', type(None): 'None'}[type(values[0])]
            child = self.descriptor(ast.copy_location(ast.Name(id=base), annotation))
            typ = child.typ
            expressions = [self.scalar_default(node, typ).split('.value(', 1)[1][:-1] for node in children]
            generic = f'<{typ}>' if exact else ''
            return Descriptor(typ, f'HostTypes.literal{generic}({child.expression}, [' + ', '.join(expressions) + '])',
                              child.uses_supplement)
        text = ast.unparse(annotation)
        if text == 'object':
            self.error(annotation, 'object has no runtime descriptor; use typing.Any for tagged MontyValue')
        if text == 'int':
            typ = self.integer_policies.get(self.context, self.ints)
            return Descriptor(typ, 'HostTypes.intValue' if typ == 'int' else 'HostTypes.bigInt', is_const=True)
        return {
            'str': Descriptor('String', 'HostTypes.string', is_const=True),
            'bool': Descriptor('bool', 'HostTypes.boolean', is_const=True),
            'float': Descriptor('double', 'HostTypes.floatValue', is_const=True),
            'bytes': Descriptor('Uint8List', 'HostTypes.bytes', is_const=True),
            'None': Descriptor('()', 'HostTypes.none', is_const=True),
            'Any': Descriptor('MontyValue', 'HostTypes.any', is_const=True),
        }.get(text)

    def nominal_name(self, annotation):
        """Keep imported identities qualified and local identities under their module."""
        text = ast.unparse(annotation)
        imported = False
        if isinstance(annotation, ast.Name) and annotation.id in self.imports:
            module, name = self.imports[annotation.id]
            text = module + '.' + name
            imported = True
        elif isinstance(annotation, ast.Attribute):
            root, *parts = text.split('.')
            text = '.'.join([self.module_imports.get(root, root), *parts])
            module, name = text.rsplit('.', 1)
            imported = True
        if imported:
            path = self.job.get('dependencies', {}).get(module)
            if path is None or not any(getattr(node, 'name', None) == name
                                       for node in ast.parse(pathlib.Path(path).read_text()).body):
                self.error(annotation, f'unresolved dependency {module}.{name}')
        elif '.' not in text:
            text = self.job['name'] + '.' + text
        if not all(part.isidentifier() and not keyword.iskeyword(part) for part in text.split('.')):
            self.error(annotation, 'nominal name must contain Python identifiers. Use a qualified class name')
        return text

    def validate_type_constraints(self, annotation):
        """Reject ADR-incompatible shapes even when another type defers routing."""
        if annotation is None:
            return
        annotation = self.resolve(annotation)
        if isinstance(annotation, ast.Subscript):
            name = ast.unparse(self.resolve(annotation.value)).removeprefix('typing.')
            if name in ('Union', 'Optional'):
                arms = list(annotation.slice.elts) if isinstance(annotation.slice, ast.Tuple) else [annotation.slice]
                if name == 'Optional' and len(arms) != 1:
                    self.error(annotation, 'Optional requires one type. Use Optional[Union[T1, T2]]')
                if name == 'Union' and not arms:
                    self.error(annotation, 'union must be nonempty. Declare at least one arm')
                for arm in arms:
                    self.validate_type_constraints(arm)
                return
        shape, children = self.type_parts(annotation)
        if shape == 'tuple':
            if not isinstance(annotation, ast.Subscript):
                self.error(annotation, 'bare tuple requires fixed elements. Use tuple[()] or tuple[int, str]')
            if any(isinstance(child, ast.Constant) and child.value is Ellipsis for child in children):
                self.error(annotation, 'host-callable declarations ADR requires fixed tuple elements. '
                           'Replace tuple[T, ...] with list[T] or tuple[T, T]')
        if shape == 'Literal':
            try:
                values = [ast.literal_eval(child) for child in children]
            except (ValueError, TypeError, SyntaxError):
                self.error(annotation, 'Literal requires scalar literal values')
            if len({type(value) for value in values}) > 1:
                self.error(annotation, 'host-callable declarations ADR requires one scalar base for Literal. '
                           'Use Literal[1, 2] or Literal["a", "b"] with one base type')
            if not values or type(values[0]) not in (str, int, bool, float, bytes, type(None)):
                self.error(annotation, 'Literal requires a nonempty set of scalar values')
            return
        for child in children:
            self.validate_type_constraints(child)

    def scalar_functions(self):
        """Select complete jobs within the recursive runtime function surface."""
        functions = []
        names = set()
        for node in self.tree.body:
            if isinstance(node, (ast.Import, ast.ImportFrom)):
                continue
            if isinstance(node, ast.Expr) and isinstance(node.value, ast.Constant) and isinstance(node.value.value, str):
                continue
            if isinstance(node, ast.ClassDef) and node.name in self.codecs:
                continue
            if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name) and node.target.id in self.aliases:
                continue
            if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                return None
            if node.name.startswith('_'):
                continue
            if node.name in names or node.decorator_list:
                return None
            names.add(node.name)
            for arg, _, _ in self.scalar_parameters(node):
                if not self.is_scalar_annotation(arg.annotation):
                    return None
            if not self.is_scalar_annotation(node.returns):
                return None
            functions.append(node)
        # Capability restrictions need the later registration adapter.
        if self.job.get('capabilities'):
            return None
        return functions

    def type_parts(self, annotation):
        """Read recursive annotation structure without allocating declaration state."""
        annotation = self.resolve(annotation)
        def union_arms(node):
            node = self.resolve(node)
            if isinstance(node, ast.BinOp) and isinstance(node.op, ast.BitOr):
                return union_arms(node.left) + union_arms(node.right)
            if isinstance(node, ast.Subscript):
                name = ast.unparse(self.resolve(node.value)).removeprefix('typing.')
                items = list(node.slice.elts) if isinstance(node.slice, ast.Tuple) else [node.slice]
                if name == 'Union':
                    if not items:
                        self.error(node, 'union must be nonempty. Declare at least one arm')
                    return [arm for item in items for arm in union_arms(item)]
                if name == 'Optional' and len(items) == 1:
                    return union_arms(items[0]) + [ast.Constant(value=None)]
            return [node]
        is_union = isinstance(annotation, ast.BinOp) and isinstance(annotation.op, ast.BitOr)
        if isinstance(annotation, ast.Subscript):
            name = ast.unparse(self.resolve(annotation.value)).removeprefix('typing.')
            if name == 'Optional' and isinstance(annotation.slice, ast.Tuple):
                return name, list(annotation.slice.elts)
            is_union |= name in ('Union', 'Optional')
        if is_union:
            arms = union_arms(annotation)
            nonnull = [arm for arm in arms if ast.unparse(arm) != 'None']
            if arms and not nonnull:
                return 'nullable', [ast.copy_location(ast.Constant(value=None), annotation)]
            if len(nonnull) != len(arms):
                inner = nonnull[0] if len(nonnull) == 1 else ast.copy_location(
                    ast.Subscript(value=ast.Name(id='Union'), slice=ast.Tuple(elts=nonnull)), annotation)
                return 'nullable', [inner]
            return 'union', arms
        if isinstance(annotation, ast.Subscript):
            name = ast.unparse(self.resolve(annotation.value))
            if name.startswith('typing.'):
                name = name[7:]
            children = list(annotation.slice.elts) if isinstance(annotation.slice, ast.Tuple) else [annotation.slice]
            return name, children
        return ast.unparse(annotation), []

    def is_scalar_annotation(self, annotation):
        """Classify the runtime surface without validation or context changes."""
        if annotation is None:
            return False
        shape, children = self.type_parts(annotation)
        if shape in ('Literal', 'tuple'):
            return shape == 'Literal' or all(
                isinstance(child, ast.Constant) and child.value is Ellipsis or self.is_scalar_annotation(child)
                for child in children)
        arity = {'nullable': 1, 'HostOptional': 1, 'list': 1, 'set': 1, 'dict': 2}
        if shape in arity:
            return len(children) == arity[shape] and all(self.is_scalar_annotation(child) for child in children)
        if shape == 'union':
            return all(self.is_scalar_annotation(child) for child in children)
        if ast.unparse(self.resolve(annotation)) in self.codecs:
            return True
        return shape in ('int', 'str', 'bool', 'float', 'bytes', 'None', 'Any', 'object')

    def scalar_parameters(self, fn):
        positional = fn.args.posonlyargs + fn.args.args
        defaults = [None] * (len(positional) - len(fn.args.defaults)) + fn.args.defaults
        params = [(arg, default, 'positionalOnly' if arg in fn.args.posonlyargs else 'positionalOrKeyword')
                  for arg, default in zip(positional, defaults)]
        if fn.args.vararg:
            params.append((fn.args.vararg, None, 'varArgs'))
        params += [(arg, default, 'keywordOnly') for arg, default in zip(fn.args.kwonlyargs, fn.args.kw_defaults)]
        if fn.args.kwarg:
            params.append((fn.args.kwarg, None, 'varKeywords'))
        return params

    def validate_default(self, node, value, annotation, typ):
        """Check literal values against recursive descriptors before creating recipes."""
        shape, children = self.type_parts(annotation)
        if shape == 'union':
            self.union_default_arm(node, value, children)
            return
        if ast.unparse(self.resolve(annotation)) in self.codecs:
            self.error(node, 'nominal default requires a typed recipe. Use = ... and supply HostDefault.recipe')
        if shape == 'Any':
            return
        if shape == 'nullable':
            if value is not None:
                self.validate_default(node, value, children[0], typ)
            return
        if value is None and shape != 'None' and not (
                shape == 'Literal' and any(ast.literal_eval(child) is None for child in children)):
            self.error(node, f'default does not match {typ}. Use Optional[T] or T | None for a None default')
        if shape == 'Literal':
            allowed = [ast.literal_eval(child) for child in children]
            if not any(type(value) is type(item) and value == item for item in allowed):
                self.error(node, 'default must be a declared Literal value')
            return
        compatible_types = {
            'None': (type(None),), 'bool': (bool,), 'int': (int, bool),
            'float': (int, float, bool), 'str': (str,), 'bytes': (bytes,),
            'list': (list,), 'set': (set,), 'dict': (dict,), 'tuple': (tuple,),
        }
        if type(value) not in compatible_types.get(shape, ()):
            self.error(node, f'default does not match {typ}; use a compatible literal or change the parameter annotation')
        if shape == 'int':
            self.validate_numeric_default(node, value, self.descriptor(annotation).typ)
        elif shape == 'float':
            self.validate_numeric_default(node, value, 'double')
        if shape in ('list', 'set'):
            for item in value:
                self.validate_default(node, item, children[0], typ)
        elif shape == 'dict':
            for key, item in value.items():
                self.validate_default(node, key, children[0], typ)
                self.validate_default(node, item, children[1], typ)
        elif shape == 'tuple':
            if len(value) != len(children):
                self.error(node, f'default does not match {typ}; use a compatible literal or change the parameter annotation')
            for item, child in zip(value, children):
                self.validate_default(node, item, child, typ)

    def union_default_arm(self, node, value, children):
        """Prefer exact Python kinds, then validate arms in declaration order."""
        def exact_kind(child):
            shape, parts = self.type_parts(child)
            if shape == 'nullable':
                return value is None or exact_kind(parts[0])
            if shape == 'Literal':
                return type(value) is type(ast.literal_eval(parts[0]))
            return shape == {type(None): 'None', bool: 'bool', int: 'int',
                             float: 'float', str: 'str', bytes: 'bytes',
                             list: 'list', set: 'set', dict: 'dict', tuple: 'tuple'}.get(type(value))
        ordered = sorted(enumerate(children), key=lambda item: not exact_kind(item[1]))
        for index, child in ordered:
            try:
                self.validate_default(node, value, child, self.descriptor(child).typ)
            except ValueError:
                continue
            return index, child
        self.error(node, 'union default matches no arm. Use a compatible literal or a typed recipe with = ...')

    def validate_numeric_default(self, node, value, typ):
        """Apply scalar numeric bounds at every descriptor depth."""
        if typ == 'int' and abs(value) > PORTABLE_INT_LIMIT:
            self.error(node, 'int default exceeds portable range. Use BigInt')
        if typ == 'double':
            try:
                float(value)
            except OverflowError:
                self.error(node, 'float default must be finite')

    def default_uses_supplement(self, value, typ):
        """Identify recipe defaults from Python values and their Dart representation."""
        def needs_recipe(item):
            return item is Ellipsis or isinstance(item, (list, dict, set)) or (
                isinstance(item, tuple) and any(needs_recipe(child) for child in item))
        return needs_recipe(value) or isinstance(value, tuple) and typ != 'MontyValue'

    def scalar_default(self, node, typ, annotation=None):
        """Keep recipe identity in typed supplements and literals in declaration data."""
        try:
            value = ast.literal_eval(node)
        except (ValueError, TypeError, SyntaxError):
            self.error(node, 'default must be a literal or ellipsis')
        if value is Ellipsis and annotation is not None and self.type_parts(annotation)[0] == 'HostOptional':
            self.error(node, 'host-callable declarations ADR defines HostOptional[T] without a default. Remove = ... to preserve omission')
        if value is not Ellipsis:
            if annotation is None:
                annotation = ast.Name(id={
                    '()': 'None', 'bool': 'bool', 'int': 'int', 'BigInt': 'int',
                    'double': 'float', 'String': 'str', 'Uint8List': 'bytes',
                    'MontyValue': 'Any',
                }[typ])
            self.validate_default(node, value, annotation, typ)
        if value is None and typ.endswith('?'):
            return f'HostDefault<{typ}>.value(null)'
        if typ.endswith('?') and value is not Ellipsis and not isinstance(value, (list, dict, set, tuple)):
            inner = self.scalar_default(node, typ[:-1], self.type_parts(annotation)[1][0])
            return f'HostDefault<{typ}>.value(' + inner.split('.value(', 1)[1]
        if self.default_uses_supplement(value, typ):
            owner, parameter = self.context.split('.')
            owner = self.identifier(owner, node, stem=True)
            parameter = self.identifier(parameter, node, stem=True)
            name = camel(owner + '_' + parameter) + 'Default'
            return self.member(name, f'HostDefault<{typ}>', ('default', self.context), recipe=True)
        if typ == 'HostUnion':
            index, child = self.union_default_arm(node, value, self.type_parts(annotation)[1])
            inner = self.scalar_default(node, self.descriptor(child).typ, child)
            expression = inner.split('.value(', 1)[1][:-1]
            return f'HostDefault<HostUnion>.value(HostUnion({index}, {expression}))'
        expression = None
        if typ == 'MontyValue':
            expression = self.tagged_default(node, value)
        elif typ == '()' and value is None:
            expression = '()'
        elif typ == 'bool' and type(value) is bool:
            expression = str(value).lower()
        elif typ in ('int', 'BigInt') and type(value) in (int, bool):
            value = int(value)
            if typ == 'int':
                self.validate_numeric_default(node, value, typ)
                expression = str(value)
            else:
                expression = f'BigInt.parse({quote(str(value))})'
        elif typ == 'double' and type(value) in (int, float, bool):
            self.validate_numeric_default(node, value, typ)
            number = float(value)
            expression = self.float_default(number)
        elif typ == 'String' and type(value) is str:
            expression = quote(value)
        elif typ == 'Uint8List' and type(value) is bytes:
            expression = 'Uint8List.fromList([' + ', '.join(map(str, value)) + '])'
        if expression is None:
            self.error(node, f'default does not match {typ}')
        return f'HostDefault<{typ}>.value({expression})'

    def float_default(self, value):
        if math.isinf(value):
            return 'double.negativeInfinity' if value < 0 else 'double.infinity'
        return repr(value)

    def tagged_default(self, node, value):
        if value is None:
            return 'const MontyNone()'
        if type(value) is bool:
            return f'const MontyBool({str(value).lower()})'
        if type(value) is int:
            if abs(value) <= PORTABLE_INT_LIMIT:
                return f'const MontyInt({value})'
            return f'MontyBigInt(BigInt.parse({quote(str(value))}))'
        if type(value) is float:
            return f'const MontyFloat({self.float_default(value)})'
        if type(value) is str:
            return f'const MontyString({quote(value)})'
        if type(value) is bytes:
            return 'MontyBytes([' + ', '.join(map(str, value)) + '])'
        if type(value) is tuple:
            return 'MontyTuple([' + ', '.join(self.tagged_default(node, item) for item in value) + '])'
        self.error(node, 'unsupported tagged default')

    def emit_scalar_registration(self, entries, base, module_name, module_docs):
        """Keep the pending H5 registration boundary in one emitter method."""
        job = self.job
        factory = '_$' + job['name'] + ('Functions' if job['inline'] else 'Module')
        lines = [f'abstract interface class {base} {{',
                 '  String get name;', '  String? get docs;',
                 '  HostCallableShape get shape;', '}']
        for entry in entries:
            method, args, result, declaration = entry['callback']
            signature_type = f'HostSignature<{entry["product"]}, {entry["result"]}>'
            if entry['has_recipe']:
                constructor = f'  {declaration[1]}(this.callback, _${title(job["name"])}Supplement supplement) : signature = {entry["signature"]}(supplement);'
                shape = f'HostCallableShape(parameters: signature.shape.parameters, result: signature.shape.result, isAsync: {str(entry["is_async"]).lower()})'
                signature_member = f'  final {signature_type} signature;'
                shape_member = f'  late final HostCallableShape shape = {shape};'
            else:
                constructor = f'  const {declaration[1]}(this.callback);'
                shape = entry['shape']
                signature_member = f'  {signature_type} get signature => {entry["signature"]};'
                shape_member = f'  HostCallableShape get shape => {shape};'
            lines += [f'final class {declaration[1]} implements {base} {{',
                      constructor,
                      '  @override', f'  String get name => {quote(declaration[0])};',
                      '  @override', f'  String? get docs => {entry["docs"]};',
                      '  @override', shape_member,
                      f'  final {result} Function({args} args) callback;',
                      f'  {result} call({args} args) => callback(args);',
                      signature_member,
                      f'  {args} arguments({entry["product"]} value) => {args}({entry["unpack"]});', '}']
        if not job['inline']:
            module = '_$' + title(module_name) + 'ModuleDeclarations'
            lines += [f'final class {module} {{', f'  const {module}(this.functions);',
                      f'  String get name => {quote(module_name)};',
                      f'  String? get docs => {quote(module_docs) if module_docs else "null"};',
                      f'  final Map<String, {base}> functions;', '}']
        return_type = f'Map<String, {base}>' if job['inline'] else module
        lines.append(f'{return_type} {factory}(' + ('{' if entries else ') {'))
        if any(entry['has_recipe'] for entry in entries):
            lines.append(f'  required _${title(job["name"])}Supplement supplement,')
        for entry in entries:
            method, args, result, declaration = entry['callback']
            lines.append(f'  required {result} Function({args} args) {entry["parameter"]},')
        if entries:
            lines.append('}) {')
        lines.append('  return ' + ('' if job['inline'] else module + '(') + 'Map.unmodifiable({')
        for entry in entries:
            method, args, result, declaration = entry['callback']
            suffix = ', supplement' if entry['has_recipe'] else ''
            lines.append(f'    {quote(declaration[0])}: {declaration[1]}({entry["parameter"]}{suffix}),')
        lines += ['  });' if job['inline'] else '  }));', '}']
        if job['form'] == 'class':
            lines.append(f'abstract interface class _${title(job["name"])}Host {{')
            for entry in entries:
                method, args, result, declaration = entry['callback']
                lines.append(f'  {result} {method}({args} args);')
            lines.append('}')
        return lines

    def emit_scalars(self, functions):
        """Emit handler-free shapes and typed callbacks without raw registration."""
        mod = title(self.identifier(camel(self.job['name']), self.tree, stem=True, exact=True))
        base = '_$' + mod + 'Declaration'
        lines = []
        entries = []
        used = set()
        for fn in functions:
            method = self.identifier(fn.name, fn, scope='methods')
            if title(method.lstrip('$')) in used:
                self.error(fn, 'Dart name collision: ' + fn.name + '; choose distinct aliases')
            used.add(title(method.lstrip('$')))
            prefix = '_$' + mod + title(method.lstrip('$'))
            args_class = prefix + 'Args'
            declaration = prefix + 'Declaration'
            params = self.scalar_parameters(fn)
            fields = [self.identifier(arg.arg, arg, scope=('args', id(fn))) for arg, _, _ in params]
            has_recipe = False
            positional_optional = False
            if len(set(fields)) != len(fields):
                self.error(fn, 'Dart parameter name collision; choose distinct aliases')
            descriptors = []
            builders = []
            types = []
            lines += [f'final class {args_class} {{',
                      f'  const {args_class}(' + ', '.join('this.' + f for f in fields) + ');']
            for (arg, default, kind), field in zip(params, fields):
                self.context = fn.name + '.' + arg.arg
                parameter = self.descriptor(arg.annotation)
                typ, descriptor = parameter.typ, parameter.expression
                if kind in ('positionalOnly', 'positionalOrKeyword'):
                    optional = default is not None or self.type_parts(arg.annotation)[0] == 'HostOptional'
                    if positional_optional and not optional:
                        self.error(arg, 'required positional parameter follows an omittable parameter or default. '
                                   'Move required parameters first or make this parameter keyword-only with *')
                    positional_optional = optional
                field_type = f'List<{typ}>' if kind == 'varArgs' else f'Map<String, {typ}>' if kind == 'varKeywords' else typ
                types.append(field_type)
                lines.append(f'  final {field_type} {field};')
                marker = self.scalar_default(default, typ, arg.annotation) if default is not None else None
                has_recipe |= parameter.uses_supplement or (default is not None and
                    self.default_uses_supplement(ast.literal_eval(default), typ))
                suffix = f', defaultValue: {marker}' if marker else ''
                const = 'const ' if marker is None and parameter.is_const else ''
                descriptors.append(f'{const}HostParameter<{typ}>.{kind}({quote(arg.arg)}, {descriptor}{suffix})')
                if kind in ('varArgs', 'varKeywords'):
                    builders.append(f'{kind}({quote(arg.arg)}, {descriptor})')
                else:
                    operation = 'and' if builders else 'parameter'
                    builders.append(f'{operation}({descriptors[-1]})')
            lines.append('}')
            self.context = fn.name + '.return'
            returned = self.descriptor(fn.returns)
            result, descriptor = returned.typ, returned.expression
            has_recipe |= returned.uses_supplement
            is_async = isinstance(fn, ast.AsyncFunctionDef)
            callback_result = f'Future<{result}>' if is_async else result
            docs = ast.get_docstring(fn)
            shape = prefix + 'Shape'
            signature = prefix + 'Signature'
            product = types[0] if types else '()'
            values = ['value'] if types else []
            for typ in types[1:]:
                product = f'({product}, {typ})'
                values = [value.replace('value', 'value.$1', 1) for value in values] + ['value.$2']
            builder = 'HostSignature.' + ('.'.join(builders) if builders else 'empty()')
            supplement = '_$' + mod + 'Supplement'
            signature_head = f'HostSignature<{product}, {result}> {signature}({supplement} supplement) =>' if has_recipe else f'final {signature} ='
            lines += [f'{signature_head} {builder}.returns({descriptor});']
            if has_recipe:
                lines += [f'HostCallableShape {shape}({supplement} supplement) {{',
                          f'  final signature = {signature}(supplement);',
                          '  return HostCallableShape(',
                          '    parameters: signature.shape.parameters,',
                          '    result: signature.shape.result,',
                          f'    isAsync: {str(is_async).lower()},', '  );', '}']
            else:
                lines += [f'final {shape} = HostCallableShape(',
                          f'  parameters: {signature}.shape.parameters,',
                          f'  result: {signature}.shape.result,',
                          f'  isAsync: {str(is_async).lower()},', ');']
            entries.append(dict(callback=(method, args_class, callback_result, (fn.name, declaration)),
                                parameter=self.identifier(fn.name, fn, scope='factory', dollar=True),
                                signature=signature, product=product, result=result,
                                unpack=', '.join(values), shape=shape, parameters=descriptors,
                                has_recipe=has_recipe, is_async=is_async, docs=quote(docs) if docs else 'null'))
        recipe_members = self.recipe_members
        if recipe_members:
            supplement = '_$' + mod + 'Supplement'
            lines += [f'final class {supplement} {{',
                      f'  const {supplement}({{' + ', '.join('required this.' + name for name in recipe_members) + '});']
            lines += [f'  final {typ} {name};' for name, typ in recipe_members.items()]
            lines.append('}')
        lines += self.emit_scalar_registration(entries, base, self.job['name'], ast.get_docstring(self.tree))
        return self.checked_output('\n'.join(lines))

    def emit(self):
        for node in ast.walk(self.tree):
            if isinstance(node, ast.arg):
                self.validate_type_constraints(node.annotation)
            elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                self.validate_type_constraints(node.returns)
        scalar_functions = self.scalar_functions()
        self.context = ''
        if scalar_functions is not None:
            return self.emit_scalars(scalar_functions)
        job = self.job
        mod = title(self.identifier(camel(job['name']), self.tree, stem=True, exact=True))
        functions = {}
        for node in self.tree.body:
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and not node.name.startswith('_'):
                functions.setdefault(node.name, []).append(node)
        classes = [n for n in self.tree.body if isinstance(n, ast.ClassDef) and n.name not in self.codecs]
        member_info = {}
        class_fields = {}
        for node in classes:
            self.class_exposures[node.name] = self.class_exposure(node)
            policy = self.class_exposures[node.name]
            def permitted(name, key):
                values = policy[key]
                return values == 'all' or name in values
            node.body = [member for member in node.body
                         if not (isinstance(member, ast.Assign) and len(member.targets) == 1 and
                                 isinstance(member.targets[0], ast.Name) and
                                 member.targets[0].id == '__monty_exposure__')
                         and (not isinstance(member, ast.AnnAssign) or
                              permitted(member.target.id, 'eager_attrs') or
                              permitted(member.target.id, 'lazy_attrs'))
                         and (not isinstance(member, (ast.FunctionDef, ast.AsyncFunctionDef)) or
                              (any(ast.unparse(decorator) == 'property' for decorator in member.decorator_list) and
                               permitted(member.name, 'lazy_attrs')) or
                              (member.name != '__init__' and permitted(member.name, 'allowed_methods')) or
                              (member.name == '__init__' and policy['init']))]
            fields = [n for n in node.body if isinstance(n, ast.AnnAssign)]
            class_fields[node.name] = fields
            methods = [n for n in node.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))]
            if any(ast.unparse(d) == 'dataclass' for d in node.decorator_list) and self.class_exposures[node.name]['init']:
                init = ast.parse('def __init__(self) -> None: ...').body[0]
                init.args.args += [ast.arg(arg=f.target.id, annotation=f.annotation) for f in fields]
                init.args.defaults = [f.value for f in fields if f.value is not None]
                methods.insert(0, init)
            for original in methods:
                fn = copy.deepcopy(original)
                decorators = [ast.unparse(d) for d in fn.decorator_list]
                kind = 'static' if 'staticmethod' in decorators else ('class' if 'classmethod' in decorators else ('property' if 'property' in decorators else 'instance'))
                if kind != 'static':
                    if fn.args.posonlyargs: fn.args.posonlyargs.pop(0)
                    else: fn.args.args.pop(0)
                fn.name = node.name[:1].lower() + node.name[1:] + '_' + ('construct' if original.name == '__init__' else original.name)
                if fn.name in functions:
                    self.error(original, f'Dart name collision: {fn.name}; choose distinct class or function names')
                functions[fn.name] = [fn]
                member_info[fn.name] = (node, original, kind)
        lines, handlers, groups = [], [], []
        for node in classes:
            cls = '_$' + mod + title(self.identifier(node.name, node, stem=True))
            fields = class_fields[node.name]
            for field in fields:
                self.identifier(field.target.id, field, scope=('class', id(node)), unique=True)
            lines += [f'final class {cls} {{', f'  {cls}(' + ', '.join('this.' + self.identifier(f.target.id, f) for f in fields) + ');']
            for field in fields:
                typ, _ = self.lower(field.annotation)
                lines += [f'  {typ} {self.identifier(field.target.id, field)};']
            lines += ['}']
        profiles = json.loads(presentations(self)['declarations.json'])['capabilities']
        used = set()
        def overlapping(a, b):
            left, right = ast.unparse(a), ast.unparse(b)
            if left == right: return True
            if left in ('int', 'bool', 'float') and right in ('int', 'bool', 'float'): return True
            if isinstance(a, ast.Subscript) and isinstance(b, ast.Subscript):
                return ast.unparse(a.value) == ast.unparse(b.value) and ast.unparse(a.value) in ('list', 'dict', 'set', 'Mapping')
            return False
        for name, overloads in functions.items():
            for index, first in enumerate(overloads):
                for second in overloads[index+1:]:
                    a = first.args.posonlyargs + first.args.args + first.args.kwonlyargs
                    b = second.args.posonlyargs + second.args.args + second.args.kwonlyargs
                    if len(a) == len(b) and all(overlapping(x.annotation, y.annotation) for x, y in zip(a, b)):
                        self.error(second, 'ambiguous overload predicates: ' + name)
            display_name = (member_info[name][0].name + '.' + member_info[name][1].name
                            if name in member_info else name)
            method = self.identifier(name, overloads[0], scope='methods', reserved=FACTORY_LOCALS | {prefix + node.name for prefix in ('host', 'class') for node in classes})
            if method in used: self.error(overloads[0], 'Dart name collision: ' + name)
            used.add(method)
            variants = []
            for index, fn in enumerate(overloads):
                suffix = str(index + 1) if len(overloads) > 1 else ''
                handler = method + suffix
                self.identifier(handler.lstrip('$'), fn, scope='handlers', exact=True)
                cls = '_$' + mod + title(handler) + 'Args'
                decoder = '_$decode' + mod + title(handler)
                self.context = name + '.return'
                ret, _ = self.lower(fn.returns)
                if isinstance(fn, ast.AsyncFunctionDef):
                    ret = f'Future<{ret}>'
                else:
                    ret = f'FutureOr<{ret}>'
                handlers.append((handler, cls, ret, isinstance(fn, ast.AsyncFunctionDef)))
                positional = fn.args.posonlyargs + fn.args.args
                params = list(zip(positional, [None]*(len(positional)-len(fn.args.defaults)) + fn.args.defaults)) + list(zip(fn.args.kwonlyargs, fn.args.kw_defaults))
                packs = [(fn.args.vararg, 'list'), (fn.args.kwarg, 'dict')]
                pack_args = [a for a, _ in packs if a is not None]
                fields = [self.identifier(arg.arg, arg, scope=('args', id(fn))) for arg, _ in params] + [self.identifier(a.arg, a, scope=('args', id(fn))) for a in pack_args]
                if len(set(fields)) != len(fields): self.error(fn, 'Dart parameter name collision; choose distinct aliases')
                lines += [f'/// `{ast.unparse(fn).splitlines()[0]}`', f'final class {cls} {{', f'  const {cls}(' + ', '.join('this.' + field for field in fields) + ');']
                for (arg, default), field in zip(params, fields):
                    self.context = name + '.' + arg.arg
                    typ, _ = self.lower(arg.annotation)
                    lines += [f'  /// Python `{arg.arg}: {ast.unparse(arg.annotation)}`.', f'  final {typ} {field};']
                for arg, kind in packs:
                    if arg is not None:
                        self.context = name + '.' + arg.arg
                        typ, _ = self.lower(arg.annotation)
                        typ = f'List<{typ}>' if kind == 'list' else f'Map<String, {typ}>'
                        lines += [f'  final {typ} {self.identifier(arg.arg, arg)};']
                lines += ['}', f'{cls} {decoder}(List<MontyValue> p, Map<String, MontyValue> k, _$' + mod + 'Supplement supplement, BindingSession session) {']
                overload_profiles = [p for p in profiles if p['name'] == name]
                profile = overload_profiles[index] if index < len(overload_profiles) else {'accepted': True, 'refused_parameters': []}
                if not profile['accepted']:
                    lines += [f"  if (session.narrowed) bindingError('{display_name}() capability is outside the narrowed profile');"]
                for refused in profile['refused_parameters']:
                    position = next((i for i, (arg, _) in enumerate(params[:len(positional)]) if arg.arg == refused), None)
                    supplied = (f'p.length > {position} || ' if position is not None else '') + f'k.containsKey({quote(refused)})'
                    lines += [f"  if (session.narrowed && ({supplied})) bindingError('{display_name}() argument {refused} is outside the narrowed profile');"]
                keys = [arg.arg for arg, _ in params if arg not in fn.args.posonlyargs]
                # CPython validates keywords before positional count and missing arguments.
                posonly = [arg.arg for arg in fn.args.posonlyargs]
                if fn.args.kwarg is None:
                    lines += ['  for (final key in k.keys) {']
                for i, (arg, _) in enumerate(params[:len(positional)]):
                    if arg.arg in keys:
                        condition = f'key == {quote(arg.arg)} && p.length > {i}' if fn.args.kwarg is None else f'p.length > {i} && k.containsKey({quote(arg.arg)})'
                        lines += [f'  if ({condition}) bindingError("{display_name}() got multiple values for argument \'{arg.arg}\'");']
                if fn.args.kwarg is None:
                    if posonly:
                        lines += ['  final positionalKeywords = <String>[' + ', '.join(f'if (k.containsKey({quote(key)})) {quote(key)}' for key in posonly) + '];',
                                  '  if (!<String>{' + ', '.join(quote(key) for key in keys) + '}.contains(key) && positionalKeywords.isNotEmpty) bindingError("' + display_name + '() got some positional-only arguments passed as keyword arguments: \'${positionalKeywords.join(", ")}\'");']
                    lines += ['    if (!<String>{' + ', '.join(quote(key) for key in keys) + f'}}.contains(key)) unexpectedKeyword({quote(display_name)}, key, <String>[' + ', '.join(quote(key) for key in keys) + ']);', '  }']
                required = len(positional) - len(fn.args.defaults)
                count = str(len(positional)) if not fn.args.defaults else f'from {required} to {len(positional)}'
                noun = 'argument' if len(positional) == 1 else 'arguments'
                if fn.args.vararg is None: lines += [f'  if (p.length > {len(positional)}) {{', '    final keywordCount = <String>{' + ', '.join(quote(arg.arg) for arg in fn.args.kwonlyargs) + '}.where(k.containsKey).length;', f'    tooManyArguments({quote(display_name)}, {quote(count)}, {quote(noun)}, p.length, keywordCount);', '  }']
                for kind, selected in [('positional', params[:len(positional)]), ('keyword-only', params[len(positional):])]:
                    tests = []
                    for arg, default in selected:
                        if default is not None: continue
                        i = next(i for i, (a, _) in enumerate(params) if a is arg)
                        absent = (f'p.length <= {i}' if i < len(positional) else 'true') + (f' && !k.containsKey({quote(arg.arg)})' if arg.arg in keys else '')
                        tests.append(f'if ({absent}) {quote(arg.arg)}')
                    if tests:
                        lines += [f'  missingArguments({quote(display_name)}, {quote(kind)}, <String>[' + ', '.join(tests) + ']);']
                for i, (arg, default) in enumerate(params):
                    key = arg.arg
                    fallback = self.default(default, name + '.' + key)
                    expr = (f'p.length > {i} ? p[{i}] : ' if i < len(positional) else '') + (f'k[{quote(key)}] ?? ' if key in keys else '') + fallback
                    self.context = name + '.' + arg.arg
                    _, decode = self.lower(arg.annotation)
                    absent = (f'p.length <= {i}' if i < len(positional) else 'true') + (f' && !k.containsKey({quote(key)})' if key in keys else '')
                    decoded = f'decodeArgument({quote(display_name)}, {quote(key)}, () => {decode("raw"+str(i))})'
                    if default is not None and (ast.literal_eval(default) is Ellipsis or isinstance(ast.literal_eval(default), (list, dict, set))):
                        recipe = fallback[:-2]
                        decoded = f'{absent} ? session.defaultValue({quote(job.get("package", "") + "/" + job["library"] + "::" + job["name"] + "." + handler + "." + key)}, {recipe}, (raw) => {decode("raw")}, (value) => {self.encode(arg.annotation, "value")}) : {decoded}'
                        # The recipe runs only through the session cache.
                        expr = expr[:-len(fallback)] + 'const MontyNone()'
                    lines += [f'  final raw{i} = {expr};', f'  final value{i} = {decoded};']
                values = [f'value{i}' for i in range(len(params))]
                for arg, kind in packs:
                    if arg is None: continue
                    self.context = name + '.' + arg.arg
                    _, decode = self.lower(arg.annotation)
                    field = self.identifier(arg.arg, arg, scope=('variadic locals', id(fn)), dollar=True)
                    if kind == 'list':
                        expr = f'p.skip({len(positional)}).map((item) => {decode("item")}).toList()'
                    else:
                        keys_expr = '<String>{' + ', '.join(quote(key) for key in keys) + '}'
                        expr = f'{{for (final entry in k.entries) if (!{keys_expr}.contains(entry.key)) entry.key: {decode("entry.value")}}}'
                    lines += [f'  final {field} = decodeArgument({quote(name)}, {quote(arg.arg)}, () => {expr});']
                    values.append(field)
                lines += [f'  return {cls}(' + ', '.join(values) + ');', '}']
                variants.append((handler, decoder, cls, fn.returns, isinstance(fn, ast.AsyncFunctionDef)))
            groups.append((name, variants))
        # Generated required constructor means missing policy entries are analyzer errors.
        supplement = '_$' + mod + 'Supplement'
        lines += [f'final class {supplement} {{', f'  const {supplement}(' + ('{' + ', '.join('required this.'+name for name in self.members) + '}' if self.members else '') + ');']
        lines += [f'  final {typ} {name};' for name, typ in self.members.items()]
        lines += ['}']
        factory = '_$' + job['name'] + ('Functions' if job['inline'] else 'Module')
        has_values = bool(classes) or any(isinstance(n, ast.AnnAssign) and n.value is not None and isinstance(n.value, ast.Constant) for n in self.tree.body)
        result = ('Map<String, MontyValue>' if has_values else 'Map<String, ExternalFunction>') if job['inline'] else 'ExternalModule'
        lines += [f'{result} {factory}({{required {supplement} supplement, BindingSession? session,']
        for handler, cls, ret, _ in handlers:
            info = next((v for k, v in member_info.items() if self.identifier(k, v[1]) == handler), None)
            receiver = ''
            if info:
                node, original, kind = info
                if original.name == '__init__': ret = '_$' + mod + title(self.identifier(node.name, node, stem=True))
                elif kind in ('instance', 'property'): receiver = '_$' + mod + title(self.identifier(node.name, node, stem=True)) + ' self, '
                elif kind == 'class': receiver = 'HostClass<_$' + mod + title(self.identifier(node.name, node, stem=True)) + '> cls, '
            lines += [f'  required {ret} Function({receiver}{cls} args) {handler},']
        lines += ['}) {', '  final state = session ?? BindingSession();']
        if any(original.name != '__init__' and not isinstance(original, ast.AsyncFunctionDef)
               for owner, original, kind in member_info.values()):
            lines += ['  FutureOr<MontyValue> _$encodeMember<T>(FutureOr<T> result, MontyValue Function(T) encode) {',
                      '    if (result is Future<T>) return (() async => encode(await result))();',
                      '    return encode(result);', '  }']
        for raw, alias in job.get('aliases', {}).items():
            field = 'alias' + ''.join(c if c.isascii() and c.isalnum() else 'U' + format(ord(c), '04x') for c in title(raw))
            field = self.identifier(field, self.tree, exact=True)
            if field in self.members:
                lines += [f'  validateAlias(supplement.{field}, {quote(raw)}, {quote(alias)});']
        if has_values:
            lines += ['  final values = <String, MontyValue>{};']
            for node in self.tree.body:
                if isinstance(node, ast.AnnAssign) and isinstance(node.value, ast.Constant):
                    lines += [f'  values[{quote(node.target.id)}] = {self.default(node.value, node.target.id)};']
            for node in classes:
                name = self.identifier(node.name, node, stem=True)
                cls = '_$' + mod + title(name)
                datatype = any(ast.unparse(d) == 'dataclass' for d in node.decorator_list)
                members = 'null'
                for field in reversed(class_fields[node.name]):
                    members = f'HostDeclaration({quote(field.target.id)}, kind: HostDeclarationKind.attribute, type: {runtime_annotation(field.annotation)}, next: {members})'
                for key, (owner, original, kind) in reversed(list(member_info.items())):
                    if owner is node:
                        decl = runtime_declaration(original)
                        members = decl[:-1] + ', next: ' + members + ')'
                lines += [f'  late final HostClass<{cls}> host{name};', f'  host{name} = HostClass<{cls}>({quote(node.name)}, isDataclass: {str(datatype).lower()}, declaration: const HostDeclaration({quote(node.name)}, kind: HostDeclarationKind.classType, firstMember: {members}),']
                def invocation(key, original, kind):
                    handler = self.identifier(key, original)
                    decoder = '_$decode' + mod + title(handler)
                    args = f'{decoder}(p, k, supplement, state)'
                    if original.name == '__init__': return handler + '(' + args + ')'
                    receiver = 'self, ' if kind in ('instance', 'property') else (f'host{name}, ' if kind == 'class' else '')
                    self.context = key + '.return'
                    call = handler + '(' + receiver + args + ')'
                    if not isinstance(original, ast.AsyncFunctionDef):
                        return f'_$encodeMember({call}, (value) => {self.encode(original.returns, "value")})'
                    call = 'await ' + call
                    return self.encode(original.returns, call)
                for key, (owner, original, kind) in member_info.items():
                    if owner is node and original.name == '__init__': lines += [f'    construct: (p, k) => {invocation(key, original, kind)},']
                lines += ['    methods: {']
                for key, (owner, original, kind) in member_info.items():
                    if owner is node and kind in ('class', 'static'):
                        prefix = 'async ' if isinstance(original, ast.AsyncFunctionDef) else ''
                        lines += [f'      {quote(original.name)}: (p, k) {prefix}=> {invocation(key, original, kind)},']
                lines += ['    },', '    instance: (fields: {']
                for field in class_fields[node.name]:
                    lines += [f'      {quote(field.target.id)}: (self) => {self.encode(field.annotation, "self." + self.identifier(field.target.id, field))},']
                lines += ['    }, properties: {']
                for key, (owner, original, kind) in member_info.items():
                    if owner is node and kind == 'property':
                        expr = invocation(key, original, kind).replace('(p, k,', '(<MontyValue>[], <String, MontyValue>{},')
                        prefix = 'async ' if isinstance(original, ast.AsyncFunctionDef) else ''
                        lines += [f'      {quote(original.name)}: (self) {prefix}=> {expr},']
                lines += ['    }, methods: {']
                for key, (owner, original, kind) in member_info.items():
                    if owner is node and kind in ('instance', 'static', 'class') and original.name != '__init__':
                        prefix = 'async ' if isinstance(original, ast.AsyncFunctionDef) else ''
                        lines += [f'      {quote(original.name)}: (self, p, k) {prefix}=> {invocation(key, original, kind)},']
                exposure = self.class_exposures[node.name]
                policies = self.dart_policy(exposure)
                class_policies = self.dart_policy(dict(exposure, eager_attrs=[]))
                lines += ['    }),', '  );', f"  final class{name} = ClassType(host{name}, init: {str(exposure['init']).lower()}, policies: {class_policies}, instancePolicies: {policies});", f'  values[{quote(node.name)}] = class{name};', f'  bindingValueIdentities[class{name}] = {quote(ast.dump(node))};']
        lines += ['  final functions = ' + f'generatedFunctions(_${mod}Declarations, [']

        for name, variants in groups:
            if name in member_info: continue
            async_fn = any(async_ for handler, cls, ret, async_ in handlers if handler == variants[0][0])
            invoker = 'invokeAsyncHandler' if async_fn else 'invokeHandler'
            lines += [f'  MapEntry({quote(name)}, ExternalFunction({quote(name)}, {"coroutine(" if async_fn else ""}(p, k) async {{']
            for handler, decoder, cls, annotation, is_async in variants[:-1]:
                self.context = name + '.return'
                lines += [f'    final args{handler} = tryBind(() => {decoder}(p, k, supplement, state));', f'    if (args{handler} case final args?) return {self.encode(annotation, "await " + handler + "(args)")};']
            handler, decoder, cls, annotation, is_async = variants[-1]
            self.context = name + '.return'
            declaration = runtime_declaration(functions[name][0])
            doc = ast.get_docstring(functions[name][0])
            metadata = f', declaration: const {declaration}, docstring: {quote(doc) if doc else "null"}'
            lines += [f'    return {self.encode(annotation, "await " + handler + "(" + decoder + "(p, k, supplement, state))")};', ('  })' if async_fn else '  }') + metadata + ')),']
        lines += ['], state);']
        for name, overloads in functions.items():
            if name in member_info: continue
            lines += [f'  if (functions[{quote(name)}] case final function?) bindingValueIdentities[function] = {quote(ast.dump(overloads[0]))};']
        if has_values: lines += ['  values.addAll(functions);']
        value = 'values' if has_values else 'functions'
        lines += [f'  return {value};' if job['inline'] else f'  return ExternalModule({value});', '}']
        if job['form'] == 'class':
            lines += [f'abstract interface class _${mod}Host {{']
            lines += [f'  {ret} {handler}({cls} args);' for handler, cls, ret, _ in handlers]
            lines += [f'  {supplement} get supplement;', '}']
        for union, left_type, right_type in self.union_types.values():
            lines += [f'sealed class {union} {{ const {union}(); }}',
                      f'final class {union}Left extends {union} {{ const {union}Left(this.value); final {left_type} value; }}',
                      f'final class {union}Right extends {union} {{ const {union}Right(this.value); final {right_type} value; }}']
        declarations = [f'const _${mod}Declarations = <BindingDeclaration>[']
        for name, overloads in functions.items():
            if name in member_info: continue
            for fn in overloads:
                signature = ast.unparse(fn).splitlines()[0]
                declarations.append(f'  BindingDeclaration({quote(name)}, {quote(signature)}, {quote(ast.get_docstring(fn)) if ast.get_docstring(fn) else "null"}),')
        lines += declarations + ['];']
        return self.checked_output('\n'.join(lines))

    def class_exposure(self, node):
        """Read the non-executable exposure declaration from a class body."""
        attributes = [member.target.id for member in node.body
                      if isinstance(member, ast.AnnAssign) and isinstance(member.target, ast.Name)]
        properties = [member.name for member in node.body
                      if isinstance(member, (ast.FunctionDef, ast.AsyncFunctionDef)) and
                      any(ast.unparse(decorator) == 'property' for decorator in member.decorator_list)]
        methods = [member.name for member in node.body
                   if isinstance(member, (ast.FunctionDef, ast.AsyncFunctionDef)) and
                   member.name != '__init__' and not any(ast.unparse(decorator) == 'property' for decorator in member.decorator_list)]
        has_init = any(isinstance(member, (ast.FunctionDef, ast.AsyncFunctionDef)) and member.name == '__init__'
                       for member in node.body) or any(ast.unparse(d) == 'dataclass' for d in node.decorator_list)
        setting = next((n.value for n in node.body if isinstance(n, ast.Assign) and
                        len(n.targets) == 1 and isinstance(n.targets[0], ast.Name) and
                        n.targets[0].id == '__monty_exposure__'), None)
        defaults = {'init': has_init, 'eager_attrs': attributes, 'lazy_attrs': properties, 'allowed_methods': methods}
        if setting is None:
            return defaults
        try:
            value = ast.literal_eval(setting)
        except (ValueError, TypeError):
            self.error(setting, '__monty_exposure__ must be a literal mapping')
        if not isinstance(value, dict) or set(value) - set(defaults):
            self.error(setting, '__monty_exposure__ accepts init, eager_attrs, lazy_attrs and allowed_methods')
        result = dict(defaults)
        result.update(value)
        for key in ('eager_attrs', 'lazy_attrs', 'allowed_methods'):
            names = result[key]
            if names != 'all' and (not isinstance(names, (list, tuple)) or any(not isinstance(n, str) for n in names)):
                self.error(setting, f'__monty_exposure__ {key} must be a list of names or "all"')
            if isinstance(names, (list, tuple)):
                result[key] = list(names)
        if type(result['init']) is not bool:
            self.error(setting, '__monty_exposure__ init must be bool')
        return result

    @staticmethod
    def dart_policy(exposure):
        def member(value):
            if value == 'all': return 'const ExposurePolicy.allPublic()'
            if not value: return 'const ExposurePolicy.none()'
            return 'ExposurePolicy.named([' + ', '.join(quote(name) for name in value) + '])'
        return 'ExposurePolicies(eagerAttrs: ' + member(exposure['eager_attrs']) + ', lazyAttrs: ' + member(exposure['lazy_attrs']) + ', allowedMethods: ' + member(exposure['allowed_methods']) + ')'


def presentations(lowering):
    raw_tree = copy.deepcopy(lowering.tree)
    narrowed = copy.deepcopy(lowering.tree)
    for tree in (raw_tree, narrowed):
        for cls in [n for n in tree.body if isinstance(n, ast.ClassDef) and n.name not in lowering.codecs]:
            policy = lowering.class_exposure(cls)
            def enabled(name, field):
                values = policy[field]
                return values == 'all' or name in values
            cls.body = [member for member in cls.body if
                        not (isinstance(member, ast.Assign) and len(member.targets) == 1 and
                             isinstance(member.targets[0], ast.Name) and member.targets[0].id == '__monty_exposure__')
                        and (not isinstance(member, ast.AnnAssign) or enabled(member.target.id, 'eager_attrs') or enabled(member.target.id, 'lazy_attrs'))
                        and (not isinstance(member, (ast.FunctionDef, ast.AsyncFunctionDef)) or
                             (member.name == '__init__' and policy['init']) or
                             (any(ast.unparse(decorator) == 'property' for decorator in member.decorator_list) and enabled(member.name, 'lazy_attrs')) or
                             (member.name != '__init__' and enabled(member.name, 'allowed_methods')))]
    capabilities = []
    for fn in narrowed.body:
        if not isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)): continue
        supported = True
        refused = []
        positional = fn.args.posonlyargs + fn.args.args
        defaults = dict(zip([a.arg for a in positional[-len(fn.args.defaults):]], fn.args.defaults)) if fn.args.defaults else {}
        defaults.update({a.arg: d for a, d in zip(fn.args.kwonlyargs, fn.args.kw_defaults) if d is not None})
        all_args = positional + fn.args.kwonlyargs + [a for a in [fn.args.vararg, fn.args.kwarg] if a is not None]
        for arg in all_args:
            if arg.annotation is None:
                lowering.error(arg, 'missing annotation')
            annotation = ast.unparse(arg.annotation)
            if annotation in lowering.codecs:
                policy = lowering.codecs[annotation]['type']
                if policy == 'TextOrBytes':
                    arg.annotation = ast.parse('str | bytes', mode='eval').body
                elif policy == 'MontyValue':
                    if arg.arg in defaults:
                        refused.append(arg.arg)
                    else:
                        supported = False
        configured = lowering.job.get('capabilities', {}).get(fn.name, {}).get('defaults_only', [])
        for name in configured:
            if name not in defaults: lowering.error(fn, 'signature override: default-only capability requires a default: ' + name)
            if name not in refused: refused.append(name)
        if refused:
            original = fn.args.kwonlyargs
            pairs = [(a, d) for a, d in zip(original, fn.args.kw_defaults) if a.arg not in refused]
            fn.args.kwonlyargs = [a for a, _ in pairs]
            fn.args.kw_defaults = [d for _, d in pairs]
            # A refused positional slot ends the positional prefix.
            boundary = next((i for i, a in enumerate(positional) if a.arg in refused), len(positional))
            prefix = positional[:boundary]
            trailing = [a for a in positional[boundary:] if a.arg not in refused]
            if any(a in fn.args.posonlyargs for a in trailing):
                supported = False
            fn.args.posonlyargs = [a for a in prefix if a in fn.args.posonlyargs]
            fn.args.args = [a for a in prefix if a not in fn.args.posonlyargs]
            fn.args.defaults = [defaults[a.arg] for a in prefix if a.arg in defaults]
            fn.args.kwonlyargs = trailing + fn.args.kwonlyargs
            fn.args.kw_defaults = [defaults.get(a.arg) for a in trailing] + fn.args.kw_defaults
        capabilities.append({'name': fn.name, 'accepted': supported, 'refused_parameters': refused,
                             'reason': None if supported else 'opaque capability requires explicit application support'})
        if not supported:
            fn.name = '_refused_' + fn.name
    narrowed.body = [n for n in narrowed.body if not getattr(n, 'name', '').startswith('_refused_')]
    # Present only callable surfaces backed by generated runtime entries.
    narrowed.body = list(narrowed.body)
    counts = {}
    for fn in narrowed.body:
        if isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)):
            counts[fn.name] = counts.get(fn.name, 0) + 1
    for fn in narrowed.body:
        if isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)) and counts[fn.name] == 1:
            fn.decorator_list = [d for d in fn.decorator_list if ast.unparse(d) != 'overload']
    narrow_text = ast.unparse(narrowed) + '\n'
    bare = []
    for fn in narrowed.body:
        if not isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)): continue
        for arg in fn.args.posonlyargs + fn.args.args + fn.args.kwonlyargs + [a for a in [fn.args.vararg, fn.args.kwarg] if a is not None]:
            arg.annotation = None
        fn.returns = None
        fn.decorator_list = []
        bare.append(ast.unparse(fn))
    declaration = {'schema': 1, 'module': lowering.job['name'], 'library': lowering.job['library'], 'package': lowering.job.get('package', ''), 'default_state_version': 1, 'capabilities': capabilities,
                   'declarations': [{'name': n.name, 'signature': ast.unparse(n), 'docstring': ast.get_docstring(n)} for n in lowering.tree.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))]}
    return {'raw.pyi': ast.unparse(raw_tree) + '\n', 'narrowed.pyi': narrow_text, 'bare.pyi': '\n'.join(bare) + '\n', 'declarations.json': json.dumps(declaration, sort_keys=True, indent=2) + '\n'}


def agreement_probes(job):
    """Build checker/decoder call probes without changing generated bindings."""
    tree = ast.parse(textwrap.dedent(job['source']))
    rows = []
    functions = [(node.name, node) for node in tree.body
                 if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
                 and not node.name.startswith('_')]
    for cls in [node for node in tree.body if isinstance(node, ast.ClassDef)]:
        functions.extend((f'{cls.name}.{node.name}', node) for node in cls.body
                         if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
                         and not node.name.startswith('_'))
    for name, fn in functions:
        args = fn.args.posonlyargs + fn.args.args + fn.args.kwonlyargs
        defaults = [None] * (len(fn.args.posonlyargs + fn.args.args) - len(fn.args.defaults)) + fn.args.defaults
        defaults = dict(zip([arg.arg for arg in fn.args.posonlyargs + fn.args.args], defaults))
        defaults.update({arg.arg: default for arg, default in zip(fn.args.kwonlyargs, fn.args.kw_defaults)})
        typed = [arg for arg in args if arg.annotation is not None]
        for arg in typed:
            typ = ast.unparse(arg.annotation)
            valid = {'int': '1', 'float': '1.5', 'str': "'x'", 'bool': 'True', 'bytes': "b'x'",
                     'None': 'None', 'Any': 'None', 'object': 'None', 'dict[str, str]': "{'x': 'y'}"}.get(typ, 'None')
            invalid = "'wrong'" if typ not in ('str', 'bytes') else '1'
            variants = [('declared', valid, 'accepted'), ('wrong-type', invalid, 'TypeError')]
            if typ == 'int': variants.append(('bool-for-int', 'True', 'TypeError'))
            if typ == 'float': variants.append(('int-for-float', '1', 'accepted'))
            if typ == 'int':
                variants += [('past-53-bits', '9007199254740993', 'accepted'),
                             ('past-63-bits', '9223372036854775808', 'accepted')]
            variants.append(('none', 'None', 'TypeError'))
            for case, value, expected in variants:
                call_args = [f'{a.arg}={value}' if a is arg else f'{a.arg}={"None" if a.annotation else "None"}' for a in typed]
                rows.append({'declaration': name, 'parameter': arg.arg, 'case': case,
                             'call': f'{name}(' + ', '.join(call_args) + ')', 'expected': expected})
        missing = next((a for a in args if a.annotation is not None and defaults.get(a.arg) is None), None)
        if missing is not None:
            rows.append({'declaration': name, 'parameter': missing.arg, 'case': 'missing-required',
                         'call': f'{name}()', 'expected': 'TypeError'})
        rows.append({'declaration': name, 'parameter': None, 'case': 'unexpected-keyword',
                     'call': f'{name}(unexpected=1)', 'expected': 'TypeError'})
    return {'schema': 1, 'module': job['name'], 'probes': rows}


def main():
    payload = json.load(sys.stdin)
    groups = {}
    for job in payload['jobs']:
        groups.setdefault(job['library'], []).append(job)
    files = {}
    for library, jobs in groups.items():
        header = '// GENERATED by hostgen. Do not edit.\n// Divergence: annotations enforce eager conversion for host safety (upstream crates/monty-python/src/external.rs:105 at 1.7.0).\n// Input SHA256: ' + json.dumps(payload['hashes'], sort_keys=True) + '\n'
        lowerings = [Lowering(job) for job in jobs]
        paths = [lowering.scalar_functions() is not None for lowering in lowerings]
        if any(paths) and not all(paths):
            raise ValueError(f'{library}: cannot mix scalar and deferred hostgen jobs in one library; split the jobs into separate Dart libraries')
        emitted = '\n'.join(lowering.emit() for lowering in lowerings)
        lowerings[0].checked_output(emitted)
        files[pathlib.Path(library).with_suffix('.g.dart')] = header + f"part of '{pathlib.Path(library).name}';\n" + emitted + '\n'
    for job in payload['jobs']:
        lowering = Lowering(job)
        for suffix, content in presentations(lowering).items():
            files[pathlib.Path('hostgen') / pathlib.Path(job['library']).with_suffix('') / (job['name'] + '.' + suffix)] = content
        files[pathlib.Path('hostgen') / pathlib.Path(job['library']).with_suffix('') / (job['name'] + '.agreement.json')] = json.dumps(agreement_probes(job), sort_keys=True, indent=2) + '\n'
    files[pathlib.Path('hostgen/upstream-divergences.md')] = '# Conversion policy\n\nHost annotations enforce eager recursive input conversion and outbound validation. CPython annotations alone do not enforce these constraints. Conversion faults raise TypeError before handler entry (upstream crates/monty-python/src/external.rs:105 at 1.7.0).\n'
    # Finish all lowering before mutating outputs.
    for path, content in files.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content.replace('.map((item) => MontyValue.fromDart(item))', '.map(MontyValue.fromDart)'), encoding='utf-8', newline='\n')
    subprocess.run([shutil.which('dart'), 'format', *[str(p) for p in files if p.suffix == '.dart']], check=True)
    for path in files: print('GENERATED', path)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, SyntaxError) as error:
        sys.exit(str(error))
