import 'dart:io';
import 'dart:isolate';

Future<Uri> _packageAssetUri(String path) async {
  if (!isValidPackageAssetPath(path)) {
    throw ArgumentError.value(path, 'path', 'Invalid package asset path');
  }
  final root = await Isolate.resolvePackageUri(
    Uri.parse('package:monty_analysis/'),
  );
  if (root == null) throw StateError('Missing installed monty_analysis assets');
  return root.resolve('../').resolve(path);
}

// Asset paths match literal file names relative to the package root.
bool isValidPackageAssetPath(String path) {
  if (path.contains('%') || path.contains(r'\')) return false;
  if (path
      .split('/')
      .any((segment) => segment.isEmpty || segment == '.' || segment == '..')) {
    return false;
  }
  final uri = Uri.tryParse(path);
  return uri != null &&
      !uri.hasScheme &&
      !uri.hasAuthority &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.toString() == path;
}

// Asset values expose contents without filesystem handles.
final class PackageAsset {
  PackageAsset._(this._contents);
  final String Function() _contents;

  String readAsStringSync() => _contents();
}

// Paths are string literals relative to the installed package root.
Future<PackageAsset> packageAssetFile(String path) async =>
    PackageAsset._(File.fromUri(await _packageAssetUri(path)).readAsStringSync);
