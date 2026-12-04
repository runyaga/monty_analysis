import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:monty_analysis/src/literal_check/rule.dart';
import 'package:test/test.dart';

SimpleStringLiteral literal(String token) {
  final unit = parseString(content: 'const source = $token;').unit;
  return (unit.declarations.single as TopLevelVariableDeclaration)
          .variables
          .variables
          .single
          .initializer!
      as SimpleStringLiteral;
}

void main() {
  test('escaped newline and Unicode map back to the Dart token', () {
    final node = literal(r"'a\n\u{1f600}z'");
    final offsets = literalOffsets(node)!;
    expect(node.value, 'a\n😀z');
    expect(offsets.length, node.value.length + 1);
    expect(offsets[1], node.offset + 2);
    expect(offsets[2], node.offset + 4);
    expect(offsets[3], offsets[2]);
    expect(offsets[4], node.offset + 13);
  });

  test('raw triple quoted literals omit the initial newline', () {
    final node = literal("r'''\na\\nb\n'''");
    final offsets = literalOffsets(node)!;
    expect(node.value, 'a\\nb\n');
    expect(offsets.first, node.offset + 5);
    expect(offsets.last, node.end - 3);
  });

  test('Python code point columns map to Dart UTF-16 offsets', () {
    expect(pythonOffset('😀x\ny', 1, 2), 2);
    expect(pythonOffset('😀x\ny', 2, 1), 4);
  });
}
