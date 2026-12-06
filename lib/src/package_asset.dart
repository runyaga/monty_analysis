import 'dart:io';
import 'dart:isolate';

Future<Uri> _packageAssetUri(String path) async {
  final root = await Isolate.resolvePackageUri(
    Uri.parse('package:monty_analysis/'),
  );
  if (root == null) throw StateError('Missing installed monty_analysis assets');
  return root.resolve(path);
}

// Asset values expose contents without filesystem handles.
final class PackageAsset {
  PackageAsset._(this._contents);
  final String _contents;

  String readAsStringSync() => _contents;
}

// Paths are string literals relative to the installed package lib directory.
Future<PackageAsset> packageAssetFile(String path) async => PackageAsset._(
  await File.fromUri(await _packageAssetUri(path)).readAsString(),
);
