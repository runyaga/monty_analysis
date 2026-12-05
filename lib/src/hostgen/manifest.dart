import 'dart:convert';

import 'package:crypto/crypto.dart';

String sourceHash(String source) =>
    sha256.convert(utf8.encode(source.replaceAll('\r\n', '\n'))).toString();

List<String> staleManifest(
  String manifest, {
  required List<String> owners,
  required String? Function(String) read,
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
  if (jsonEncode(owners) != jsonEncode(saved['owners'])) {
    stale.add('annotated library set');
  }
  for (final group in ['inputs', 'outputs']) {
    if (saved[group] case final Map<String, Object?> entries) {
      for (final entry in entries.entries) {
        final source = read(entry.key);
        if (group == 'inputs' && entry.value == null && source == null) {
          continue;
        }
        if (source == null || sourceHash(source) != entry.value) {
          stale.add('$group ${entry.key}');
        }
      }
    } else {
      stale.add('manifest $group');
    }
  }
  return stale;
}
