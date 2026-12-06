import 'dart:io';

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
