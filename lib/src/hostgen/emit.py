"""Frozen hostgen lowering. CPython parses contracts and never executes them."""
import ast
import builtins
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
import unicodedata
from typing import NamedTuple


class Descriptor(NamedTuple):
    typ: str
    expression: str
    uses_supplement: bool = False
    is_const: bool = False


class _DefaultCollisionError(ValueError):
    """Retain converted key failures when every union arm rejects a default."""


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
# Match the runtime's python_rules.dart sandbox module names.
SANDBOX_MODULE_NAMES = set('asyncio base64 binascii bisect collections copy csv dataclasses datetime decimal functools gc hashlib itertools json math os pathlib posixpath random re sys time tomllib typing unicodedata'.split())
# Inline dispatch cannot replace interpreter builtin bindings.
INLINE_BUILTIN_NAMES = frozenset(dir(builtins))


# Port of dart_monty's host_stub_symbols.dart acceptance rules.
STUB_OPERATORS = set('''( ) [ ] { } : ; , . ... + - * / % @ & | ^ ~ < > = ** // << >> == != <= >= += -= *= /= %= @= &= |= ^= **= //= <<= >>='''.split())
STUB_KEYWORDS = set('''False None True and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield'''.split())
STUB_LEXEME = re.compile(
    r'\#[^\r\n]*|[a-zA-Z_]\w*|(?:0[xX][\da-fA-F_]+|0[oO][0-7_]+|0[bB][01_]+|(?:\d[\d_]*(?:\.[\d_]*)?|\.\d[\d_]*)(?:[eE][+-]?[\d_]+)?[jJ]?)|\*\*=|//=|<<=|>>=|:=|==|!=|<=|>=|\+=|-=|\*=|/=|%=|@=|&=|\|=|\^=|\*\*|//|<<|>>|\.\.\.|\\(?:\r\n|[\r\n])|\r\n|[\r\n]|[^\S\r\n]+|.', re.ASCII)


class StubScanError(ValueError):
    def __init__(self, source, offset, reason):
        self.line = len(re.findall(r'\r\n|[\r\n]', source[:offset])) + 1
        super().__init__(f'runtime stub scanner at line {self.line}: {reason}')


class StubScanner:
    """Check text with the runtime scanner's lexical and binding grammar."""

    def __init__(self, source):
        self.source = source

    def refuse(self, offset, reason):
        raise StubScanError(self.source, offset, reason)

    def string_end(self, start):
        quote = self.source[start]
        delimiter = quote * 3 if self.source.startswith(quote * 3, start) else quote
        offset = start + len(delimiter)
        while offset < len(self.source):
            if self.source.startswith(delimiter, offset):
                return offset + len(delimiter)
            if self.source[offset] == '\\':
                offset += 3 if self.source.startswith('\r\n', offset + 1) else 2
            else:
                if self.source[offset] in '\r\n' and len(delimiter) == 1:
                    self.refuse(start, 'unterminated string')
                offset += 1
        self.refuse(start, 'unterminated string')

    def tokens(self):
        offset = 0
        while offset < len(self.source):
            start = offset
            if self.source[offset] in '\"\'':
                offset = self.string_end(offset)
                yield '<string>', start
                continue
            match = STUB_LEXEME.match(self.source, offset)
            if match is None:
                self.refuse(offset, 'unknown token')
            text = match[0]
            offset = match.end()
            lower = text.lower()
            if (lower in {'r', 'u', 'b', 'br', 'rb', 'f', 'fr', 'rf', 't', 'tr', 'rt'}
                    and offset < len(self.source) and self.source[offset] in '\"\''):
                if 'f' in lower or 't' in lower:
                    self.refuse(start, 'interpolated string requires expression parsing')
                offset = self.string_end(offset)
                text = '<bytes>' if 'b' in lower else '<string>'
            yield text, start

    def lines(self):
        tokens, brackets = [], []
        for text, offset in self.tokens():
            if text.startswith('#'):
                continue
            if text in {'\n', '\r\n', '\r'}:
                if not brackets and tokens:
                    yield tokens
                    tokens = []
                continue
            if not text.strip():
                continue
            if text not in {'<string>', '<bytes>'}:
                if text in {'global', 'nonlocal', ':='}:
                    self.refuse(offset, text)
                if text.startswith('\\'):
                    self.refuse(offset, 'backslash continuation')
                if not re.match(r'^(?:\d|\.\d)', text, re.ASCII):
                    if not text.isascii():
                        self.refuse(offset, 'identifier requires Unicode normalization')
                    if not re.fullmatch(r'[\w.]+', text, re.ASCII) and text not in STUB_OPERATORS:
                        self.refuse(offset, 'unknown token')
                if text in {'(', '[', '{'}:
                    brackets.append(text)
                if text in {')', ']', '}'}:
                    if not brackets or '([{'.index(brackets.pop()) != ')]}'.index(text):
                        self.refuse(offset, 'unbalanced delimiter')
            tokens.append((text, offset))
        if brackets:
            self.refuse(len(self.source), 'unclosed delimiter')
        if tokens:
            yield tokens

    @staticmethod
    def split(tokens, separator):
        parts, depth, lambdas, start = [], 0, 0, 0
        for i, (text, _) in enumerate(tokens):
            if depth == 0 and text == 'lambda':
                lambdas += 1
            if depth == 0 and text == ':' and lambdas > 0:
                lambdas -= 1
                continue
            if depth == 0 and lambdas == 0 and text == separator:
                parts.append(tokens[start:i])
                start = i + 1
            depth += {'(': 1, '[': 1, '{': 1, ')': -1, ']': -1, '}': -1}.get(text, 0)
        return parts + [tokens[start:]]

    @classmethod
    def find(cls, tokens, separator):
        parts = cls.split(tokens, separator)
        return -1 if len(parts) == 1 else len(parts[0])

    @staticmethod
    def unwrap(tokens):
        if not tokens or tokens[0][0] not in {'(', '['}:
            return tokens
        depth = 0
        for i, (text, _) in enumerate(tokens):
            depth += {'(': 1, '[': 1, '{': 1, ')': -1, ']': -1, '}': -1}.get(text, 0)
            if depth == 0:
                return tokens[1:i] if i == len(tokens) - 1 else tokens
        return tokens

    @staticmethod
    def binding_name(text):
        return re.fullmatch(r'[a-zA-Z_]\w*', text, re.ASCII) and text not in STUB_KEYWORDS

    def targets(self, tokens):
        if not tokens:
            self.refuse(len(self.source), 'empty binding target')
        items = self.split(tokens, ',')
        if len(items) > 1:
            for item in items:
                if item:
                    self.targets(item)
            return
        inner = self.unwrap(tokens)
        if len(inner) != len(tokens):
            if inner:
                self.targets(inner)
        elif tokens[0][0] == '*':
            self.targets(tokens[1:])
        elif len(tokens) == 1 and self.binding_name(tokens[0][0]):
            return
        elif tokens[-1][0] == ']' or (len(tokens) > 2 and tokens[-2][0] == '.'):
            return
        else:
            self.refuse(tokens[0][1], 'unknown binding target')

    def simple_list(self, tokens):
        for statement in self.split(tokens, ';'):
            if statement:
                self.simple(statement)

    def simple(self, tokens):
        first, offset = tokens[0]
        if first in {'import', 'from'}:
            start = 1 if first == 'import' else self.find(tokens, 'import') + 1
            if start == 0:
                self.refuse(offset, 'incomplete import')
            items = tokens[start:]
            if first == 'from':
                if items and items[0][0] == '[':
                    self.refuse(items[0][1], 'square bracket from import')
                items = self.unwrap(items)
            elif any(text in {'(', ')'} for text, _ in items):
                self.refuse(items[0][1], 'parenthesized import')
            for item in self.split(items, ','):
                if not item:
                    continue
                if any(text == '*' for text, _ in item):
                    self.refuse(item[0][1], 'star import has unknown bindings')
                name = item[0] if self.find(item, 'as') < 0 else item[-1]
                if not self.binding_name(name[0]):
                    self.refuse(name[1], 'unknown import binding')
            return
        if len(tokens) == 1 and first in {'pass', 'break', 'continue'}:
            return
        if first == 'type':
            separator = self.find(tokens, '=')
            if not (separator >= 2 and separator < len(tokens) - 1 and len(self.split(tokens, '=')) == 2):
                self.refuse(offset, 'incomplete type alias')
            header = tokens[2:separator]
            if not self.binding_name(tokens[1][0]) or not (
                    not header or (len(header) > 2 and header[0][0] == '['
                                   and len(self.unwrap(header)) == len(header) - 2)):
                self.refuse(tokens[1][1], 'unsupported type alias target')
            return
        if first in {'match', 'case', '_'}:
            self.refuse(offset, first)
        annotation = self.find(tokens, ':')
        assignments = self.split(tokens, '=')
        if annotation >= 0 and (len(assignments) == 1 or annotation < len(assignments[0])):
            self.targets(tokens[:annotation])
            return
        if len(assignments) > 1:
            for target in assignments[:-1]:
                self.targets(target)
            return
        for operator in ('+=', '-=', '*=', '@=', '/=', '//=', '%=', '**=', '>>=', '<<=', '&=', '^=', '|='):
            index = self.find(tokens, operator)
            if index >= 0:
                self.targets(tokens[:index])
                return
        if ((first in {'<string>', '<bytes>'} and all(text == first for text, _ in tokens))
                or (len(tokens) == 1 and first == '...')):
            return
        self.refuse(offset, f'unsupported {first} statement')

    def statement(self, tokens):
        body = tokens
        if tokens[0][0] == 'async':
            body = tokens[1:]
            if not body or body[0][0] not in {'def', 'for', 'with'}:
                self.refuse(tokens[0][1], 'unsupported async statement')
        kind, offset = body[0]
        if kind in {'def', 'class'}:
            if len(body) < 3 or not self.binding_name(body[1][0]):
                self.refuse(offset, 'incomplete declaration')
            colon = self.find(body, ':')
            if colon < 0:
                self.refuse(offset, 'missing suite')
            if colon + 1 < len(body):
                if kind == 'class':
                    self.simple_list(body[colon + 1:])
                return None
            return kind == 'def'
        if kind in {'if', 'elif', 'else', 'try', 'except', 'finally', 'while', 'for', 'with'}:
            colon = self.find(body, ':')
            if colon < 0:
                self.refuse(offset, 'missing suite')
            header = body[1:colon]
            if kind == 'for':
                separator = self.find(header, 'in')
                if separator < 0:
                    self.refuse(offset, 'missing for iterable')
                self.targets(header[:separator])
            if kind in {'with', 'except'}:
                items = self.split(self.unwrap(header), ',') if kind == 'with' else [header]
                for item in items:
                    separator = self.find(item, 'as')
                    if separator >= 0:
                        self.targets(item[separator + 1:])
            self.simple_list(body[colon + 1:])
        elif tokens[0][0] != '@':
            self.simple_list(tokens)
        return None

    def scan(self):
        scopes = []
        for tokens in self.lines():
            offset = tokens[0][1]
            start = max(self.source.rfind('\r', 0, offset), self.source.rfind('\n', 0, offset)) + 1
            indent = 0
            for char in self.source[start:offset]:
                indent = indent + 8 - indent % 8 if char == '\t' else 0 if char == '\f' else indent + 1
            while scopes and scopes[-1][0] >= indent:
                scopes.pop()
            if any(function for _, function in scopes):
                continue
            function = self.statement(tokens)
            if function is not None:
                scopes.append((indent, function))


# Unknown AST classes fail closed, including new Python syntax.
STUB_AST_NODES = frozenset('''Module FunctionDef AsyncFunctionDef ClassDef arguments arg
Import ImportFrom alias AnnAssign Assign AugAssign Expr Constant Name Attribute Subscript
Tuple List Set Dict Slice Starred Load Store Del keyword Call BinOp UnaryOp BoolOp Compare
IfExp Lambda ListComp SetComp DictComp GeneratorExp comprehension Await Yield YieldFrom
Add Sub Mult MatMult Div Mod Pow LShift RShift BitOr BitXor BitAnd FloorDiv Invert Not UAdd USub
And Or Eq NotEq Lt LtE Gt GtE Is IsNot In NotIn
Pass Break Continue Return Raise Assert Delete If For AsyncFor While With AsyncWith withitem
Try TryStar ExceptHandler'''.split())


class Lowering:
    def __init__(self, job):
        self.job = job
        try:
            self.source = textwrap.dedent(job['source'])
            self.indents = [len(a) - len(b) for a, b in zip(job['source'].splitlines(), self.source.splitlines())]
            self.tree = ast.parse(self.source, filename=job['source_path'])
        except SyntaxError as error:
            raise ValueError(f'{job["source_path"]}:{(error.lineno or 1) + job.get("source_line", 0)}:{(error.offset or 1) + self.indents[(error.lineno or 1)-1]}: MONTY_SYNTAX {error.msg}') from error
        except ValueError as error:
            raise ValueError(f'{job["source_path"]}:1:1: MONTY_SYNTAX {error}. '
                             'Use Python names whose NFKC spelling is not a keyword') from error
        if any(not part.isidentifier() or keyword.iskeyword(part) for part in job['name'].split('.')):
            self.config_error('name', f'invalid module name: {job["name"]}. Use a Python identifier that is not a Python keyword')
        normalized = unicodedata.normalize('NFKC', job['name'])
        if normalized != job['name']:
            self.config_error('name', f'module name normalizes to {normalized!r}. Use that spelling in the configuration')
        if not job['name'].isascii():
            self.config_error('name', 'runtime stub scanner requires ASCII module names. Rename the Python module')
        if not job['inline'] and any(part in SANDBOX_MODULE_NAMES for part in job['name'].split('.')):
            self.config_error('name', f'invalid module name: {job["name"]}. Choose a name not provided by the sandbox')
        if not job['inline'] and '__all__' in job['name'].split('.')[1:]:
            self.config_error('name', 'invalid module name: __all__ is reserved for module exports. Rename that path segment')
        for node in ast.walk(self.tree):
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                if not node.name.isidentifier() or keyword.iskeyword(node.name):
                    self.error(node, f'invalid function name: {node.name}. Use a Python identifier that is not a Python keyword')
                if not job['inline'] and node.name == '__all__':
                    self.error(node, '__all__ is reserved for module exports. Rename the function or use inline registration')
                if job['inline'] and node.name in INLINE_BUILTIN_NAMES:
                    self.error(node, f'inline function {node.name} shadows a Python builtin. Use module registration or rename the function')
            spelling = (node.name if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) else
                        node.arg if isinstance(node, ast.arg) else None)
            if spelling is not None and not spelling.isascii():
                self.error(node, f'runtime stub scanner requires ASCII identifiers: {spelling}. '
                           'Rename the Python identifier. Dart aliases do not change Python spelling')
            if isinstance(node, ast.alias):
                binding = node.asname or node.name.split('.')[0]
                if not node.name.isascii() or not binding.isascii():
                    self.error(node, 'runtime stub scanner requires ASCII import names. Rename the Python import')
                if not binding.isidentifier() or keyword.iskeyword(binding):
                    self.error(node, f'invalid import binding: {binding}. Rename the import alias')
            if isinstance(node, ast.arg):
                if not node.arg.isidentifier() or keyword.iskeyword(node.arg):
                    self.error(node, f'invalid parameter name: {node.arg}. Use a Python identifier that is not a Python keyword')
        self.identifier_scopes = {}
        self.members = {}
        self.recipe_members = {}
        self.member_origins = {}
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
                    self.error(node, 'top-level annotated values are unsupported. Remove the value and use hand-written declarations, or declare a type alias with TypeAlias')
                if node.value is None:
                    self.error(node, 'type alias requires a value. Use Name: TypeAlias = T')
                if node.target.id in {'type', 'match', 'case', '_'}:
                    self.error(node, f'runtime stub scanner cannot classify type alias {node.target.id}. Rename the Python alias')
                if not node.target.id.isascii():
                    self.error(node, 'runtime stub scanner requires ASCII type alias names. Rename the Python alias')
                if keyword.iskeyword(node.target.id):
                    self.error(node, 'type alias name is a Python keyword. Rename the alias')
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
        integers = job.get('integers', 'BigInt')
        self.integer_policies = integers if isinstance(integers, dict) else {}
        self.ints = self.integer_policies.get('default', 'BigInt') if isinstance(integers, dict) else integers
        if self.ints not in ('int', 'BigInt') or any(v not in ('int', 'BigInt') for v in self.integer_policies.values()):
            self.config_error('integers', 'integers must be int or BigInt')
        allowed = {'name', 'library', 'source', 'source_path', 'source_line', 'inline', 'form', 'stubs', 'supplement', 'codecs', 'integers', 'aliases', 'dependencies', 'capabilities', 'option_locations', 'package', 'source_column'}
        for key in job:
            if key not in allowed:
                self.config_error(key, f'forbidden signature override or unknown option: {key}')
        self.validate_stub_ast(self.tree)

    def validate_stub_ast(self, node, location=None):
        location = node if hasattr(node, 'lineno') else location or self.tree
        construct = type(node).__name__
        if construct == 'TypeAlias':
            self.error(location, 'type statements require explicit TypeAlias annotations. Use Name: TypeAlias = T without type parameters')
        if construct not in STUB_AST_NODES:
            self.error(location, f'runtime stub scanner cannot accept {construct}. '
                       'Use plain literals and declarations without interpolation, assignment expressions or dynamic bindings')
        names = []
        if isinstance(node, ast.Name):
            names.append(node.id)
        if isinstance(node, ast.Attribute):
            names.append(node.attr)
        if isinstance(node, ast.ClassDef):
            names.append(node.name)
        if isinstance(node, ast.keyword) and node.arg is not None:
            names.append(node.arg)
        if isinstance(node, ast.ExceptHandler) and node.name is not None:
            names.append(node.name)
        if isinstance(node, ast.ImportFrom) and node.module is not None:
            names.append(node.module)
        for name in names:
            if not name.isascii():
                self.error(location, f'runtime stub scanner requires ASCII identifiers in {construct}: {name}. '
                           'Rename the Python identifier or import module')
        for child in ast.iter_child_nodes(node):
            self.validate_stub_ast(child, location)

    def error(self, node, message, error_type=ValueError):
        line = getattr(node, 'lineno', 1)
        offset = getattr(node, 'col_offset', 0)
        text = self.source.splitlines()[line-1] if self.source.splitlines() else ''
        prefix = text.encode('utf-8')[:offset].decode('utf-8')
        column = len(prefix.encode('utf-16-le')) // 2 + 1 + (self.indents[line-1] if self.indents else 0) + (self.job.get('source_column', 0) if line == 1 else 0)
        code = 'MONTY_NAME_COLLISION' if 'collision' in message else ('MONTY_AMBIGUOUS_OVERLOAD' if message.startswith('ambiguous overload') else ('MONTY_SIGNATURE_OVERRIDE' if 'signature override' in message else 'MONTY_UNSUPPORTED_SOURCE'))
        raise error_type(f'{self.job["source_path"]}:{line + self.job.get("source_line", 0)}:{column}: {code} {message}')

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
            name = self.nominal_name(annotation)
            self.error(annotation, f'nominal codec {name} cannot resolve declared hints on dart_monty 8d5e6de25. '
                       'Replace this annotation with supported scalar or container types and remove its codec')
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

    def validate_type_constraints(self, annotation, *, parameter=False):
        """Reject ADR-incompatible shapes even when another type defers routing."""
        if annotation is None:
            return
        annotation = self.resolve(annotation)
        shape, children = self.type_parts(annotation)
        if shape == 'nullable' and self.type_parts(children[0])[0] == 'None':
            self.error(annotation, 'None-only unions cannot supply declared hints. Use None instead')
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
        if shape == 'HostOptional' and not parameter:
            self.error(annotation, 'HostOptional[T] requires a whole non-variadic parameter annotation. '
                       'Use T | None for nullable returns or container elements')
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
            if type(values[0]) is int and any(abs(value) >= 10 ** 4300 for value in values):
                self.error(annotation, 'Literal integers exceed 4300 decimal digits. Use int instead')
            if any(isinstance(value, float) and math.isnan(value) for value in values):
                self.error(annotation, 'NaN literals are unsupported by the runtime. Use float instead')
            return
        for child in children:
            self.validate_type_constraints(child)

    def scalar_functions(self):
        """Select complete jobs within the recursive runtime function surface."""
        functions = []
        names = set()
        annotations = [node.annotation for node in ast.walk(self.tree) if isinstance(node, ast.arg)]
        annotations += [node.returns for node in self.tree.body if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))]
        annotations += list(self.aliases.values())
        referenced = {node.id for annotation in annotations if annotation is not None
                      for node in ast.walk(annotation) if isinstance(node, ast.Name)}
        for node in self.tree.body:
            if isinstance(node, ast.ImportFrom) and node.module not in ('typing', 'typing_extensions', 'collections.abc'):
                if any((name.asname or name.name) not in referenced for name in node.names):
                    self.error(node, 'ImportFrom re-exports require hand-written declarations')
            if isinstance(node, (ast.Import, ast.ImportFrom)):
                continue
            if isinstance(node, ast.Expr) and isinstance(node.value, ast.Constant) and isinstance(node.value.value, str):
                continue
            if isinstance(node, ast.ClassDef):
                self.error(node, 'classes require hand-written declarations; configure nominal codecs without a class body')
            if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name) and node.target.id in self.aliases:
                continue
            if isinstance(node, getattr(ast, 'TypeAlias', ())):
                self.error(node, 'type statements require explicit TypeAlias annotations. Use Name: TypeAlias = T without type parameters')
            if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                self.error(node, 'unsupported module statement. Use hand-written declarations')
            if node.name in names or node.decorator_list:
                self.error(node, 'decorators and @overload require hand-written declarations')
            names.add(node.name)
            parameter_names = set()
            for arg, _, _ in self.scalar_parameters(node):
                if arg.arg in parameter_names:
                    self.error(arg, f'duplicate parameter name: {arg.arg}. Use distinct Python parameter names')
                parameter_names.add(arg.arg)
                if not self.is_scalar_annotation(arg.annotation):
                    self.error(arg, 'unsupported parameter type. Use hand-written declarations or configure a nominal codec')
            if not self.is_scalar_annotation(node.returns):
                self.error(node, 'unsupported return type. Use hand-written declarations or configure a nominal codec')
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
            if shape == 'set':
                self.validate_default_uniqueness(node, value, children[0], 'set element')
        elif shape == 'dict':
            for key, item in value.items():
                self.validate_default(node, key, children[0], typ)
                self.validate_default(node, item, children[1], typ)
            self.validate_default_uniqueness(node, value, children[0], 'dict key')
        elif shape == 'tuple':
            if len(value) != len(children):
                self.error(node, f'default does not match {typ}; use a compatible literal or change the parameter annotation')
            for item, child in zip(value, children):
                self.validate_default(node, item, child, typ)

    def encoded_default_key(self, node, value, annotation):
        """Mirror Monty numeric equality and recursive tuple encoding for literal keys."""
        shape, children = self.type_parts(annotation)
        if shape == 'nullable':
            return ('NoneType', None) if value is None else self.encoded_default_key(node, value, children[0])
        if shape == 'union':
            _, child = self.union_default_arm(node, value, children)
            return self.encoded_default_key(node, value, child)
        if shape == 'Literal':
            shape = {type(None): 'None', bool: 'bool', int: 'int', float: 'float',
                     str: 'str', bytes: 'bytes'}[type(value)]
        if shape == 'float':
            value = float(value)
        elif shape == 'int':
            value = int(value)
        if type(value) is tuple:
            return ('tuple', tuple(self.encoded_default_key(
                node, item, ast.Name(id='Any') if shape == 'Any' else children[index])
                for index, item in enumerate(value)))
        if type(value) in (bool, int, float):
            return ('number', value)
        return (type(value).__name__, value)

    def validate_default_uniqueness(self, node, values, annotation, kind):
        """Reject distinct Python keys that merge after descriptor conversion."""
        seen = {}
        for value in sorted(values, key=repr) if type(values) is set else values:
            encoded = self.encoded_default_key(node, value, annotation)
            if encoded in seen:
                self.error(node, f'default {kind}s {seen[encoded]!r} and {value!r} '
                           'collide after runtime conversion. Use distinct converted values '
                           'or preserve integer keys with Any or int using the BigInt policy',
                           error_type=_DefaultCollisionError)
            seen[encoded] = value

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
        collision = None
        for index, child in ordered:
            try:
                self.validate_default(node, value, child, self.descriptor(child).typ)
            except _DefaultCollisionError as error:
                collision = collision or error
                continue
            except ValueError:
                continue
            return index, child
        if collision is not None:
            raise collision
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
        return value is Ellipsis

    def literal_expression(self, node, value, annotation):
        """Render a literal in its descriptor's canonical Dart representation."""
        shape, children = self.type_parts(annotation)
        typ = self.descriptor(annotation).typ
        if shape == 'nullable':
            return 'null' if value is None else self.literal_expression(node, value, children[0])
        if shape == 'Any':
            return self.tagged_default(node, value)
        if shape == 'union':
            index, child = self.union_default_arm(node, value, children)
            return f'HostUnion({index}, {self.literal_expression(node, value, child)})'
        if shape in ('list', 'set', 'tuple'):
            values = sorted(value, key=repr) if shape == 'set' else value
            elements = [self.literal_expression(node, item, children[index] if shape == 'tuple' else children[0])
                        for index, item in enumerate(values)]
            generic = 'Object?' if shape == 'tuple' else self.descriptor(children[0]).typ
            left, right = ('{', '}') if shape == 'set' else ('[', ']')
            return f'<{generic}>' + left + ', '.join(elements) + right
        if shape == 'dict':
            entries = [self.literal_expression(node, key, children[0]) + ': ' +
                       self.literal_expression(node, item, children[1]) for key, item in value.items()]
            generic = ', '.join(self.descriptor(child).typ for child in children)
            return f'<{generic}>{{' + ', '.join(entries) + '}'
        literal = ast.copy_location(ast.Constant(value=value), node)
        return self.scalar_default(literal, typ, annotation).split('.value(', 1)[1][:-1]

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
        if isinstance(value, (list, dict, set, tuple)):
            expression = self.literal_expression(node, value, annotation)
            return (f'HostDefault<{typ}>.recipe(id: {quote(self.context)}, version: 1, '
                    f'create: () => {expression})')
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
        if value is Ellipsis:
            return 'const MontyEllipsis()'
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
        if type(value) in (list, set):
            kind = 'MontyList' if type(value) is list else 'MontySet'
            values = sorted(value, key=repr) if type(value) is set else value
            return kind + '([' + ', '.join(self.tagged_default(node, item) for item in values) + '])'
        if type(value) is dict:
            return 'MontyDict([' + ', '.join('(' + self.tagged_default(node, key) + ', ' +
                self.tagged_default(node, item) + ')' for key, item in value.items()) + '])'
        self.error(node, 'unsupported tagged default')

    def emit_scalar_registration(self, entries, base, module_name, module_docs):
        """Bind typed handlers through the public checkout registration surface."""
        job = self.job
        stem = base.removesuffix('Declaration')
        factory_name = self.identifier(job.get('aliases', {}).get(job['name'], job['name'].replace('.', '_')), self.tree, exact=True, generated=True)
        factory = '_$' + factory_name + ('Functions' if job['inline'] else 'Module')
        return_type = 'HostBindings' if job['inline'] else 'ExternalModule'
        lines = [f'{return_type} {factory}(' + ('{' if entries else ') {')]
        if any(entry['has_recipe'] for entry in entries):
            lines.append(f'  required {stem}Supplement supplement,')
        for entry in entries:
            method, args, result, declaration = entry['callback']
            lines.append(f'  required {result} Function(HostCall call, {args} args) {entry["parameter"]},')
        if entries:
            lines.append('}) {')
        if job['inline']:
            lines.append('  return HostBindings(functions: [')
        else:
            parts = module_name.split('.')
            parents = ''.join(f'ExternalModule.declared({quote(".".join(parts[:index]))}, ' +
                              (f'all: [{quote(parts[index])}], ' if parts[index].startswith('_') else '') + 'modules: ['
                              for index in range(1, len(parts)))
            lines.append(f'  return {parents}ExternalModule.declared({quote(module_name)},')
            if any(entry['callback'][3][0].startswith('_') for entry in entries):
                lines.append('    all: [' + ', '.join(quote(entry['callback'][3][0]) for entry in entries) + '],')
            lines.append(f'    docstring: {quote(module_docs) if module_docs else "null"}, functions: [')
        for entry in entries:
            method, args, result, declaration = entry['callback']
            signature = entry['signature'] + ('(supplement)' if entry['has_recipe'] else '')
            binder = 'bindAsync' if entry['is_async'] else 'bindSync'
            lines.append(f'    {signature}.{binder}({quote(declaration[0])},')
            lines.append(f'      (call, value) => {entry["parameter"]}(call, {args}({entry["unpack"]})), docstring: {entry["docs"]}),')
        lines += ['  ])' + ('])' * (len(module_name.split('.')) - 1) if not job['inline'] else '') + ';', '}']
        if job['form'] == 'class':
            lines.append(f'abstract interface class {stem}Host {{')
            for entry in entries:
                method, args, result, declaration = entry['callback']
                lines.append(f'  {result} {method}(HostCall call, {args} args);')
            lines.append('}')
        return lines

    def emit_scalars(self, functions):
        """Emit handler-free shapes and typed callbacks without raw registration."""
        mod = title(self.identifier(self.job['name'].replace('.', '_'), self.tree, stem=True))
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
            signature_value = signature + ('(supplement)' if has_recipe else '')
            shape_value = signature_value + '.shape'
            if is_async:
                shape_value = (f'HostCallableShape(parameters: {signature_value}.shape.parameters, '
                               f'result: {signature_value}.shape.result, isAsync: true)')
            if has_recipe:
                lines.append(f'HostCallableShape {shape}({supplement} supplement) => {shape_value};')
            else:
                lines.append(f'final {shape} = {shape_value};')
            entries.append(dict(callback=(method, args_class, callback_result, (fn.name, declaration)),
                                parameter=self.identifier(fn.name, fn, scope='factory', dollar=True),
                                signature=signature, product=product, result=result,
                                unpack=', '.join(values), shape=shape, parameters=descriptors,
                                has_recipe=has_recipe, is_async=is_async, docs=quote(docs) if docs else 'null'))
        recipe_members = self.members
        if recipe_members:
            supplement = '_$' + mod + 'Supplement'
            lines += [f'final class {supplement} {{',
                      f'  const {supplement}({{' + ', '.join('required this.' + name for name in recipe_members) + '});']
            lines += [f'  final {typ} {name};' for name, typ in recipe_members.items()]
            lines.append('}')
        lines += self.emit_scalar_registration(entries, base, self.job['name'], ast.get_docstring(self.tree))
        return self.checked_output('// ignore_for_file: unused_element\n' + '\n'.join(lines))

    def annotation_names(self, annotation):
        """Collect source and runtime annotation references after alias expansion."""
        resolved = self.resolve(annotation)
        shape, children = self.type_parts(resolved)
        names = set()
        if shape == 'Literal':
            names.add('Literal')
            for child in children:
                value = ast.literal_eval(child)
                if isinstance(value, float) and not math.isfinite(value):
                    names.add('float')
                if value is None:
                    names.add('None')
                if isinstance(value, bool):
                    names.add('True' if value else 'False')
        else:
            if shape == 'nullable':
                names.add('None')
            elif shape not in ('union', 'HostOptional'):
                names.add(shape)
            for child in children:
                names.update(self.annotation_names(child))
        # Source stubs retain typing spellings that runtime descriptors normalize.
        if isinstance(resolved, ast.Subscript):
            root = resolved.value
            while isinstance(root, ast.Attribute):
                root = root.value
            if isinstance(root, ast.Name):
                names.add(root.id)
        elif isinstance(resolved, ast.Name):
            names.add(resolved.id)
        return names

    def emit(self):
        for node in ast.walk(self.tree):
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                for arg, _, kind in self.scalar_parameters(node):
                    self.validate_type_constraints(arg.annotation, parameter=kind not in ('varArgs', 'varKeywords'))
                self.validate_type_constraints(node.returns)
        scalar_functions = self.scalar_functions()
        self.context = ''
        if scalar_functions is not None:
            function_names = {fn.name for fn in scalar_functions}
            names = function_names | set(self.aliases)
            runtime_names = {'int', 'float', 'str', 'bool', 'bytes', 'list', 'dict', 'set', 'tuple',
                             'object', 'type', 'Any', 'Literal', 'Optional', 'Union', 'Callable', 'typing'}
            names.update(local for local, (module, name) in self.imports.items()
                         if local in runtime_names and
                         (local != name or module not in ('typing', 'typing_extensions', 'collections.abc')))
            names.update(local for local, module in self.module_imports.items()
                         if local in runtime_names - {'typing'}
                         or (local == 'typing' and module != 'typing'))
            def check_hint(annotation):
                for root in sorted(self.annotation_names(annotation) & names):
                    self.error(annotation, f'name {root} shadows a declared annotation reference. Rename that declaration or import alias')
            for fn in scalar_functions:
                for arg, _, _ in self.scalar_parameters(fn):
                    check_hint(arg.annotation)
                check_hint(fn.returns)
            for annotation in self.aliases.values():
                check_hint(annotation)
        if scalar_functions is not None:
            return self.emit_scalars(scalar_functions)
        self.error(self.tree, 'unsupported contract. Use hand-written declarations for this surface')


def presentations(lowering):
    lowering.scalar_functions()
    raw_tree = copy.deepcopy(lowering.tree)
    for fn in raw_tree.body:
        if isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)):
            docs = ast.get_docstring(fn, clean=False)
            fn.body = ([ast.Expr(value=ast.Constant(value=docs))] if docs is not None else []) + [ast.Expr(value=ast.Constant(value=Ellipsis))]
    narrowed = copy.deepcopy(raw_tree)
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
    artifacts = {'raw.pyi': ast.unparse(raw_tree) + '\n', 'narrowed.pyi': narrow_text, 'bare.pyi': '\n'.join(bare) + '\n', 'declarations.json': json.dumps(declaration, sort_keys=True, indent=2) + '\n'}
    for suffix, content in artifacts.items():
        if suffix.endswith('.pyi'):
            try:
                StubScanner(content).scan()
            except StubScanError as error:
                raise ValueError(f'{lowering.job["source_path"]}: MONTY_UNSUPPORTED_SOURCE '
                                 f'generated {suffix}: {error}. Use scanner-compatible declarations') from error
    return artifacts


def agreement_probes(job, nominal_values=None):
    """Build calls that follow runtime conversion and Python parameter kinds."""
    lowering = Lowering(job)
    lowering.emit()
    rows = []

    def sample(annotation):
        name = ast.unparse(lowering.resolve(annotation))
        if name in lowering.codecs:
            return (nominal_values or {}).get(name)
        shape, children = lowering.type_parts(annotation)
        if shape in ('nullable', 'None', 'Any'):
            return 'None'
        if shape in ('union', 'HostOptional'):
            return sample(children[0])
        if shape == 'Literal':
            return ast.unparse(children[0])
        if any(sample(child) is None for child in children):
            return None
        if shape == 'tuple':
            return '(' + ''.join(sample(child) + ',' for child in children) + ')'
        if shape == 'list':
            return '[' + sample(children[0]) + ']'
        if shape == 'set':
            return '{' + sample(children[0]) + '}'
        if shape == 'dict':
            return '{' + sample(children[0]) + ': ' + sample(children[1]) + '}'
        return {'int': '1', 'float': '1.5', 'str': "'x'", 'bool': 'True', 'bytes': "b'x'"}.get(shape)

    for fn in lowering.scalar_functions():
        parameters = lowering.scalar_parameters(fn)
        values = {arg.arg: sample(arg.annotation) for arg, _, _ in parameters}
        if any(value is None for value in values.values()):
            continue

        extra_keywords = []
        candidate = 'unexpected'
        while len(extra_keywords) < 2:
            if candidate not in values:
                extra_keywords.append(candidate)
            candidate += '_extra'

        def call(changed=None, value=None, omitted=()):
            arguments = []
            positional = any(kind == 'varArgs' and arg is changed for arg, _, kind in parameters)
            omit_positional_tail = False
            for arg, _, kind in parameters:
                if arg.arg in omitted:
                    omit_positional_tail |= kind == 'positionalOnly'
                    continue
                if omit_positional_tail and kind == 'positionalOnly':
                    continue
                expression = value if arg is changed else values[arg.arg]
                if kind == 'positionalOnly' or positional and kind == 'positionalOrKeyword':
                    arguments.append(expression)
                elif kind == 'varArgs':
                    if arg is changed:
                        arguments.append(expression)
                elif kind == 'varKeywords':
                    if arg is changed:
                        arguments.append(extra_keywords[0] + '=' + expression)
                else:
                    arguments.append(arg.arg + '=' + expression)
            return fn.name + '(' + ', '.join(arguments) + ')'

        # Exercise each variadic cardinality without changing fixed arguments.
        for arg, _, kind in parameters:
            if kind not in ('varArgs', 'varKeywords'):
                continue
            for count in ((0, 1, 3) if kind == 'varArgs' else (0, 1, 2)):
                expression = ', '.join(
                    ('' if kind == 'varArgs' or index == 0 else extra_keywords[index] + '=')
                    + values[arg.arg] for index in range(count))
                base = call(arg, expression) if count else call()
                rows.append(dict(declaration=fn.name, parameter=arg.arg,
                                 case=f'cardinality-{count}', call=base,
                                 expected='accepted'))

        rows.append(dict(declaration=fn.name, parameter=None, case='declared-call',
                         call=call(), expected='accepted'))
        for arg, default, kind in parameters:
            lowering.context = fn.name + '.' + arg.arg
            shape, children = lowering.type_parts(arg.annotation)
            variants = [('declared', values[arg.arg], 'accepted')]
            annotation = children[0] if shape == 'HostOptional' else arg.annotation
            def accepts(value):
                try:
                    lowering.validate_default(arg, value, annotation, lowering.descriptor(annotation).typ)
                    return True
                except ValueError:
                    return False
            wrong = next((repr(value) for value in (1, 'wrong', [], {}, b'wrong', 1.25)
                          if not accepts(value)), None)
            if wrong is not None:
                variants.append(('wrong-type', wrong, 'TypeError'))
            variants.append(('none', 'None', 'accepted' if accepts(None) else 'TypeError'))
            if shape == 'int':
                variants.append(('bool-for-int', 'True', 'accepted'))
                for boundary in (-9007199254740992, 9007199254740992, -9007199254740993, 9007199254740993):
                    expected = 'accepted' if lowering.descriptor(arg.annotation).typ == 'BigInt' or abs(boundary) <= PORTABLE_INT_LIMIT else 'TypeError'
                    variants.append((f'integer-{boundary}', str(boundary), expected))
            if shape == 'float':
                variants.append(('int-for-float', '1', 'accepted'))
            for case, value, expected in variants:
                rows.append(dict(declaration=fn.name, parameter=arg.arg, case=case,
                                 call=call(arg, value), expected=expected))
            if default is not None or shape == 'HostOptional':
                rows.append(dict(declaration=fn.name, parameter=arg.arg, case='default',
                                 call=call(omitted=(arg.arg,)), expected='accepted'))
            elif kind not in ('varArgs', 'varKeywords'):
                rows.append(dict(declaration=fn.name, parameter=arg.arg, case='missing-required',
                                 call=call(omitted=(arg.arg,)), expected='TypeError'))
        if not any(kind == 'varKeywords' for _, _, kind in parameters):
            base = call()
            rows.append(dict(declaration=fn.name, parameter=None, case='unexpected-keyword',
                             call=base[:-1] + ('' if base.endswith('()') else ', ') + 'unexpected=1)', expected='TypeError'))
    async_names = {fn.name for fn in lowering.scalar_functions()
                   if isinstance(fn, ast.AsyncFunctionDef)}
    for row in rows:
        row['async'] = row['declaration'] in async_names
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
        if path.suffix == '.pyi':
            try:
                StubScanner(path.read_text(encoding='utf-8')).scan()
            except StubScanError as error:
                raise ValueError(f'{path}: {error}. Report this hostgen rendering disagreement') from error
    subprocess.run([shutil.which('dart'), '--suppress-analytics', 'format', *[str(p) for p in files if p.suffix == '.dart']], check=True)
    for path in files: print('GENERATED', path)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, SyntaxError) as error:
        sys.exit(str(error))
