import 'dart:convert';
import 'dart:io';

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:yaml/yaml.dart';

class PythonLiterals extends MultiAnalysisRule {
  PythonLiterals(this.driver, this.manifest, this.packageConfig)
    : super(
        name: 'monty_python_literals',
        description: 'Check Python literals.',
      );

  final Uri driver;
  final Uri manifest;
  final Uri packageConfig;

  static const python = LintCode(
    'monty_python_diagnostic',
    '{0}: {1}',
    severity: DiagnosticSeverity.WARNING,
  );
  static const unsupported = LintCode(
    'monty_python_unsupported_source',
    'Python literal analysis requires a non-interpolated string literal.',
    severity: DiagnosticSeverity.WARNING,
  );
  static const setup = LintCode(
    'monty_python_checker_setup',
    'Python checker setup failed: {0}.',
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  List<LintCode> get diagnosticCodes => [python, unsupported, setup];

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final root = context.package?.root.path;
    if (root == null) return;
    final options = File('$root/analysis_options.yaml');
    if (!options.existsSync()) return;
    final yaml = loadYaml(options.readAsStringSync());
    if (yaml is! YamlMap) return;
    final config = yaml['monty_analysis'];
    if (config is! YamlMap || config['check_python_literals'] != true) return;
    registry.addMethodInvocation(this, _Literals(this, config));
  }
}

class _Literals extends SimpleAstVisitor<void> {
  _Literals(this.rule, this.config);
  final PythonLiterals rule;
  final YamlMap config;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (!const [
      'feedRun',
      'feedStart',
      'feed',
    ].contains(node.methodName.name)) {
      return;
    }
    final method = node.methodName.element;
    if (!(method?.library?.uri.toString().startsWith('package:dart_monty/') ??
        false)) {
      return;
    }
    final source = node.argumentList.arguments.firstOrNull;
    if (source == null) return;
    if (source is! SimpleStringLiteral) {
      rule.reportAtNode(source, diagnosticCode: PythonLiterals.unsupported);
      return;
    }
    final map = literalOffsets(source);
    if (map == null) {
      rule.reportAtNode(source, diagnosticCode: PythonLiterals.unsupported);
      return;
    }
    final temporary = Directory.systemTemp.createTempSync('monty-check-');
    try {
      final request = File('${temporary.path}/request.json');
      request.writeAsStringSync(
        jsonEncode({
          'schema': 1,
          'source': source.value,
          'path': 'literal.py',
          if (config['global_stub'] case final String stub)
            'global_stub': {'source': stub, 'path': 'host.pyi'},
          if (config['modules'] case final YamlMap modules) 'modules': modules,
          if (config['prelude'] case final String prelude) 'prelude': prelude,
        }),
      );
      // Analyzer visitors are synchronous, so a Dart bridge owns the asynchronous process.
      final dart = File(Platform.resolvedExecutable).parent.uri
          .resolve(Platform.isWindows ? 'dart.exe' : 'dart')
          .toFilePath();
      final process = Process.runSync(dart, [
        '--packages=${rule.packageConfig.toFilePath()}',
        'run',
        rule.driver.toFilePath(),
        rule.manifest.toFilePath(),
        request.path,
      ]);
      final output = switch (process.stdout) {
        final String value => value,
        _ => throw StateError('checker bridge returned non-text output'),
      };
      if (output.isEmpty) {
        throw StateError('checker bridge failed: ${process.stderr}');
      }
      final response = jsonDecode(output);
      if (response case {'setup_error': final String error}) {
        throw StateError(error);
      }
      if (response case {
        'status': 'internal-error',
        'error': final String error,
      }) {
        throw StateError(error);
      }
      if (response case {
        'status': 'diagnostics',
        'diagnostics': final String raw,
      }) {
        final diagnostics = jsonDecode(raw);
        if (diagnostics is! List<Object?>) throw const FormatException();
        for (final diagnostic in diagnostics) {
          if (diagnostic case {
            'code': final String code,
            'message': final String message,
            'location': {'row': final int row, 'column': final int column},
            'end_location': {
              'row': final int endRow,
              'column': final int endColumn,
            },
          }) {
            final start = pythonOffset(source.value, row, column);
            final end = pythonOffset(source.value, endRow, endColumn);
            rule.reportAtOffset(
              map[start],
              map[end] - map[start],
              diagnosticCode: PythonLiterals.python,
              arguments: [code, message],
            );
          } else {
            throw const FormatException('unrecognized upstream diagnostic');
          }
        }
      }
    } on Object catch (error) {
      rule.reportAtNode(
        source,
        diagnosticCode: PythonLiterals.setup,
        arguments: [error.toString()],
      );
    } finally {
      temporary.deleteSync(recursive: true);
    }
  }
}

int pythonOffset(String source, int row, int column) {
  final lines = source.split('\n');
  var offset = 0;
  for (var i = 0; i < row - 1; i++) {
    offset += lines[i].length + 1;
  }
  return offset +
      String.fromCharCodes(lines[row - 1].runes.take(column - 1)).length;
}

List<int>? literalOffsets(SimpleStringLiteral literal) {
  final token = literal.literal.lexeme;
  final raw = token.startsWith('r') || token.startsWith('R');
  final prefix = raw ? 1 : 0;
  final quote = token[prefix];
  final width = token.startsWith(quote * 3, prefix) ? 3 : 1;
  final end = token.length - width;
  var cursor = prefix + width;
  if (width == 3) {
    if (token.startsWith('\r\n', cursor)) {
      cursor += 2;
    } else if (token.startsWith('\n', cursor)) {
      cursor++;
    }
  }
  final decoded = StringBuffer();
  final offsets = <int>[];
  while (cursor < end) {
    final start = cursor;
    var text = token[cursor++];
    if (text == '\r' && cursor < end && token[cursor] == '\n') {
      text = '\n';
      cursor++;
    }
    if (!raw && text == r'\') {
      if (cursor >= end) return null;
      final escape = token[cursor++];
      text = switch (escape) {
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        'b' => '\b',
        'f' => '\f',
        'v' => '\v',
        _ => escape,
      };
      if (escape == 'x' || escape == 'u') {
        final braced = token.startsWith('{', cursor);
        final count = escape == 'x' ? 2 : 4;
        final stop = braced ? token.indexOf('}', cursor) : cursor + count;
        if (stop < 0 || stop > end) return null;
        final hex = token.substring(cursor + (braced ? 1 : 0), stop);
        final value = int.tryParse(hex, radix: 16);
        if (value == null) return null;
        text = String.fromCharCode(value);
        cursor = stop + (braced ? 1 : 0);
      }
    }
    decoded.write(text);
    offsets.addAll(List.filled(text.length, literal.offset + start));
  }
  offsets.add(literal.offset + end);
  return decoded.toString() == literal.value ? offsets : null;
}
