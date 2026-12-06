import '../bin/check_only_install.dart' as installer;

void main() {
  final manifest = Uri.file('/tmp/assets/manifest.json');
  final cases = {
    r'C:\workers\monty.exe': 'file:///C:/workers/monty.exe',
    'C:/workers/monty.exe': 'file:///C:/workers/monty.exe',
    r'\\server\share\monty.exe': 'file://server/share/monty.exe',
    'worker file': 'file:///tmp/assets/worker%20file',
    '/opt/worker': 'file:///opt/worker',
  };
  for (final entry in cases.entries) {
    final actual = installer.assetUri(manifest, {'path': entry.key});
    if (actual.toString() != entry.value) {
      throw StateError('${entry.key}: $actual != ${entry.value}');
    }
  }
  final windowsManifest = Uri.file(r'C:\assets\manifest.json', windows: true);
  final relative = installer.assetUri(windowsManifest, {
    'path': r'bin\monty.exe',
  });
  if (relative.toString() != 'file:///C:/assets/bin/monty.exe') {
    throw StateError('Windows relative path: $relative');
  }
  final uncManifest = Uri.parse('file://server/share/assets/manifest.json');
  for (final path in [r'bin\monty.exe', 'bin/monty.exe']) {
    final actual = installer.assetUri(uncManifest, {'path': path});
    if (actual.toString() != 'file://server/share/assets/bin/monty.exe') {
      throw StateError('UNC relative path: $actual');
    }
  }
  final url = installer.assetUri(manifest, {
    'url': 'https://example.com/worker',
  });
  if (url.scheme != 'https') throw StateError('URL scheme lost');
  print('PASS asset paths');
}
