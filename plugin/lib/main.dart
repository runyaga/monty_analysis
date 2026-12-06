import 'dart:convert';
import 'dart:isolate';
import 'dart:io' as io;

import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/file_system/file_system.dart';
import 'package:yaml/yaml.dart';

import 'package:monty_analysis/src/hostgen/manifest.dart';

final plugin = MontyPlugin();

class MontyPlugin extends Plugin {
  @override
  String get name => 'monty_analysis';

  @override
  Future<void> register(PluginRegistry registry) async {
    final assets = <String, Uri>{
      '@monty_analysis/emit.py': (await Isolate.resolvePackageUri(
        Uri.parse('package:monty_analysis/src/hostgen/emit.py'),
      ))!,
      '@monty_analysis/hostgen.dart': (await Isolate.resolvePackageUri(
        Uri.parse('package:monty_analysis/src/hostgen/hostgen.dart'),
      ))!,
      '@monty_analysis/manifest.dart': (await Isolate.resolvePackageUri(
        Uri.parse('package:monty_analysis/src/hostgen/manifest.dart'),
      ))!,
      '@monty_analysis/pubspec.yaml': (await Isolate.resolvePackageUri(
        Uri.parse('package:monty_analysis/src/hostgen/emit.py'),
      ))!.resolve('../../../pubspec.yaml'),
      '@monty_analysis/bin/hostgen.dart': (await Isolate.resolvePackageUri(
        Uri.parse('package:monty_analysis/src/hostgen/emit.py'),
      ))!.resolve('../../../bin/hostgen.dart'),
    };
    registry.registerWarningRule(MontyBindings(assets));
  }
}

class MontyBindings extends MultiAnalysisRule {
  MontyBindings(this.assets)
    : super(
        name: 'monty_bindings',
        description: 'Check generated host bindings.',
      );
  final Map<String, Uri> assets;
  static const stale = LintCode(
    'monty_stale_binding',
    'Generated bindings are stale: {0}. Run dart run monty_analysis:hostgen.',
    severity: DiagnosticSeverity.WARNING,
  );
  static const raw = LintCode(
    'monty_raw_registration',
    "Declared name '{0}' uses raw ExternalFunction registration.",
    severity: DiagnosticSeverity.WARNING,
  );
  @override
  List<LintCode> get diagnosticCodes => [stale, raw];
  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final visitor = _Bindings(this, context);
    registry.addCompilationUnit(this, visitor);
    registry.addTopLevelVariableDeclaration(this, visitor);
    registry.addClassDeclaration(this, visitor);
    registry.addInstanceCreationExpression(this, visitor);
  }
}

class _Bindings extends SimpleAstVisitor<void> {
  _Bindings(this.rule, this.context);
  final MontyBindings rule;
  final RuleContext context;

  String? read(String name) {
    final unit = context.currentUnit;
    final root = context.package?.root.path;
    if (unit == null || root == null) return null;
    final paths = unit.file.provider.pathContext;
    final String resolvedPath;
    if (name.startsWith('@monty_analysis/')) {
      final asset = rule.assets[name];
      if (asset == null) return null;
      resolvedPath = io.File.fromUri(asset).path;
    } else {
      resolvedPath = paths.join(root, name);
    }
    final file = unit.file.provider.getFile(resolvedPath);
    return file.exists ? file.readAsStringSync() : null;
  }

  List<String> owners() {
    final unit = context.currentUnit;
    final root = context.package?.root.path;
    if (unit == null || root == null) return [];
    final provider = unit.file.provider;
    final paths = provider.pathContext;
    final found = <String>[];
    void walk(Folder folder) {
      if (!folder.exists) return;
      for (final child in folder.getChildren()) {
        switch (child) {
          case Folder():
            walk(child);
          case File():
            if (child.path.endsWith('.dart') &&
                !child.path.endsWith('.g.dart') &&
                child.readAsStringSync().contains('@PythonStubs')) {
              found.add(
                paths.relative(child.path, from: root).replaceAll(r'\', '/'),
              );
            }
        }
      }
    }

    for (final directory in ['bin', 'lib']) {
      walk(provider.getFolder(paths.join(root, directory)));
    }
    return found..sort();
  }

  void check(AstNode node) {
    final manifest = read('hostgen.manifest.json');
    final stale = manifest == null
        ? ['missing manifest']
        : staleManifest(manifest, owners: owners(), read: read);
    if (stale.isNotEmpty) {
      rule.reportAtNode(
        node,
        diagnosticCode: MontyBindings.stale,
        arguments: [stale.join(', ')],
      );
    }
  }

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final root = context.package?.root.path;
    final unit = context.currentUnit;
    if (root == null || unit == null) return;
    if (node.declarations.any(
      (declaration) => declaration.metadata.any(
        (annotation) => annotation.name.toSource().startsWith('PythonStubs'),
      ),
    )) {
      return;
    }
    final paths = unit.file.provider.pathContext;
    final libraries = <String>{};
    final manifest = read('hostgen.manifest.json');
    if (manifest != null) {
      try {
        final saved = jsonDecode(manifest);
        if (saved case {'outputs': final Map<String, Object?> outputs}) {
          for (final path in outputs.keys) {
            if (path.endsWith('.g.dart')) {
              libraries.add(path.replaceFirst(RegExp(r'\.g\.dart$'), '.dart'));
            }
          }
        }
      } on FormatException {
        // Configured libraries still receive invalid manifest diagnostics.
      }
    }
    final source = read('pubspec.yaml');
    Object? config;
    if (source != null) {
      try {
        config = loadYaml(source);
      } on YamlException {
        // Saved libraries still receive pubspec freshness diagnostics.
      }
    }
    if (config is YamlMap) {
      final monty = config['dart_monty'];
      if (monty is YamlMap) {
        final modules = monty['hostgen'];
        if (modules is YamlMap) {
          for (final options in modules.values) {
            if (options is YamlMap && options['library'] is String) {
              libraries.add(options['library'] as String);
            }
          }
        }
      }
    }
    if (libraries.any(
      (library) => paths.normalize(paths.join(root, library)) == unit.file.path,
    )) {
      check(node.declarations.firstOrNull ?? node);
    }
  }

  void declaration(AnnotatedNode node) {
    if (!node.metadata.any(
      (a) => a.name.toSource().startsWith('PythonStubs'),
    )) {
      return;
    }
    check(node.metadata.first);
  }

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) =>
      declaration(node);
  @override
  void visitClassDeclaration(ClassDeclaration node) => declaration(node);
  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (context.currentUnit?.file.path.endsWith('.g.dart') ?? false) return;
    final constructor = node.constructorName.element;
    if (constructor?.enclosingElement.name != 'ExternalFunction' ||
        !(constructor?.library.uri.toString().startsWith(
              'package:dart_monty/',
            ) ??
            false))
      return;
    if (node.argumentList.arguments.firstOrNull?.argumentExpression
            .computeConstantValue()
            ?.value
            ?.toStringValue()
        case final value?) {
      final manifest = read('hostgen.manifest.json');
      if (manifest == null) return;
      Object? saved;
      try {
        saved = jsonDecode(manifest);
      } on FormatException {
        return;
      }
      if (saved case {'declaredNames': final List<Object?> names}) {
        if (names.contains(value)) {
          rule.reportAtNode(
            node.argumentList.arguments.first,
            diagnosticCode: MontyBindings.raw,
            arguments: [value],
          );
        }
      }
    }
  }
}
