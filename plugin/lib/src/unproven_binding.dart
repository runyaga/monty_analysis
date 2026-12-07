// dart format width=120
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';

import 'binding_collision.dart' show cascade;
import 'declaration_facts.dart';

class MontyUnprovenBinding extends MultiAnalysisRule {
  MontyUnprovenBinding() : super(name: 'monty_unproven_binding', description: 'Describe missing binding proofs.');
  static const code = LintCode(
    'monty_unproven_binding',
    "Unproven binding '{0}': {1}.",
    severity: DiagnosticSeverity.INFO,
  );
  static const raw = LintCode(
    'monty_raw_registration',
    "Unproven binding '{0}': raw ExternalFunction registration.",
    severity: DiagnosticSeverity.INFO,
  );
  @override
  List<LintCode> get diagnosticCodes => [code, raw];
  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
    registry.addCompilationUnit(this, _Advice(this, context));
  }
}

class _Advice extends RecursiveAstVisitor<void> {
  _Advice(this.rule, this.context);
  final MontyUnprovenBinding rule;
  final RuleContext context;
  late DeclarationFacts facts;
  final covered = <AstNode>{};
  final reported = <int>{};
  final fields = <String>{};
  @override
  void visitCompilationUnit(CompilationUnit node) {
    if (context.currentUnit?.file.path.endsWith('.g.dart') ?? true) return;
    facts = DeclarationFacts(node);
    super.visitCompilationUnit(node);
  }

  void boundary(AstNode span, String name, void Function() read) {
    fields.clear();
    facts.bounded(read);
    if (fields.isNotEmpty && reported.add(span.offset)) {
      rule.reportAtNode(span, diagnosticCode: MontyUnprovenBinding.code, arguments: [name, fields.join(', ')]);
    }
  }

  String? text(Expression? node) => facts.name(node, facts.unit).value;
  InstanceCreationExpression? creation(Expression? expression, String owner) {
    final node = facts.resolve(expression);
    return node is InstanceCreationExpression && !cascade(node) && runtimeApi(node.constructorName.element, owner)
        ? node
        : null;
  }

  void type(Expression? expression, String path, [int depth = 0]) {
    final node = facts.resolve(expression);
    if (node == null || depth > 32) return;
    final descriptor = facts.descriptor(node);
    if (descriptor?.kind == 'any') fields.add('$path (Any)');
    if (node is! MethodInvocation || cascade(node) || !runtimeApi(node.methodName.element, 'HostTypes')) return;
    final kind = node.methodName.name;
    final args = facts.positional(node.argumentList);
    if (kind == 'nominal') {
      fields.add('$path.codec');
      type(facts.named(node.argumentList, 'payload'), '$path.payload', depth + 1);
    } else if (kind == 'callable' && args.length == 1) {
      final shape = creation(args.single, 'HostCallableShape');
      if (shape != null) shapeFields(shape, '$path.callable.');
    } else if (kind == 'map' && args.length == 2) {
      if (!injective(args.first)) fields.add('$path.keys (distinctness)');
      type(args.first, '$path.keys', depth + 1);
      type(args.last, '$path.values', depth + 1);
    } else if ({'tuple', 'union'}.contains(kind) && args.length == 1) {
      final list = facts.resolve(args.single);
      if (list is ListLiteral) {
        for (final (index, child) in list.elements.indexed) {
          if (child is Expression) type(child, '$path[$index]', depth + 1);
        }
      }
    } else if (args.isNotEmpty && {'list', 'set', 'nullable', 'omittable', 'literal'}.contains(kind)) {
      if (kind == 'set' && !injective(args.first)) fields.add('$path.items (distinctness)');
      type(args.first, kind == 'list' || kind == 'set' ? '$path.items' : path, depth + 1);
    }
  }

  bool injective(Expression expression) {
    bool excludesNone(TypeFacts type) => type.kind != 'none' && type.children.every(excludesNone);
    bool proven(TypeFacts type) =>
        {'intValue', 'bigInt', 'boolean', 'string', 'none'}.contains(type.kind) ||
        (type.kind == 'literal' && type.children.every(proven)) ||
        (type.kind == 'nullable' && type.children.every(proven) && type.children.every(excludesNone));
    final descriptor = facts.descriptor(expression);
    return descriptor != null && proven(descriptor);
  }

  void parameter(Expression expression, [String prefix = '']) {
    final node = creation(expression, 'HostParameter');
    if (node == null) return;
    covered.add(node);
    final args = facts.positional(node.argumentList);
    if (args.length != 2) return;
    final path = '$prefix${text(args.first) ?? '<parameter>'}';
    type(args[1], path);
    final marker = creation(facts.named(node.argumentList, 'defaultValue'), 'HostDefault');
    if (marker?.constructorName.element?.name == 'recipe') fields.add('$path.default');
  }

  void signature(Expression? expression, [int depth = 0]) {
    final node = facts.resolve(expression);
    if (node is! MethodInvocation || cascade(node) || depth > 32) return;
    final element = node.methodName.element;
    if (!runtimeApi(element, 'HostSignature') && !runtimeApi(element, 'HostParameters')) return;
    final args = facts.positional(node.argumentList);
    if (element?.name == 'returns' && args.length == 1) type(args.first, 'result');
    if ({'parameter', 'and'}.contains(element?.name) && args.length == 1) parameter(args.first);
    if ({'varArgs', 'varKeywords'}.contains(element?.name) && args.length == 2) {
      type(args[1], text(args.first) ?? '<parameter>');
    }
    if (element?.name == 'withOverloads' && args.length == 1) {
      for (final item in items(args.single)) {
        final shape = creation(item, 'HostCallableShape');
        if (shape != null) shapeFields(shape);
      }
    }
    signature(node.target, depth + 1);
  }

  Iterable<Expression> items(Expression? expression, [int depth = 0]) sync* {
    final node = facts.resolve(expression);
    if (node is! ListLiteral || depth > 32) return;
    for (final item in node.elements) {
      if (item is Expression) yield item;
      if (item is SpreadElement) yield* items(item.expression, depth + 1);
    }
  }

  void shapeFields(InstanceCreationExpression node, [String prefix = '']) {
    covered.add(node);
    type(facts.named(node.argumentList, 'result'), '${prefix}result');
    for (final item in items(facts.named(node.argumentList, 'parameters'))) {
      parameter(item, prefix);
    }
    for (final item in items(facts.named(node.argumentList, 'overloads'))) {
      final shape = creation(item, 'HostCallableShape');
      if (shape != null && !covered.contains(shape)) shapeFields(shape, prefix);
    }
  }

  // List members are known when each element is an expression or a spread of a constant list with known members.
  bool knownMembers(ListLiteral list, [int depth = 0]) => list.elements.every((e) {
    if (e is Expression) return true;
    if (e is! SpreadElement || e.isNullAware || depth > 8) return false;
    final inner = facts.resolve(e.expression);
    return inner is ListLiteral && inner.isConst && knownMembers(inner, depth + 1);
  });

  void registrations(InstanceCreationExpression node) {
    for (final field in ['functions', 'modules', 'classes', 'receivers', 'moduleFactories']) {
      final input = facts.named(node.argumentList, field);
      if (input == null) continue;
      final value = facts.resolve(input);
      if (field == 'moduleFactories' && value is SetOrMapLiteral && value.isMap && value.elements.isEmpty) continue;
      if (field == 'moduleFactories' || value is! ListLiteral || !knownMembers(value)) {
        fields.add('$field (dynamic registration)');
      }
      for (final item in items(input)) {
        final raw = creation(item, 'ExternalFunction');
        if (raw != null && reported.add(item.offset)) {
          final args = facts.positional(raw.argumentList);
          rule.reportAtNode(
            item,
            diagnosticCode: MontyUnprovenBinding.raw,
            arguments: [args.isEmpty ? '<dynamic>' : text(args.first) ?? '<dynamic>'],
          );
        } else if (raw == null) {
          final value = facts.resolve(item);
          final known = field == 'functions'
              ? value is MethodInvocation &&
                    (runtimeApi(value.methodName.element, 'HostSignature', 'bindSync') ||
                        runtimeApi(value.methodName.element, 'HostSignature', 'bindAsync'))
              : creation(
                      item,
                      {'modules': 'ExternalModule', 'classes': 'ClassType', 'receivers': 'ClassInstance'}[field] ?? '',
                    ) !=
                    null;
          if (!known) fields.add('$field (dynamic registration)');
        }
      }
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (!cascade(node) && !covered.contains(node)) {
      if (runtimeApi(node.constructorName.element, 'HostCallableShape')) {
        boundary(node, '<shape>', () => shapeFields(node));
      } else if (runtimeApi(node.constructorName.element, 'HostParameter')) {
        boundary(node, '<parameter>', () => parameter(node));
      } else if (runtimeApi(node.constructorName.element, 'HostBindings') ||
          runtimeApi(node.constructorName.element, 'ExternalModule', 'declared')) {
        boundary(node, '<bindings>', () => registrations(node));
      }
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (!cascade(node) &&
        runtimeApi(node.methodName.element, 'HostSignature') &&
        {
          'bindSync',
          'bindAsync',
          'bindMethod',
          'bindClassMethod',
          'bindStaticMethod',
          'bindConstructor',
        }.contains(node.methodName.name)) {
      final args = facts.positional(node.argumentList);
      boundary(node, args.isEmpty ? '<dynamic>' : facts.bounded(() => text(args.first)) ?? '<dynamic>', () {
        signature(node.target);
        if (args.lastOrNull?.staticType is DynamicType) fields.add('callback (dynamic)');
        if (!{'bindSync', 'bindAsync'}.contains(node.methodName.name) && args.length > 1) type(args[1], 'receiver');
      });
    }
    if (!cascade(node) &&
        runtimeApi(node.methodName.element, 'Monty') &&
        {'checkout', 'withSession'}.contains(node.methodName.name)) {
      final bound = facts.named(node.argumentList, 'hostBindings');
      if (bound != null && bound is! NullLiteral && facts.bounded(() => creation(bound, 'HostBindings')) == null) {
        boundary(bound, '<bindings>', () => fields.add('hostBindings (dynamic registration)'));
      }
    }
    super.visitMethodInvocation(node);
  }
}
