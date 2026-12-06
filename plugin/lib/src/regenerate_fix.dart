import 'package:analysis_server_plugin/edit/dart/correction_producer.dart';
import 'package:analyzer/source/source_range.dart';
import 'package:analyzer_plugin/protocol/protocol_common.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_builder_core.dart';
import 'package:analyzer_plugin/utilities/fixes/fixes.dart';
import 'package:monty_analysis/src/hostgen/freshness.dart';

import 'regenerate.dart';

final class RegenerateBindings extends ResolvedCorrectionProducer {
  RegenerateBindings({required super.context, this.runner})
    : _log = context.dartFixContext?.instrumentationService.logInfo;

  final HostgenRunner? runner;
  final void Function(String)? _log;

  @override
  CorrectionApplicability get applicability =>
      CorrectionApplicability.singleLocation;

  @override
  FixKind get fixKind => const FixKind(
    'monty.fix.regenerateBindings',
    50,
    'Regenerate Monty bindings',
  );

  @override
  Future<void> compute(ChangeBuilder builder) async {
    final originalEdits = Set<SourceEdit>.identity()
      ..addAll(builder.sourceChange.edits.expand((edit) => edit.edits));
    try {
      await _compute(builder);
    } on RegenerationFailure catch (error) {
      for (final edit in builder.sourceChange.edits) {
        edit.edits.removeWhere((edit) => !originalEdits.contains(edit));
      }
      _log?.call(error.message);
    }
  }

  Future<void> _compute(ChangeBuilder builder) async {
    var folder = resourceProvider.getFile(file).parent;
    while (!folder.getFile('pubspec.yaml').exists) {
      final parent = folder.parent;
      if (parent.path == folder.path) return;
      folder = parent;
    }
    final regeneration = Regeneration(
      folder.path,
      resourceProvider,
      await installedToolAssets(),
      runner: runner,
    );
    final replacements = await regeneration.compute();
    if (replacements.isEmpty) return;
    regeneration.validate();
    for (final replacement in replacements) {
      await builder.addGenericFileEdit(
        regeneration.absolute(replacement.path),
        (edit) => edit.addSimpleReplacement(
          SourceRange(0, replacement.before?.length ?? 0),
          replacement.after,
        ),
      );
    }
    for (final entry in regeneration.inputStamps.entries) {
      final path = regeneration.absolute(entry.key);
      if (replacements.any((replacement) => replacement.path == entry.key)) {
        continue;
      }
      await builder.addGenericFileEdit(
        path,
        (edit) => edit.addSimpleInsertion(0, ''),
      );
      builder.sourceChange.edits
              .firstWhere((edit) => edit.file == path)
              .fileStamp =
          entry.value;
    }
    regeneration.validate();
  }
}
