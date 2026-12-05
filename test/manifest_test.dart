import 'dart:convert';

import 'package:monty_analysis/src/hostgen/manifest.dart';
import 'package:test/test.dart';

void main() {
  test('fresh hashes allow normalized line endings', () {
    final manifest = jsonEncode({
      'schema': 2,
      'owners': ['lib/host.dart'],
      'inputs': {'lib/host.dart': sourceHash('source\n')},
      'outputs': {'lib/host.g.dart': sourceHash('generated\n')},
    });
    expect(
      staleManifest(
        manifest,
        owners: ['lib/host.dart'],
        read: (path) =>
            path.endsWith('.g.dart') ? 'generated\r\n' : 'source\r\n',
      ),
      isEmpty,
    );
  });

  test('changed owners, inputs and missing outputs invalidate bindings', () {
    final manifest = jsonEncode({
      'schema': 2,
      'owners': ['lib/old.dart'],
      'inputs': {'lib/host.dart': sourceHash('before')},
      'outputs': {'lib/host.g.dart': sourceHash('generated')},
    });
    expect(
      staleManifest(
        manifest,
        owners: ['lib/host.dart'],
        read: (path) => path.endsWith('.g.dart') ? null : 'after',
      ),
      [
        'annotated library set',
        'inputs lib/host.dart',
        'outputs lib/host.g.dart',
      ],
    );
  });

  test('unknown schemas and absent hash groups require regeneration', () {
    expect(staleManifest('{"schema":1}', owners: [], read: (_) => null), [
      'manifest schema',
    ]);
    expect(
      staleManifest('{"schema":2,"owners":[]}', owners: [], read: (_) => null),
      ['manifest inputs', 'manifest outputs'],
    );
  });
}
