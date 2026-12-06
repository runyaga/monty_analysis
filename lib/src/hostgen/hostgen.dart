import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'manifest.dart';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';

String digest(String path) => sha256
    .convert(
      utf8.encode(
        File.fromUri(Uri.file(path))
            .readAsStringSync()
            .replaceAll('\r\n', '\n'),
      ),
    )
    .toString();
Object? plain(Object? value) => switch (value) {
  final YamlMap map => {
    for (final entry in map.entries) '${entry.key}': plain(entry.value),
  },
  final YamlList list => list.map(plain).toList(),
  _ => value,
};

final class _Aliases extends RecursiveAstVisitor<void> {
  _Aliases(this.module);
  final String module;
  final values = <String, String>{};
  String get type =>
      '_\$${module[0].toUpperCase()}${module.substring(1)}Supplement';
  void read(ArgumentList arguments) {
    for (final argument in arguments.arguments) {
      if (argument
          case NamedArgument(
            argumentExpression: final InstanceCreationExpression alias,
          )
          when alias.constructorName.type.toSource() == 'DartAlias') {
        if (alias.argumentList.arguments case [
          SimpleStringLiteral(value: final python),
          SimpleStringLiteral(value: final dart),
        ]) {
          values[python] = dart;
        } else {
          throw const FormatException('DartAlias requires two literal names');
        }
      }
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.type.toSource() == type) read(node.argumentList);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == type) read(node.argumentList);
    super.visitMethodInvocation(node);
  }
}

Map<String, String> aliasesFrom(String path, String module) {
  final visitor = _Aliases(module);
  parseString(
    content: File.fromUri(Uri.file(path)).readAsStringSync(),
    path: path,
  ).unit.accept(visitor);
  return visitor.values;
}

int sourceLineOf(SimpleStringLiteral literal, String path) {
  final source = File.fromUri(Uri.file(path)).readAsStringSync();
  var line = source.substring(0, literal.offset).split('\n').length - 1;
  final text = source
      .substring(literal.offset, literal.end)
      .replaceAll('\r\n', '\n');
  final token = text.startsWith('r') ? text.substring(1) : text;
  final quote = String.fromCharCode(39);
  if ((token.startsWith(quote * 3) || token.startsWith('"' * 3)) &&
      token.length > 3 &&
      token[3] == '\n') {
    line++;
  }
  return line;
}

int sourceColumnOf(SimpleStringLiteral literal, String path) {
  final source = File.fromUri(Uri.file(path)).readAsStringSync();
  final text = source
      .substring(literal.offset, literal.end)
      .replaceAll('\r\n', '\n');
  final raw = text.startsWith('r');
  final token = raw ? text.substring(1) : text;
  final quote = token[0];
  final quotes = token.startsWith(quote * 3) ? 3 : 1;
  if (token.length > quotes && token[quotes] == '\n') return 0;
  final prefix = source.substring(0, literal.offset);
  return literal.offset - prefix.lastIndexOf('\n') - 1 + quotes + (raw ? 1 : 0);
}

String dartLocation(String path, int offset) {
  final prefix = File.fromUri(Uri.file(path))
      .readAsStringSync()
      .substring(0, offset);
  return '$path:${prefix.split('\n').length}:${offset - prefix.lastIndexOf('\n')}';
}

String artifactPath(Map<String, Object?> job, String suffix) {
  final library = '${job['library']}'.replaceFirst(RegExp(r'\.dart$'), '');
  return 'hostgen/$library/${job['name']}.$suffix';
}

Future<void> main(List<String> arguments) async {
  final manifest = File('hostgen.manifest.json');
  final asset = await Isolate.resolvePackageUri(
    Uri.parse('package:monty_analysis/src/hostgen/emit.py'),
  );
  if (asset == null) throw StateError('Missing installed hostgen assets');
  final emitter = File.fromUri(asset);
  final toolInputs = <String, File>{
    '@monty_analysis/emit.py': emitter,
    '@monty_analysis/hostgen.dart': File.fromUri(
      (await Isolate.resolvePackageUri(
        Uri.parse('package:monty_analysis/src/hostgen/hostgen.dart'),
      ))!,
    ),
    '@monty_analysis/manifest.dart': File.fromUri(
      (await Isolate.resolvePackageUri(
        Uri.parse('package:monty_analysis/src/hostgen/manifest.dart'),
      ))!,
    ),
    '@monty_analysis/pubspec.yaml': File.fromUri(
      (await Isolate.resolvePackageUri(
        Uri.parse('package:monty_analysis/src/hostgen/emit.py'),
      ))!.resolve('../../../pubspec.yaml'),
    ),
    '@monty_analysis/bin/hostgen.dart': File.fromUri(
      (await Isolate.resolvePackageUri(
        Uri.parse('package:monty_analysis/src/hostgen/emit.py'),
      ))!.resolve('../../../bin/hostgen.dart'),
    ),
  };
  const optionalInputs = {'pubspec.lock', 'lib/host_authoring.dart'};
  final inputs = <String>{'pubspec.yaml', ...optionalInputs};
  final owners = <String>[];
  for (final directory in ['bin', 'lib']) {
    if (!Directory.fromUri(Uri.file(directory)).existsSync()) continue;
    for (final file in Directory.fromUri(
      Uri.file(directory),
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.endsWith('.g.dart'))
        continue;
      final source = file.readAsStringSync();
      if (source.contains('@PythonStubs'))
        owners.add(file.path.replaceAll(r'\', '/'));
    }
  }
  owners.sort();
  if (arguments.contains('--check')) {
    if (!manifest.existsSync()) {
      stderr.writeln('STALE missing hostgen manifest');
      exitCode = 1;
      return;
    }
    final stale = staleManifest(
      manifest.readAsStringSync(),
      owners: owners,
      read: (path) {
        final toolFile = toolInputs[path] ?? File.fromUri(Uri.file(path));
        return toolFile.existsSync() ? toolFile.readAsStringSync() : null;
      },
    );
    for (final path in stale) stderr.writeln('STALE $path');
    exitCode = stale.isEmpty ? 0 : 1;
    if (stale.isEmpty)
      stdout.writeln('FRESH hostgen hashes (Python not required)');
    return;
  }
  final document = loadYaml(
    File('pubspec.yaml').readAsStringSync(),
    sourceUrl: Uri.parse('pubspec.yaml'),
  );
  final config = plain(document);
  Map<String, Object?> optionLocations(String name) {
    Object? node = document;
    for (final key in ['dart_monty', 'hostgen', name]) {
      if (node is! YamlMap) return {};
      node = node.nodes.entries
          .where((e) => e.key.value == key)
          .firstOrNull
          ?.value;
    }
    if (node is! YamlMap) return {};
    return {
      for (final entry in node.nodes.entries)
        '${entry.key.value}': {
          'path': 'pubspec.yaml',
          'line': entry.key.span.start.line + 1,
          'column': entry.key.span.start.column + 1,
        },
    };
  }

  final modules = switch (config) {
    {'dart_monty': {'hostgen': final Map<String, Object?> value}} => value,
    _ => <String, Object?>{},
  };
  final jobs = <Map<String, Object?>>[];
  for (final path in owners) {
    inputs.add(path);
    final unit = parseString(
      content: File.fromUri(Uri.file(path)).readAsStringSync(),
      path: path,
    ).unit;
    for (final declaration in unit.declarations) {
      for (final annotation in declaration.metadata.where(
        (a) =>
            a.name.name == 'PythonStubs' || a.name.name == 'PythonStubs.file',
      )) {
        String name;
        String? source;
        String? stub;
        var sourceLine = 0;
        var sourceColumn = 0;
        var form = 'constant';
        final args = annotation.arguments?.arguments ?? [];
        for (final arg in args) {
          if (arg is SimpleStringLiteral) {
            if (annotation.constructorName?.name == 'file' ||
                annotation.name.name == 'PythonStubs.file') {
              stub = arg.value;
            } else {
              source = arg.value;
              sourceLine = sourceLineOf(arg, path);
              sourceColumn = sourceColumnOf(arg, path);
            }
          }
          if (arg is NamedArgument &&
              arg.name.lexeme == 'file' &&
              arg.argumentExpression is SimpleStringLiteral) {
            if (arg.argumentExpression case SimpleStringLiteral(:final value))
              stub = value;
          }
        }
        switch (declaration) {
          case TopLevelVariableDeclaration(:final variables):
            if (!variables.isConst ||
                variables.variables.length != 1 ||
                source != null)
              throw FormatException(
                '${dartLocation(path, annotation.offset)}: MONTY_UNSUPPORTED_SOURCE PythonStubs requires one const literal',
              );
            final variable = variables.variables.single;
            name = variable.name.lexeme;
            if (stub == null) {
              if (variable.initializer case final SimpleStringLiteral literal) {
                source = literal.value;
                sourceLine = sourceLineOf(literal, path);
                sourceColumn = sourceColumnOf(literal, path);
              } else {
                throw FormatException(
                  '${dartLocation(path, variable.offset)}: MONTY_UNSUPPORTED_SOURCE requires one non-interpolated literal',
                );
              }
            }
          case ClassDeclaration(:final namePart):
            name = namePart.typeName.lexeme;
            name = name[0].toLowerCase() + name.substring(1);
            form = 'class';
          default:
            throw FormatException(
              '${dartLocation(path, annotation.offset)}: MONTY_UNSUPPORTED_SOURCE unsupported annotation target',
            );
        }
        final options = switch (modules[name]) {
          final Map<String, Object?> value => value,
          _ => <String, Object?>{},
        };
        if (stub != null) {
          inputs.add(stub);
          source = File.fromUri(Uri.file(stub)).readAsStringSync();
        }
        if (source == null)
          throw FormatException(
            '${dartLocation(path, annotation.offset)}: MONTY_UNSUPPORTED_SOURCE missing Python source',
          );
        jobs.add({
          ...options,
          'option_locations': optionLocations(name),
          'package': switch (config) {
            {'name': final String name} => name,
            _ => '',
          },
          'name': name,
          'library': path,
          'source': source,
          'source_path': stub ?? path,
          'source_line': stub == null ? sourceLine : 0,
          'source_column': stub == null ? sourceColumn : 0,
          'aliases': {
            ...switch (options['aliases']) {
              final Map<String, Object?> a => a,
              _ => <String, Object?>{},
            },
            ...aliasesFrom(path, name),
          },
          'inline': true,
          'form': form,
        });
      }
    }
  }
  for (final entry in modules.entries) {
    if (entry.value case final Map<String, Object?> options
        when options.containsKey('library')) {
      final stub = '${options['stubs']}';
      inputs.addAll([stub, '${options['library']}']);
      jobs.add({
        ...options,
        'option_locations': optionLocations(entry.key),
        'package': switch (config) {
          {'name': final String name} => name,
          _ => '',
        },
        'name': entry.key,
        'source': File.fromUri(Uri.file(stub)).readAsStringSync(),
        'source_path': stub,
        'aliases': {
          ...switch (options['aliases']) {
            final Map<String, Object?> a => a,
            _ => <String, Object?>{},
          },
          if (options['supplement'] case final String supplement)
            ...aliasesFrom(supplement, entry.key),
        },
        'inline': false,
        'form': 'library',
      });
    }
  }
  for (final job in jobs) {
    if (job['supplement'] case final String supplement) inputs.add(supplement);
    if (job['dependencies'] case final Map<String, Object?> deps)
      inputs.addAll(deps.values.map((v) => '$v'));
  }
  final hashes = {
    for (final path in inputs.toList()..sort())
      path:
          optionalInputs.contains(path) &&
              !File.fromUri(Uri.file(path)).existsSync()
          ? null
          : digest(path),
    for (final entry in toolInputs.entries) entry.key: digest(entry.value.path),
  };
  final process = await Process.start(
    Platform.environment['HOSTGEN_PYTHON'] ?? 'python3',
    [emitter.path],
  );
  process.stdin.write(jsonEncode({'jobs': jobs, 'hashes': hashes}));
  await process.stdin.close();
  await Future.wait([
    stdout.addStream(process.stdout),
    stderr.addStream(process.stderr),
  ]);
  exitCode = await process.exitCode;
  if (exitCode != 0) return;
  final outputs = <String>{
    'hostgen/upstream-divergences.md',
    for (final job in jobs) ...[
      artifactPath(job, 'raw.pyi'),
      artifactPath(job, 'narrowed.pyi'),
      artifactPath(job, 'bare.pyi'),
      artifactPath(job, 'declarations.json'),
      artifactPath(job, 'agreement.json'),
    ],
    for (final job in jobs)
      '${job['library']}'.replaceFirst(RegExp(r'\.dart$'), '.g.dart'),
  };
  manifest.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert({
      'schema': 2,
      'owners': owners,
      'declaredNames': (jobs.expand((job) {
        final artifact = jsonDecode(File.fromUri(Uri.file(artifactPath(job, 'declarations.json'))).readAsStringSync());
        if (artifact case {'declarations': final List<Object?> declarations}) {
          return declarations.whereType<Map<String, Object?>>().map((d) => '${d['name']}');
        }
        throw const FormatException('Invalid declaration artifact');
      }).toSet().toList()..sort()),
      'inputs': hashes,
      'outputs': {for (final path in outputs.toList()..sort()) path: digest(path)},
    })}\n',
  );
}
