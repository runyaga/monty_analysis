import 'dart:io';
import 'dart:isolate';

Future<Uri> _packageAssetUri(String path) async {
  final root = await Isolate.resolvePackageUri(
    Uri.parse('package:monty_analysis/'),
  );
  if (root == null) throw StateError('Missing installed monty_analysis assets');
  return root.resolve(path);
}

// Paths are string literals relative to the installed package lib directory.
Future<File> packageAssetFile(String path) async =>
    File.fromUri(await _packageAssetUri(path));

// Paths are string literals relative to the installed package lib directory.
Future<Directory> packageAssetDirectory(String path) async =>
    Directory.fromUri(await _packageAssetUri(path));

String readWorkspaceFile(String path) => File(path).readAsStringSync();

bool workspaceFileExists(String path) => File(path).existsSync();

void writeWorkspaceFile(String path, String content) =>
    File(path).writeAsStringSync(content);

Iterable<String> workspaceDartFiles(List<String> roots) sync* {
  for (final root in roots) {
    final directory = Directory(root);
    if (!directory.existsSync()) continue;
    for (final file in directory.listSync(recursive: true).whereType<File>()) {
      if (file.path.endsWith('.dart') && !file.path.endsWith('.g.dart')) {
        yield file.path.replaceAll(r'\', '/');
      }
    }
  }
}
