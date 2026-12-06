// dart format width=120
import 'package:analyzer/dart/ast/ast.dart';

typedef StubRefusal = ({int offset, String reason});
typedef StubToken = ({String text, int offset});
typedef StubLine = ({int indent, List<StubToken> tokens});
typedef DartSpan = ({int offset, int length});

// The model ports host_stub_symbols.dart lexical rules without parsing bindings.
class StubLexer {
  StubLexer(this.source);
  final String source;
  static final _lexeme = RegExp(
    r'\#[^\r\n]*|[a-zA-Z_]\w*|(?:0[xX][\da-fA-F_]+|0[oO][0-7_]+|0[bB][01_]+|(?:\d[\d_]*(?:\.[\d_]*)?|\.\d[\d_]*)(?:[eE][+-]?[\d_]+)?[jJ]?)|\*\*=|//=|<<=|>>=|:=|==|!=|<=|>=|\+=|-=|\*=|/=|%=|@=|&=|\|=|\^=|\*\*|//|<<|>>|\.\.\.|\\(?:\r\n|[\r\n])|\r\n|[\r\n]|[^\S\r\n]+|.',
  );
  static final _operators =
      '( ) [ ] { } : ; , . ... + - * / % @ & | ^ ~ < > = ** // << >> == != <= >= '
              '+= -= *= /= %= @= &= |= ^= **= //= <<= >>='
          .split(' ')
          .toSet();
  Never _refuse(int offset, String reason) => throw FormatException(reason, source, offset);
  StubRefusal? check() {
    try {
      lines().toList();
      return null;
    } on FormatException catch (error) {
      return (offset: error.offset!, reason: error.message);
    }
  }

  int _stringEnd(int start) {
    final quote = source[start];
    final delimiter = source.startsWith(quote * 3, start) ? quote * 3 : quote;
    var offset = start + delimiter.length;
    while (offset < source.length) {
      if (source.startsWith(delimiter, offset)) return offset + delimiter.length;
      if (source[offset] == r'\') {
        offset += source.startsWith('\r\n', offset + 1) ? 3 : 2;
      } else {
        if (const {'\r', '\n'}.contains(source[offset]) && delimiter.length == 1) {
          _refuse(start, 'unterminated string');
        }
        offset++;
      }
    }
    _refuse(start, 'unterminated string');
  }

  Iterable<StubToken> _tokens() sync* {
    var offset = 0;
    while (offset < source.length) {
      final start = offset;
      if (const {'"', "'"}.contains(source[offset])) {
        offset = _stringEnd(offset);
        yield (text: '<string>', offset: start);
        continue;
      }
      final match = _lexeme.matchAsPrefix(source, offset);
      if (match == null) _refuse(offset, 'unknown token');
      var text = match[0]!;
      offset = match.end;
      final prefix = text.toLowerCase();
      if (const {'r', 'u', 'b', 'br', 'rb', 'f', 'fr', 'rf', 't', 'tr', 'rt'}.contains(prefix) &&
          offset < source.length &&
          const {'"', "'"}.contains(source[offset])) {
        if (prefix.contains(RegExp('[ft]'))) {
          _refuse(start, 'interpolated string requires expression parsing');
        }
        offset = _stringEnd(offset);
        text = prefix.contains('b') ? '<bytes>' : '<string>';
      }
      yield (text: text, offset: start);
    }
  }

  Iterable<StubLine> lines() sync* {
    final tokens = <StubToken>[];
    final brackets = <String>[];
    StubLine line() {
      final offset = tokens.first.offset;
      final start = source.substring(0, offset).lastIndexOf(RegExp(r'[\r\n]')) + 1;
      var indent = 0;
      for (var i = start; i < offset; i++) {
        indent = source[i] == '\t'
            ? indent + 8 - indent % 8
            : source[i] == '\f'
            ? 0
            : indent + 1;
      }
      return (indent: indent, tokens: List.of(tokens));
    }

    for (final token in _tokens()) {
      final text = token.text;
      if (text.startsWith('#')) continue;
      if (const {'\n', '\r\n', '\r'}.contains(text)) {
        if (brackets.isEmpty && tokens.isNotEmpty) {
          yield line();
          tokens.clear();
        }
        continue;
      }
      if (text.trim().isEmpty) continue;
      if (!const {'<string>', '<bytes>'}.contains(text)) {
        if (const {'global', 'nonlocal', ':='}.contains(text)) _refuse(token.offset, text);
        if (text.startsWith(r'\')) _refuse(token.offset, 'backslash continuation');
        if (!RegExp(r'^(?:\d|\.\d)').hasMatch(text)) {
          if (text.codeUnits.any((unit) => unit > 127)) {
            _refuse(token.offset, 'identifier requires Unicode normalization');
          }
          if (!RegExp(r'^[\w.]+$').hasMatch(text) && !_operators.contains(text)) _refuse(token.offset, 'unknown token');
        }
        if ('([{'.contains(text)) brackets.add(text);
        if (')]}'.contains(text) && (brackets.isEmpty || '([{'.indexOf(brackets.removeLast()) != ')]}'.indexOf(text))) {
          _refuse(token.offset, 'unbalanced delimiter');
        }
      }
      tokens.add(token);
    }
    if (brackets.isNotEmpty) _refuse(source.length, 'unclosed delimiter');
    if (tokens.isNotEmpty) yield line();
  }
}

class StubText {
  StubText(this.text, this.spans, this.end);
  final String text;
  final List<DartSpan> spans;
  final int end;
  DartSpan span(int offset) => offset < spans.length ? spans[offset] : (offset: end, length: 1);

  static StubText? decode(Expression? expression) {
    if (expression is AdjacentStrings) {
      final parts = expression.strings.map(decode).toList();
      if (parts.isEmpty || parts.any((part) => part == null)) return null;
      return StubText(parts.map((part) => part!.text).join(), [
        for (final part in parts) ...part!.spans,
      ], parts.last!.end);
    }
    if (expression is! SimpleStringLiteral || expression.literal.isSynthetic) return null;
    final literal = expression.literal.lexeme;
    final raw = expression.isRaw;
    final quote = raw ? 1 : 0;
    final width = expression.isMultiline ? 3 : 1;
    final end = literal.length - width;
    var i = quote + width;
    if (end < i) return null;
    if (width == 3) {
      final first = RegExp(r'[ \t]*\r?\n').matchAsPrefix(literal, i);
      if (first != null) i = first.end;
    }
    final value = StringBuffer();
    final spans = <DartSpan>[];
    while (i < end) {
      final start = i;
      var char = literal[i++];
      if (char == '\r' && i < end && literal[i] == '\n') {
        i++;
        char = '\n';
      } else if (!raw && char == r'\') {
        if (i >= end) return null;
        final escape = literal[i++];
        char = const {'n': '\n', 'r': '\r', 't': '\t', 'b': '\b', 'f': '\f', 'v': '\v'}[escape] ?? escape;
        if (escape == 'x' || escape == 'u') {
          final braces = escape == 'u' && i < end && literal[i] == '{';
          if (braces) i++;
          final stop = braces ? literal.indexOf('}', i) : i + (escape == 'x' ? 2 : 4);
          if (stop < i || stop > end) return null;
          final code = int.tryParse(literal.substring(i, stop), radix: 16);
          if (code == null || code < 0 || code > 0x10ffff) return null;
          char = String.fromCharCode(code);
          i = stop + (braces ? 1 : 0);
        }
      }
      value.write(char);
      for (var unit = 0; unit < char.length; unit++) {
        spans.add((offset: expression.offset + start, length: i - start));
      }
    }
    if (value.toString() != expression.value) return null;
    return StubText(expression.value, spans, expression.offset + end);
  }
}
