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
    : super(name: 'monty_invalid_declaration', description: 'Check proven manual declaration structure.');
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

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (runtimeApi(node.constructorName.element, 'HostCallableShape')) {
      final list = facts.named(node.argumentList, 'parameters');
      if (list != null) {
        for (final issue in facts.bounded(() => structuralIssues(facts.parameters(list)))) report(issue);
      }
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final element = node.methodName.element;
    if (runtimeApi(element, 'HostSignature') || runtimeApi(element, 'HostParameters')) {
      if ({'bindSync', 'bindMethod', 'bindClassMethod', 'bindStaticMethod'}.contains(element?.name)) {
        final args = facts.positional(node.argumentList);
        if (args.isNotEmpty) {
          final name = facts.bounded(() => facts.name(args.first, node));
          if (name.state == FactState.invalid) report((span: name.span, category: 'callable name'));
        }
      } else {
        for (final issue in facts.bounded(() => structuralIssues(facts.parameters(node)))) report(issue);
      }
    }
    super.visitMethodInvocation(node);
  }
}
