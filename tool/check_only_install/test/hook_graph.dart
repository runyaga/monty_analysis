import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  final config = File('.dart_tool/package_config.json').absolute;
  final data = jsonDecode(await config.readAsString()) as Map<String, dynamic>;
  for (final package in data['packages'] as List<dynamic>) {
    final entry = package as Map<String, dynamic>;
    final root = Directory.fromUri(
      config.uri.resolve(entry['rootUri'] as String),
    );
    var hooks = 0;
    await for (final item in root.list(recursive: true, followLinks: false)) {
      if (item is Directory &&
          item.uri.pathSegments.where((s) => s.isNotEmpty).last == 'hook') {
        hooks++;
      }
    }
    if (hooks != 0)
      throw StateError('${entry['name']} contains $hooks hook directories');
    stdout.writeln('${entry['name']}: hook directories=$hooks');
  }
}
