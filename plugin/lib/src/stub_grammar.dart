// dart format width=120
import 'stub_lexer.dart';

typedef StubSymbol = ({String path, int offset, int length});

// The grammar classifies bindings without parsing expression values.
class StubGrammar {
  StubGrammar(this.source, [this.module = '']);
  final String source;
  final String module;
  final symbols = <StubSymbol>[];
  Never refuse(int offset, String reason) => throw FormatException(reason, source, offset);
  StubRefusal? check() {
    symbols.clear();
    try {
      final scopes = <({int indent, List<String> path, bool function})>[];
      for (final line in StubLexer(source).lines()) {
        while (scopes.isNotEmpty && scopes.last.indent >= line.indent) {
          scopes.removeLast();
        }
        if (scopes.any((scope) => scope.function)) continue;
        final block = statement(line.tokens, scopes.lastOrNull?.path ?? []);
        if (block != null) scopes.add((indent: line.indent, path: block.path, function: block.function));
      }
      return null;
    } on FormatException catch (error) {
      symbols.clear();
      return (offset: error.offset!, reason: error.message);
    }
  }

  void bind(StubToken token, List<String> scope) => symbols.add((
    path: [if (module.isNotEmpty) module, ...scope, token.text].join('.'),
    offset: token.offset,
    length: token.text.length,
  ));
  static bool name(String text) => RegExp(r'^[a-zA-Z_]\w*$').hasMatch(text) && !_keywords.contains(text);
  static int delta(String text) => const {'(': 1, '[': 1, '{': 1, ')': -1, ']': -1, '}': -1}[text] ?? 0;
  static List<List<StubToken>> split(List<StubToken> tokens, String separator) {
    final parts = <List<StubToken>>[];
    var depth = 0, lambdas = 0, start = 0;
    for (var i = 0; i < tokens.length; i++) {
      final text = tokens[i].text;
      if (depth == 0 && text == 'lambda') lambdas++;
      if (depth == 0 && text == ':' && lambdas > 0) {
        lambdas--;
        continue;
      }
      if (depth == 0 && lambdas == 0 && text == separator) {
        parts.add(tokens.sublist(start, i));
        start = i + 1;
      }
      depth += delta(text);
    }
    return [...parts, tokens.sublist(start)];
  }

  static int find(List<StubToken> tokens, String separator) {
    final parts = split(tokens, separator);
    return parts.length == 1 ? -1 : parts.first.length;
  }

  static List<StubToken> unwrap(List<StubToken> tokens) {
    if (tokens.isEmpty || !const {'(', '['}.contains(tokens.first.text)) return tokens;
    var depth = 0;
    for (var i = 0; i < tokens.length; i++) {
      depth += delta(tokens[i].text);
      if (depth == 0) return i == tokens.length - 1 ? tokens.sublist(1, i) : tokens;
    }
    return tokens;
  }

  ({List<String> path, bool function})? statement(List<StubToken> tokens, List<String> scope) {
    var body = tokens;
    if (tokens.first.text == 'async') {
      body = tokens.sublist(1);
      if (body.isEmpty || !const {'def', 'for', 'with'}.contains(body.first.text)) {
        refuse(tokens.first.offset, 'unsupported async statement');
      }
    }
    final kind = body.first.text;
    if (kind == 'def' || kind == 'class') {
      if (body.length < 3 || !name(body[1].text)) refuse(body.first.offset, 'incomplete declaration');
      bind(body[1], scope);
      final colon = find(body, ':');
      if (colon < 0) refuse(body.first.offset, 'missing suite');
      final child = [...scope, body[1].text];
      if (colon + 1 == body.length) return (path: child, function: kind == 'def');
      if (kind == 'class') simpleList(body.sublist(colon + 1), child);
    } else if (const {'if', 'elif', 'else', 'try', 'except', 'finally', 'while', 'for', 'with'}.contains(kind)) {
      final colon = find(body, ':');
      if (colon < 0) refuse(body.first.offset, 'missing suite');
      final header = body.sublist(1, colon);
      if (kind == 'for') {
        final separator = find(header, 'in');
        if (separator < 0) refuse(body.first.offset, 'missing for iterable');
        targets(header.sublist(0, separator), scope);
      }
      if (kind == 'with' || kind == 'except') {
        for (final item in kind == 'with' ? split(unwrap(header), ',') : [header]) {
          final separator = find(item, 'as');
          if (separator >= 0) targets(item.sublist(separator + 1), scope);
        }
      }
      simpleList(body.sublist(colon + 1), scope);
    } else if (tokens.first.text != '@') {
      simpleList(tokens, scope);
    }
    return null;
  }

  void simpleList(List<StubToken> tokens, List<String> scope) {
    for (final item in split(tokens, ';')) {
      if (item.isNotEmpty) simple(item, scope);
    }
  }

  void simple(List<StubToken> tokens, List<String> scope) {
    final first = tokens.first;
    if (first.text == 'import' || first.text == 'from') {
      final start = first.text == 'import' ? 1 : find(tokens, 'import') + 1;
      if (start == 0) refuse(first.offset, 'incomplete import');
      var items = tokens.sublist(start);
      if (first.text == 'from') {
        if (items.isNotEmpty && items.first.text == '[') refuse(items.first.offset, 'square bracket from import');
        items = unwrap(items);
      } else if (items.any((token) => const {'(', ')'}.contains(token.text))) {
        refuse(items.first.offset, 'parenthesized import');
      }
      for (final item in split(items, ',')) {
        if (item.isEmpty) continue;
        if (item.any((token) => token.text == '*')) refuse(item.first.offset, 'star import has unknown bindings');
        final binding = find(item, 'as') < 0 ? item.first : item.last;
        if (!name(binding.text)) refuse(binding.offset, 'unknown import binding');
        bind(binding, scope);
      }
      return;
    }
    if (tokens.length == 1 && const {'pass', 'break', 'continue'}.contains(first.text)) return;
    if (first.text == 'type') {
      final separator = find(tokens, '=');
      if (separator < 2 || separator >= tokens.length - 1 || split(tokens, '=').length != 2) {
        refuse(first.offset, 'incomplete type alias');
      }
      final header = tokens.sublist(2, separator);
      if (!name(tokens[1].text) ||
          !(header.isEmpty ||
              (header.length > 2 && header.first.text == '[' && unwrap(header).length == header.length - 2))) {
        refuse(tokens[1].offset, 'unsupported type alias target');
      }
      bind(tokens[1], scope);
      return;
    }
    if (const {'match', 'case', '_'}.contains(first.text)) refuse(first.offset, first.text);
    final annotation = find(tokens, ':');
    final assignments = split(tokens, '=');
    if (annotation >= 0 && (assignments.length == 1 || annotation < assignments.first.length)) {
      targets(tokens.sublist(0, annotation), scope);
      return;
    }
    if (assignments.length > 1) {
      for (final target in assignments.take(assignments.length - 1)) {
        targets(target, scope);
      }
      return;
    }
    for (final operator in ['+=', '-=', '*=', '@=', '/=', '//=', '%=', '**=', '>>=', '<<=', '&=', '^=', '|=']) {
      final index = find(tokens, operator);
      if (index >= 0) {
        targets(tokens.sublist(0, index), scope);
        return;
      }
    }
    if ((const {'<string>', '<bytes>'}.contains(first.text) && tokens.every((token) => token.text == first.text)) ||
        (tokens.length == 1 && first.text == '...'))
      return;
    refuse(first.offset, 'unsupported ${first.text} statement');
  }

  void targets(List<StubToken> tokens, List<String> scope) {
    if (tokens.isEmpty) refuse(source.length, 'empty binding target');
    final items = split(tokens, ',');
    if (items.length > 1) {
      for (final item in items) {
        if (item.isNotEmpty) targets(item, scope);
      }
      return;
    }
    final inner = unwrap(tokens);
    if (inner.length != tokens.length) {
      if (inner.isNotEmpty) targets(inner, scope);
    } else if (tokens.first.text == '*') {
      targets(tokens.sublist(1), scope);
    } else if (tokens.length == 1 && name(tokens.first.text)) {
      bind(tokens.first, scope);
    } else if (tokens.last.text == ']' || (tokens.length > 2 && tokens[tokens.length - 2].text == '.')) {
      return;
    } else {
      refuse(tokens.first.offset, 'unknown binding target');
    }
  }
}

final _keywords =
    ('False None True and as assert async await break class continue def del elif else except finally '
            'for from global if import in is lambda nonlocal not or pass raise return try while with yield')
        .split(' ')
        .toSet();
