import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../package_asset.dart';

const optionalInputs = {'pubspec.lock', 'lib/host_authoring.dart'};

String sourceHash(String source) =>
    sha256.convert(utf8.encode(source.replaceAll('\r\n', '\n'))).toString();

List<String> staleManifest(
  String manifest, {
  required List<String> owners,
  required String? Function(String) read,
  Set<String>? inputs,
  Set<String>? outputs,
}) {
  Object? saved;
  try {
    saved = jsonDecode(manifest);
  } on FormatException {
    return ['manifest JSON'];
  }
  if (saved is! Map<String, Object?> || saved['schema'] != 2) {
    return ['manifest schema'];
  }
  final stale = <String>[];
  final strict = inputs != null;
  if (strict &&
      (saved['declaredNames'] is! List ||
          (saved['declaredNames'] as List).any((name) => name is! String))) {
    stale.add('manifest declaredNames');
  }
  if (strict &&
      (saved['owners'] is! List ||
          (saved['owners'] as List).any(
            (path) => path is! String || !isValidPackageAssetPath(path),
          ))) {
    stale.add('manifest owners');
  }
  if (jsonEncode(owners) != jsonEncode(saved['owners'])) {
    stale.add('annotated library set');
  }
  for (final group in ['inputs', 'outputs']) {
    if (saved[group] case final Map<String, Object?> entries) {
      final expected = group == 'inputs' ? inputs : outputs;
      for (final path in {...entries.keys, ...?expected}.toList()..sort()) {
        if (!isValidPackageAssetPath(path)) {
          stale.add('manifest $group path $path');
          continue;
        }
        final value = entries[path];
        if (strict &&
            (value == null
                ? group != 'inputs' || !optionalInputs.contains(path)
                : value is! String ||
                      !RegExp(r'^[0-9a-f]{64}$').hasMatch(value))) {
          stale.add('manifest $group hash $path');
        }
        final source = read(path);
        if (!entries.containsKey(path)) {
          stale.add('$group $path');
          continue;
        }
        if (group == 'inputs' && value == null && source == null) {
          continue;
        }
        if (source == null || sourceHash(source) != value) {
          stale.add('$group $path');
        }
      }
    } else {
      stale.add('manifest $group');
    }
  }
  return stale;
}
