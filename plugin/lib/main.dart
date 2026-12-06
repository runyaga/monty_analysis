import 'dart:convert';

import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import 'package:monty_analysis/src/hostgen/freshness.dart';

import 'src/binding_collision.dart';
import 'src/invalid_declaration.dart';
import 'src/invalid_stub.dart';
import 'src/regenerate_fix.dart';

final plugin = MontyPlugin();

class MontyPlugin extends Plugin {
  @override
  String get name => 'monty_analysis';

  @override
  Future<void> register(PluginRegistry registry) async {
    final assets = await installedToolAssets();
    registry.registerWarningRule(MontyBindings(assets));
    registry.registerWarningRule(MontyInvalidDeclaration());
    registry.registerWarningRule(MontyBindingCollision());
    registry.registerWarningRule(MontyInvalidStub());
    registry.registerFixForRule(MontyBindings.stale, RegenerateBindings.new);
  }
}

class MontyBindings extends MultiAnalysisRule {
  MontyBindings(this.assets)
    : super(
        name: 'monty_bindings',
        description: 'Check generated host bindings.',
      );
  final Map<String, String Function()> assets;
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
      return rule.assets[name]?.call();
    } else {
      resolvedPath = paths.join(root, name);
    }
    final file = unit.file.provider.getFile(resolvedPath);
    return file.exists ? file.readAsStringSync() : null;
  }

  FreshnessInventory get inventory => FreshnessInventory(
    context.currentUnit!.file.provider,
    context.package!.root.path,
    rule.assets,
  );

  void check(AstNode node) {
    if (context.currentUnit == null || context.package == null) return;
    final stale = inventory.stale();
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
    final libraries = inventory.diagnosticLibraries;
    if ((libraries.isNotEmpty &&
            !libraries.any((path) => read(path) != null) &&
            read('hostgen.manifest.json') != null) ||
        libraries.any(
          (library) =>
              paths.normalize(paths.join(root, library)) == unit.file.path,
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
      if (manifest == null || inventory.stale().isNotEmpty) return;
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
