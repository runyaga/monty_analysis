// dart format width=120
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import 'declaration_facts.dart';

class MontyInvalidDeclaration extends AnalysisRule {
  MontyInvalidDeclaration()
    : super(name: 'monty_invalid_declaration', description: 'Check proven manual declarations.');
  static const code = LintCode(
    'monty_invalid_declaration',
    'Invalid manual declaration: {0}.',
    severity: DiagnosticSeverity.WARNING,
  );
  @override
  LintCode get diagnosticCode => code;
  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
    registry.addCompilationUnit(this, _Declarations(this, context));
  }
}

class _Declarations extends RecursiveAstVisitor<void> {
  _Declarations(this.rule, this.context);
  final RuleContext context;
  final MontyInvalidDeclaration rule;
  late DeclarationFacts facts;
  final reported = <(int, String)>{};
  void report(DeclarationIssue issue) {
    if (reported.add((issue.span.offset, issue.category))) rule.reportAtNode(issue.span, arguments: [issue.category]);
  }

  @override
  void visitCompilationUnit(CompilationUnit node) {
    if (context.currentUnit?.file.path.endsWith('.g.dart') ?? true) return;
    facts = DeclarationFacts(node);
    super.visitCompilationUnit(node);
  }

  void checkParameters(Expression expression) {
    final parameters = facts.bounded(() => facts.parameters(expression));
    for (final issue in structuralIssues(parameters)) report(issue);
    for (final parameter in parameters) {
      if (parameter.span is! Expression) continue;
      final issue = facts.bounded(() => facts.defaultIssue(parameter.span as Expression, context.typeSystem));
      if (issue != null) report(issue);
    }
  }

  void checkHints(InstanceCreationExpression node) {
    final declarations = <({String name, List<TypeFacts> types})>[];
    final complete = facts.bounded(() {
      for (final argument in node.argumentList.arguments) {
        if (argument is! NamedArgument) return false;
        if (argument.name.lexeme != 'functions') return false;
      }
      final list = facts.resolve(facts.named(node.argumentList, 'functions'));
      if (list is! ListLiteral) return false;
      for (final item in list.elements) {
        if (item is! Expression) return false;
        final bind = facts.resolve(item);
        if (bind is! MethodInvocation ||
            bind.isCascaded ||
            !(runtimeApi(bind.methodName.element, 'HostSignature', 'bindSync') ||
                runtimeApi(bind.methodName.element, 'HostSignature', 'bindAsync')))
          return false;
        final args = facts.positional(bind.argumentList);
        if (args.isEmpty) return false;
        final name = facts.name(args.first, bind);
        final signature = facts.resolve(bind.target);
        if (name.state != FactState.known ||
            signature is! MethodInvocation ||
            signature.isCascaded ||
            signature.methodName.element?.name != 'returns')
          return false;
        final result = facts.positional(signature.argumentList);
        if (result.length != 1) return false;
        final types = <TypeFacts>[];
        final resultType = facts.descriptor(result.single);
        if (resultType == null) return false;
        types.add(resultType);
        for (final field in facts.parameters(signature.target)) {
          final parameter = facts.resolve(field.span is Expression ? field.span as Expression : null);
          if (field.state != FactState.known || parameter is! InstanceCreationExpression) return false;
          final inputs = facts.positional(parameter.argumentList);
          if (inputs.length != 2) return false;
          final type = facts.descriptor(inputs[1]);
          if (type == null) return false;
          types.add(type);
        }
        declarations.add((name: name.value!, types: types));
      }
      return true;
    });
    if (!complete) return;
    final names = declarations.map((d) => d.name).toSet();
    bool shadowed(TypeFacts type) =>
        names.contains(type.root) || (type.kind != 'literal' && type.children.any(shadowed));
    for (final declaration in declarations) {
      for (final type in declaration.types) {
        if (shadowed(type)) report((span: type.span, category: 'annotation shadowing'));
      }
    }
  }

  // Cascade sections and cascade targets abstain. Their arguments are still visited.
  bool inCascade(AstNode node) {
    final parent = node.parent;
    return (node is MethodInvocation && node.isCascaded) || (parent is CascadeExpression && parent.target == node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (inCascade(node)) return super.visitInstanceCreationExpression(node);
    if (runtimeApi(node.constructorName.element, 'HostBindings')) checkHints(node);
    if (runtimeApi(node.constructorName.element, 'HostCallableShape')) {
      final list = facts.named(node.argumentList, 'parameters');
      if (list != null) {
        checkParameters(list);
      }
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (inCascade(node)) return super.visitMethodInvocation(node);
    final element = node.methodName.element;
    if (runtimeApi(element, 'HostSignature') || runtimeApi(element, 'HostParameters')) {
      if ({'bindSync', 'bindAsync', 'bindMethod', 'bindClassMethod', 'bindStaticMethod'}.contains(element?.name)) {
        final args = facts.positional(node.argumentList);
        if (args.isNotEmpty) {
          final name = facts.bounded(() => facts.name(args.first, node));
          if (name.state == FactState.invalid) report((span: name.span, category: 'callable name'));
        }
      } else {
        checkParameters(node);
      }
    }
    super.visitMethodInvocation(node);
  }
}
