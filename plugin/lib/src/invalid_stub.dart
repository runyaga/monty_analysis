// dart format width=120
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

import 'binding_collision.dart' show cascade;
import 'declaration_facts.dart';
import 'stub_lexer.dart';
import 'stub_grammar.dart';

class MontyInvalidStub extends AnalysisRule {
  MontyInvalidStub() : super(name: 'monty_invalid_stub', description: 'Check manual stub scanner refusals.');
  static const code = LintCode(
    'monty_invalid_stub',
    'Manual stub scanner refuses {0}.',
    severity: DiagnosticSeverity.WARNING,
  );
  @override
  LintCode get diagnosticCode => code;
  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
    final reported = <int>{};
    registry.addCompilationUnit(
      this,
      StubCheckoutVisitor(context, (text, bindings, module) {
        final refusal = StubGrammar(text.text, module).check();
        if (refusal == null) return;
        final span = text.span(refusal.offset);
        if (reported.add(span.offset)) reportAtOffset(span.offset, span.length, arguments: [refusal.reason]);
      }),
    );
  }
}

class StubCheckoutVisitor extends RecursiveAstVisitor<void> {
  StubCheckoutVisitor(this.context, this.onStub);
  final void Function(StubText, InstanceCreationExpression, String) onStub;
  late InstanceCreationExpression bindings;
  final RuleContext context;
  late DeclarationFacts facts;
  final constants = <Element, Expression>{};
  @override
  void visitCompilationUnit(CompilationUnit node) {
    if (context.currentUnit?.file.path.endsWith('.g.dart') ?? true) return;
    facts = DeclarationFacts(node);
    for (final declaration in node.declarations.whereType<TopLevelVariableDeclaration>()) {
      if (!declaration.variables.isConst) continue;
      for (final variable in declaration.variables.variables) {
        final element = variable.declaredFragment?.element;
        if (element != null && variable.initializer != null) constants[element] = variable.initializer!;
      }
    }
    super.visitCompilationUnit(node);
  }

  InstanceCreationExpression? creation(Expression? expression, String owner, [String? name]) {
    final node = facts.resolve(expression);
    return node is InstanceCreationExpression && !cascade(node) && runtimeApi(node.constructorName.element, owner, name)
        ? node
        : null;
  }

  Iterable<Expression> items(Expression? expression, [int depth = 0]) sync* {
    final node = facts.resolve(expression);
    if (node is! ListLiteral || depth > 32) return;
    for (final item in node.elements) {
      if (item is SpreadElement) {
        yield* items(item.expression, depth + 1);
      } else if (item is Expression) {
        yield item;
      }
    }
  }

  bool occupied(Expression? expression) {
    final bindings = creation(expression, 'HostBindings');
    if (bindings == null) return false;
    for (final item in items(facts.named(bindings.argumentList, 'functions'))) {
      final node = facts.resolve(item);
      if (node is MethodInvocation &&
          !cascade(node) &&
          (runtimeApi(node.methodName.element, 'HostSignature', 'bindSync') ||
              runtimeApi(node.methodName.element, 'HostSignature', 'bindAsync')) &&
          facts.positional(node.argumentList).length >= 2)
        return true;
    }
    for (final item in items(facts.named(bindings.argumentList, 'modules'))) {
      final node = creation(item, 'ExternalModule', 'declared');
      if (node != null && facts.positional(node.argumentList).isNotEmpty) return true;
    }
    for (final item in items(facts.named(bindings.argumentList, 'classes'))) {
      final wrapper = creation(item, 'ClassType');
      final args = wrapper == null ? <Expression>[] : facts.positional(wrapper.argumentList);
      if (args.isNotEmpty && creation(args.first, 'HostClass', 'declared') != null) return true;
    }
    if (entries(facts.named(bindings.argumentList, 'moduleFactories')).isNotEmpty) return true;
    return false;
  }

  void check(Expression? expression, [String module = '']) {
    var node = facts.resolve(expression);
    for (var depth = 0; node is SimpleIdentifier && depth < 32; depth++) {
      final element = node.element;
      final value = constants[element is PropertyAccessorElement ? element.variable : element];
      if (value == null) break;
      node = facts.resolve(value);
    }
    final text = StubText.decode(node);
    if (text == null) return;
    onStub(text, bindings, module);
  }

  Iterable<MapLiteralEntry> entries(Expression? expression) sync* {
    final node = facts.resolve(expression);
    if (node is! SetOrMapLiteral || !node.isMap) return;
    if (node != expression && !node.isConst) return;
    final seen = <String>{};
    for (final entry in node.elements.reversed) {
      if (entry is! MapLiteralEntry) return;
      final key = StubText.decode(facts.resolve(entry.key))?.text;
      if (key == null) return;
      if (seen.add(key)) yield entry;
    }
  }

  void modules(Expression? expression) {
    for (final entry in entries(expression)) {
      final path = StubText.decode(facts.resolve(entry.key))?.text;
      if (path == null) continue;
      final registration = creation(entry.value, 'ModuleRegistration', 'module');
      final args = registration == null ? <Expression>[] : facts.positional(registration.argumentList);
      final module = args.isEmpty ? null : creation(args.first, 'ExternalModule');
      if (module == null) continue;
      check(facts.named(module.argumentList, 'stubs'), path);
      final attrs = facts.positional(module.argumentList);
      if (attrs.isNotEmpty) nestedModules(attrs.first, path, 1);
    }
  }

  void nestedModules(Expression? expression, String parent, int depth) {
    if (depth > 32) return;
    for (final entry in entries(expression)) {
      final key = StubText.decode(facts.resolve(entry.key))?.text;
      if (key == null) continue;
      final path = '$parent.$key';
      final module = creation(entry.value, 'ExternalModule');
      if (module == null) continue;
      check(facts.named(module.argumentList, 'stubs'), path);
      final args = facts.positional(module.argumentList);
      if (args.isNotEmpty) nestedModules(args.first, path, depth + 1);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (!cascade(node) &&
        (runtimeApi(node.methodName.element, 'Monty') || runtimeApi(node.methodName.element, 'MontyInternal'))) {
      facts.bounded(() {
        var args = node.argumentList;
        final method = node.methodName.name;
        if (method == 'checkoutWith' || method == 'withSessionWith') {
          final values = facts.positional(args);
          final index = method == 'checkoutWith' ? 0 : 1;
          final config = values.length > index ? creation(values[index], 'SessionConfig') : null;
          if (config == null) return;
          args = config.argumentList;
        } else if (method != 'checkout' && method != 'withSession') {
          return;
        }
        final bound = creation(facts.named(args, 'hostBindings'), 'HostBindings');
        if (bound == null || !occupied(bound)) return;
        bindings = bound;
        check(facts.named(args, 'typeCheckStubs'));
        modules(facts.named(args, 'externalModules'));
      });
    }
    super.visitMethodInvocation(node);
  }
}
