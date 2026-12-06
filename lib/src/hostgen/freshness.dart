import 'dart:convert';
import 'dart:io' as io;

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/file_system/file_system.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../package_asset.dart';
import 'manifest.dart';

const toolAssets = {
  '@monty_analysis/emit.py': 'lib/src/hostgen/emit.py',
  '@monty_analysis/hostgen.dart': 'lib/src/hostgen/hostgen.dart',
  '@monty_analysis/manifest.dart': 'lib/src/hostgen/manifest.dart',
  '@monty_analysis/freshness.dart': 'lib/src/hostgen/freshness.dart',
  '@monty_analysis/package_asset.dart': 'lib/src/package_asset.dart',
  '@monty_analysis/workspace_io.dart': 'lib/src/workspace_io.dart',
  '@monty_analysis/pubspec.yaml': 'pubspec.yaml',
  '@monty_analysis/bin/hostgen.dart': 'bin/hostgen.dart',
};

Future<Map<String, String Function()>> installedToolAssets() async {
  final files = [
    await packageAssetFile('lib/src/hostgen/emit.py'),
    await packageAssetFile('lib/src/hostgen/hostgen.dart'),
    await packageAssetFile('lib/src/hostgen/manifest.dart'),
    await packageAssetFile('lib/src/hostgen/freshness.dart'),
    await packageAssetFile('lib/src/package_asset.dart'),
    await packageAssetFile('lib/src/workspace_io.dart'),
    await packageAssetFile('pubspec.yaml'),
    await packageAssetFile('bin/hostgen.dart'),
  ];
  return {
    for (final (index, key) in toolAssets.keys.indexed)
      key: files[index].readAsStringSync,
  };
}

String normalizedPath(String path) =>
    p.posix.normalize(path.replaceAll(r'\', '/'));

String artifactPath(Map<String, Object?> job, String suffix) {
  final library = normalizedPath('${job['library']}')
      .replaceFirst(RegExp(r'\.dart$'), '');
  return 'hostgen/$library/${job['name']}.$suffix';
}

bool isPythonStubsAnnotation(Annotation annotation) =>
    annotation.name.name == 'PythonStubs' ||
    annotation.name.name == 'PythonStubs.file';

final class FreshnessInventory {
  FreshnessInventory(this.provider, this.root, this.assets) {
    void walk(Folder folder) {
      if (!folder.exists) return;
      for (final child in folder.getChildren()) {
        if (child is Folder) {
          walk(child);
        } else if (child.path.endsWith('.dart') &&
            !child.path.endsWith('.g.dart')) {
          final path = normalizedPath(
            provider.pathContext.relative(child.path, from: root),
          );
          final source = read(path)!;
          if (!source.contains('@PythonStubs')) continue;
          final parsed = parseString(
            content: source,
            throwIfDiagnostics: false,
          );
          if (parsed.errors.isNotEmpty) {
            owners.add(path);
            inputs.add(path);
            parseErrors.add('syntax errors in $path');
            continue;
          }
          for (final declaration in parsed.unit.declarations) {
            for (final annotation in declaration.metadata) {
              if (!isPythonStubsAnnotation(annotation)) continue;
              if (!owners.contains(path)) owners.add(path);
              inputs.add(path);
              final name = switch (declaration) {
                TopLevelVariableDeclaration(:final variables) =>
                  variables.variables.first.name.lexeme,
                ClassDeclaration(:final namePart) =>
                  namePart.typeName.lexeme[0].toLowerCase() +
                      namePart.typeName.lexeme.substring(1),
                _ => '',
              };
              jobs.add({'name': name, 'library': path});
              for (final argument
                  in annotation.arguments?.arguments ?? <Expression>[]) {
                if (argument is SimpleStringLiteral &&
                        annotation.toSource().startsWith('@PythonStubs.file') ||
                    argument is NamedArgument &&
                        argument.name.lexeme == 'file') {
                  final value = argument is NamedArgument
                      ? argument.argumentExpression
                      : argument;
                  if (value is SimpleStringLiteral)
                    inputs.add(normalizedPath(value.value));
                }
              }
            }
          }
        }
      }
    }

    for (final directory in ['bin', 'lib']) {
      walk(provider.getFolder(provider.pathContext.join(root, directory)));
    }
    owners.sort();
    Object? config;
    try {
      config = loadYaml(read('pubspec.yaml') ?? '');
    } on YamlException {
      config = null;
    }
    if (config is YamlMap && config['dart_monty'] is YamlMap) {
      final modules = (config['dart_monty'] as YamlMap)['hostgen'];
      if (modules is YamlMap) {
        for (final entry in modules.entries) {
          final options = entry.value;
          if (options is! YamlMap) continue;
          for (final key in ['library', 'stubs', 'supplement']) {
            if (options[key] case final String path)
              inputs.add(normalizedPath(path));
          }
          if (options['dependencies'] case final YamlMap dependencies) {
            inputs.addAll(
              dependencies.values.whereType<String>().map(normalizedPath),
            );
          }
          if (options['library'] case final String library) {
            libraries.add(normalizedPath(library));
            jobs.add({
              'name': '${entry.key}',
              'library': normalizedPath(library),
            });
          }
        }
      }
    }
    libraries.addAll(owners);
    for (final job in jobs) {
      outputs.add(
        '${job['library']}'.replaceFirst(RegExp(r'\.dart$'), '.g.dart'),
      );
      for (final suffix in [
        'raw.pyi',
        'narrowed.pyi',
        'bare.pyi',
        'declarations.json',
        'agreement.json',
      ]) {
        outputs.add(artifactPath(job, suffix));
      }
    }
  }

  final ResourceProvider provider;
  final String root;
  final Map<String, String Function()> assets;
  final owners = <String>[];
  final parseErrors = <String>[];
  final libraries = <String>{};
  final jobs = <Map<String, Object?>>[];
  final inputs = <String>{
    'pubspec.yaml',
    ...optionalInputs,
    ...toolAssets.keys,
  };
  final outputs = <String>{'hostgen/upstream-divergences.md'};

  String? read(String path) {
    if (path.startsWith('@monty_analysis/')) {
      try {
        return assets[path]?.call();
      } on io.FileSystemException {
        return null;
      }
    }
    final file = provider.getFile(
      provider.pathContext.join(root, normalizedPath(path)),
    );
    return file.exists ? file.readAsStringSync() : null;
  }

  Map<String, String?> hashes(Iterable<String> paths) => {
    for (final path in paths.toList()..sort())
      path: switch (read(path)) {
        final String source => sourceHash(source),
        _ => null,
      },
  };

  List<String> stale() {
    final manifest = read('hostgen.manifest.json');
    if (manifest == null)
      return [
        ...parseErrors,
        if (libraries.isNotEmpty) 'missing hostgen manifest',
      ];
    return [
      ...parseErrors,
      ...staleManifest(
        manifest,
        owners: owners,
        read: read,
        inputs: inputs,
        outputs: outputs,
      ),
    ];
  }

  Set<String> get diagnosticLibraries {
    final result = {...libraries};
    try {
      final saved = jsonDecode(read('hostgen.manifest.json') ?? '{}');
      if (saved case {'outputs': final Map<String, Object?> outputs}) {
        result.addAll(
          outputs.keys
              .where((path) => path.endsWith('.g.dart'))
              .map(
                (path) =>
                    normalizedPath(path)
                        .replaceFirst(RegExp(r'\.g\.dart$'), '.dart'),
              ),
        );
      }
    } on FormatException {
      return result;
    }
    return result;
  }
}
