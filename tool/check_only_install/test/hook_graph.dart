import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

Future<void> main(List<String> args) async {
  final config = File(
    args.isEmpty ? '.dart_tool/package_config.json' : args.single,
  ).absolute;
  final data = jsonDecode(await config.readAsString()) as Map<String, dynamic>;
  for (final package in data['packages'] as List<dynamic>) {
    final entry = package as Map<String, dynamic>;
    final root = Directory.fromUri(
      config.uri.resolve(entry['rootUri'] as String),
    );
    final name = entry['name'] as String;
    final spec = loadYaml(
      await File.fromUri(root.uri.resolve('pubspec.yaml')).readAsString(),
    ) as YamlMap;
    if (spec['hooks'] != null) throw StateError('$name has hooks');
    if (await Directory.fromUri(root.uri.resolve('hook')).exists()) {
      throw StateError('$name has native hooks');
    }
    if (name.startsWith('native_assets') ||
        name.startsWith('native_toolchain')) {
      throw StateError('$name is a native build dependency');
    }
    stdout.writeln('$name: no hooks or native build dependencies');
  }
}
