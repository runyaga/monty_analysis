// dart format width=120
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/source/file_source.dart';

import 'declaration_facts.dart';
import 'invalid_stub.dart' show StubCheckoutVisitor;
import 'stub_grammar.dart';
import 'stub_lexer.dart';

class MontyBindingCollision extends AnalysisRule {
  MontyBindingCollision() : super(name: 'monty_binding_collision', description: 'Check known binding namespaces.');
  static const code = LintCode(
    'monty_binding_collision',
    'Duplicate host declaration: {0}.',
    severity: DiagnosticSeverity.WARNING,
  );
  @override
  LintCode get diagnosticCode => code;
  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
    registry.addCompilationUnit(this, _Bindings(this, context));
  }
}

class _Bindings extends RecursiveAstVisitor<void> {
  _Bindings(this.rule, this.context);
  final MontyBindingCollision rule;
  final RuleContext context;
  late DeclarationFacts facts;
  final reported = <(int, int, String)>{};
  @override
  void visitCompilationUnit(CompilationUnit node) {
    if (context.currentUnit?.file.path.endsWith('.g.dart') ?? true) return;
    facts = DeclarationFacts(node);
    node.accept(
      StubCheckoutVisitor(context, (text, bindings, module) {
        final grammar = StubGrammar(text.text, module);
        if (grammar.check() != null) return;
        facts.bounded(() {
          final namespace = _Namespace(this)..bindings(bindings);
          for (final symbol in grammar.symbols) {
            final declaration = namespace.symbols[symbol.path];
            if (declaration == null) continue;
            final start = text.span(symbol.offset);
            final end = text.span(symbol.offset + symbol.length - 1);
            collisionSpan(symbol.path, nodeSpan(declaration), (
              offset: start.offset,
              length: end.offset + end.length - start.offset,
            ));
            break;
          }
        });
      }),
    );
    super.visitCompilationUnit(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (runtimeApi(node.constructorName.element, 'HostBindings') && !cascade(node)) {
      facts.bounded(() => _Namespace(this).bindings(node));
    }
    super.visitInstanceCreationExpression(node);
  }

  void collision(String path, AstNode first, AstNode second) {
    collisionSpan(path, nodeSpan(first), nodeSpan(second));
  }

  DartSpan nodeSpan(AstNode node) => (offset: node.offset, length: node.length);
  void collisionSpan(String path, DartSpan first, DartSpan second) {
    final spans = [first, second]..sort((a, b) => a.offset.compareTo(b.offset));
    if (!reported.add((spans[0].offset, spans[1].offset, path))) return;
    rule.reportAtOffset(
      spans[1].offset,
      spans[1].length,
      arguments: [path],
      contextMessages: [
        Diagnostic.forValues(
          source: FileSource(context.currentUnit!.file),
          offset: spans[0].offset,
          length: spans[0].length,
          diagnosticCode: MontyBindingCollision.code,
          message: 'First declaration of $path.',
        ).problemMessage,
      ],
    );
  }
}

bool cascade(AstNode node) =>
    (node is MethodInvocation && node.isCascaded) ||
    (node.parent is CascadeExpression && (node.parent! as CascadeExpression).target == node);
typedef _View = ({Expression object, InstanceCreationExpression declaration, String name, String? path, Object? id});

class _Namespace {
  _Namespace(this.visitor);
  final _Bindings visitor;
  DeclarationFacts get facts => visitor.facts;
  final symbols = <String, AstNode>{};
  final identities = <Object, ({Expression object, AstNode span})>{};
  void put(Map<String, AstNode> table, String? name, AstNode span) {
    if (name == null) return;
    final first = table[name];
    if (first != null) visitor.collision(name, first, span);
    table.putIfAbsent(name, () => span);
  }

  String? text(Expression? expression) {
    final node = facts.resolve(expression);
    return node is SimpleStringLiteral ? node.value : null;
  }

  Iterable<Expression> knownItems(Expression? expression, [int depth = 0]) sync* {
    final node = facts.resolve(expression);
    if (node is! ListLiteral || depth > 32) return;
    for (final item in node.elements) {
      if (item is SpreadElement) {
        yield* knownItems(item.expression, depth + 1);
      } else if (item is Expression) {
        yield item;
      }
    }
  }

  Map<String, AstNode> knownKeys(Expression? expression, [int depth = 0]) {
    final node = facts.resolve(expression);
    if (node is! SetOrMapLiteral || !node.isMap || depth > 32) return {};
    if (expression != node && !node.isConst) return {};
    final result = <String, AstNode>{};
    for (final item in node.elements) {
      if (item is MapLiteralEntry) {
        final name = text(item.key);
        if (name != null) result[name] = item.key;
      } else if (item is SpreadElement) {
        result.addAll(knownKeys(item.expression, depth + 1));
      }
    }
    return result;
  }

  String? callable(Expression expression, [String owner = 'HostSignature']) {
    final node = facts.resolve(expression);
    if (node is! MethodInvocation || cascade(node) || !runtimeApi(node.methodName.element, owner)) return null;
    final method = node.methodName.element?.name;
    if (owner == 'HostSignature' &&
        !{'bindSync', 'bindAsync', 'bindMethod', 'bindClassMethod', 'bindStaticMethod'}.contains(method)) {
      return null;
    }
    if (owner == 'HostMember' && !{'field', 'property', 'fieldParameter'}.contains(method)) return null;
    final args = facts.positional(node.argumentList);
    if (args.isEmpty) return null;
    if (owner == 'HostMember' && method == 'fieldParameter') {
      return facts.parameter(args.first)?.name.value;
    }
    return text(args.first);
  }

  InstanceCreationExpression? creation(Expression? expression, String owner, [String? name]) {
    final node = facts.resolve(expression);
    return node is InstanceCreationExpression && !cascade(node) && runtimeApi(node.constructorName.element, owner, name)
        ? node
        : null;
  }

  _View? view(Expression expression) {
    final wrapper = creation(expression, 'ClassType');
    if (wrapper == null) return null;
    final args = facts.positional(wrapper.argumentList);
    if (args.isEmpty) return null;
    final declaration = creation(args.first, 'HostClass', 'declared');
    if (declaration == null) return null;
    final names = facts.positional(declaration.argumentList);
    if (names.isEmpty) return null;
    final name = text(names.first);
    if (name == null) return null;
    final type = facts.resolve(facts.named(declaration.argumentList, 'type'));
    String? path;
    if (type is MethodInvocation && !cascade(type) && runtimeApi(type.methodName.element, 'HostTypes', 'nominal')) {
      final inputs = facts.positional(type.argumentList);
      if (inputs.isNotEmpty) path = text(inputs.first);
    }
    final id = text(facts.named(wrapper.argumentList, 'id'))?.toLowerCase();
    return (object: wrapper, declaration: declaration, name: name, path: path, id: id);
  }

  void identity(Object? id, Expression object, String name, AstNode span) {
    if (id == null) return;
    final first = identities[id];
    if (first != null && !identical(first.object, object)) visitor.collision(name, first.span, span);
    identities.putIfAbsent(id, () => (object: object, span: span));
  }

  void slots(_View view) {
    final table = <String, AstNode>{};
    for (final field in ['members', 'attributes']) {
      for (final item in knownItems(facts.named(view.declaration.argumentList, field))) {
        final name = field == 'attributes'
            ? callable(item, 'HostAttribute')
            : callable(item, 'HostMember') ?? callable(item);
        put(table, name == null ? null : '${view.name}.$name', item);
      }
    }
  }

  void module(Expression expression, [int depth = 0]) {
    if (depth > 32) return;
    final node = creation(expression, 'ExternalModule', 'declared');
    if (node == null) return;
    final args = facts.positional(node.argumentList);
    final path = args.isEmpty ? null : text(args.first);
    if (path != null) put(symbols, path, expression);
    for (final field in ['functions', 'attributes']) {
      for (final item in knownItems(facts.named(node.argumentList, field))) {
        final name = callable(item, field == 'functions' ? 'HostSignature' : 'HostAttribute');
        if (path != null && name != null) put(symbols, '$path.$name', item);
      }
    }
    for (final entry in knownKeys(facts.named(node.argumentList, 'reexports')).entries) {
      if (path != null) put(symbols, '$path.${entry.key}', entry.value);
    }
    for (final child in knownItems(facts.named(node.argumentList, 'modules'))) {
      module(child, depth + 1);
    }
  }

  void bindings(InstanceCreationExpression node) {
    for (final item in knownItems(facts.named(node.argumentList, 'functions'))) {
      put(symbols, callable(item), item);
    }
    final views = <_View>[];
    for (final item in knownItems(facts.named(node.argumentList, 'classes'))) {
      final value = view(item);
      if (value == null) continue;
      identity(value.id, value.object, value.name, item);
      put(symbols, value.path, item);
      views.add(value);
    }
    final receivers = <({Expression object, String name, AstNode span})>[];
    for (final item in knownItems(facts.named(node.argumentList, 'receivers'))) {
      final receiver = creation(item, 'ClassInstance');
      if (receiver == null) continue;
      final type = facts.named(receiver.argumentList, 'classType');
      final value = type == null ? null : view(type);
      if (value == null) continue;
      identity(value.id, value.object, value.name, item);
      receivers.add((object: receiver, name: value.name, span: item));
      views.add(value);
    }
    for (final receiver in receivers) {
      final object = receiver.object as InstanceCreationExpression;
      identity(text(facts.named(object.argumentList, 'id'))?.toLowerCase(), object, receiver.name, receiver.span);
    }
    for (final value in views) slots(value);
    for (final item in knownItems(facts.named(node.argumentList, 'modules'))) module(item);
    for (final entry in knownKeys(facts.named(node.argumentList, 'moduleFactories')).entries) {
      put(symbols, entry.key, entry.value);
    }
  }
}
