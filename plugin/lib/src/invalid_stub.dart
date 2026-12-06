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

class MontyInvalidStub extends AnalysisRule {
  MontyInvalidStub() : super(name: 'monty_invalid_stub', description: 'Check manual stub lexical refusals.');
  static const code = LintCode(
    'monty_invalid_stub',
    'Manual stub scanner refuses {0}.',
    severity: DiagnosticSeverity.WARNING,
  );
  @override
  LintCode get diagnosticCode => code;
  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
    registry.addCompilationUnit(this, _Stubs(this, context));
  }
}

class _Stubs extends RecursiveAstVisitor<void> {
  _Stubs(this.rule, this.context);
  final MontyInvalidStub rule;
  final RuleContext context;
  late DeclarationFacts facts;
  final constants = <Element, Expression>{};
  final reported = <int>{};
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
          runtimeApi(node.methodName.element, 'HostSignature', 'bindSync') &&
          facts.positional(node.argumentList).length >= 2)
        return true;
    }
    for (final item in items(facts.named(bindings.argumentList, 'modules'))) {
      final node = creation(item, 'ExternalModule', 'declared');
      if (node != null && facts.positional(node.argumentList).isNotEmpty) return true;
    }
    for (final field in ['classes', 'receivers']) {
      for (final item in items(facts.named(bindings.argumentList, field))) {
        var view = facts.resolve(item);
        if (field == 'receivers') {
          final receiver = creation(view, 'ClassInstance');
          view = receiver == null ? null : facts.resolve(facts.named(receiver.argumentList, 'classType'));
        }
        final wrapper = creation(view, 'ClassType');
        final args = wrapper == null ? <Expression>[] : facts.positional(wrapper.argumentList);
        if (args.isNotEmpty && creation(args.first, 'HostClass', 'declared') != null) return true;
      }
    }
    return false;
  }

  void check(Expression? expression) {
    var node = facts.resolve(expression);
    for (var depth = 0; node is SimpleIdentifier && depth < 32; depth++) {
      final element = node.element;
      final value = constants[element is PropertyAccessorElement ? element.variable : element];
      if (value == null) break;
      node = facts.resolve(value);
    }
    final text = StubText.decode(node);
    if (text == null) return;
    final refusal = StubLexer(text.text).check();
    if (refusal == null) return;
    final span = text.span(refusal.offset);
    if (reported.add(span.offset)) rule.reportAtOffset(span.offset, span.length, arguments: [refusal.reason]);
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
      final registration = creation(entry.value, 'ModuleRegistration', 'module');
      final args = registration == null ? <Expression>[] : facts.positional(registration.argumentList);
      final module = args.isEmpty ? null : creation(args.first, 'ExternalModule');
      if (module == null) continue;
      check(facts.named(module.argumentList, 'stubs'));
      final attrs = facts.positional(module.argumentList);
      if (attrs.isNotEmpty) nestedModules(attrs.first, 1);
    }
  }

  void nestedModules(Expression? expression, int depth) {
    if (depth > 32) return;
    for (final entry in entries(expression)) {
      final module = creation(entry.value, 'ExternalModule');
      if (module == null) continue;
      check(facts.named(module.argumentList, 'stubs'));
      final args = facts.positional(module.argumentList);
      if (args.isNotEmpty) nestedModules(args.first, depth + 1);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (!cascade(node) && runtimeApi(node.methodName.element, 'Monty')) {
      facts.bounded(() {
        final args = node.argumentList;
        final method = node.methodName.name;
        if (method != 'checkout' && method != 'withSession') return;
        if (!occupied(facts.named(args, 'hostBindings'))) return;
        check(facts.named(args, 'typeCheckStubs'));
        modules(facts.named(args, 'externalModules'));
      });
    }
    super.visitMethodInvocation(node);
  }
}
