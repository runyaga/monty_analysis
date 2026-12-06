// dart format width=120
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';

enum FactState { known, invalid, unknown }

class Fact<T> {
  const Fact(this.span, this.state, [this.value]);
  final AstNode span;
  final FactState state;
  final T? value;
}

class ParameterFacts {
  ParameterFacts(this.name, this.kind, this.optional);
  final Fact<String> name;
  final Fact<int> kind;
  final Fact<bool> optional;
}

const kinds = {'positionalOnly': 0, 'positionalOrKeyword': 1, 'varArgs': 2, 'keywordOnly': 3, 'varKeywords': 4};
final _identifier = RegExp(r'^[_\p{XID_Start}]\p{XID_Continue}*$', unicode: true);
const _keywords = {
  'False',
  'None',
  'True',
  'and',
  'as',
  'assert',
  'async',
  'await',
  'break',
  'class',
  'continue',
  'def',
  'del',
  'elif',
  'else',
  'except',
  'finally',
  'for',
  'from',
  'global',
  'if',
  'import',
  'in',
  'is',
  'lambda',
  'nonlocal',
  'not',
  'or',
  'pass',
  'raise',
  'return',
  'try',
  'while',
  'with',
  'yield',
};

bool runtimeApi(Element? element, String owner, [String? name]) =>
    element?.enclosingElement?.name == owner &&
    (name == null || element?.name == name) &&
    element?.library?.uri.scheme == 'package' &&
    element!.library!.uri.path.startsWith('dart_monty/');

class DeclarationFacts extends RecursiveAstVisitor<void> {
  DeclarationFacts(this.unit) {
    unit.accept(this);
  }
  final CompilationUnit unit;
  final _locals = <Element, Expression>{};
  int _remaining = 0;

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    if (element is LocalVariableElement && (element.isFinal || element.isConst) && node.initializer != null) {
      _locals[element] = node.initializer!;
    }
    super.visitVariableDeclaration(node);
  }

  T bounded<T>(T Function() read) {
    _remaining = 512;
    return read();
  }

  Expression? resolve(Expression? node, [int depth = 0]) {
    if (node == null || depth > 32 || --_remaining < 0) return null;
    if (node is ParenthesizedExpression) return resolve(node.expression, depth + 1);
    if (node is SimpleIdentifier && _locals.containsKey(node.element)) {
      final value = _locals[node.element]!;
      final resolved = resolve(value, depth + 1);
      if (resolved is ListLiteral && !(node.element as LocalVariableElement).isConst && !resolved.isConst) return null;
      return resolved;
    }
    return node;
  }

  Fact<String> name(Expression? expression, AstNode fallback) {
    final node = resolve(expression);
    if (node is! SimpleStringLiteral) return Fact(expression ?? fallback, FactState.unknown);
    final value = node.value;
    return Fact(
      expression ?? fallback,
      _identifier.hasMatch(value) && !_keywords.contains(value) ? FactState.known : FactState.invalid,
      value,
    );
  }

  List<Expression> positional(ArgumentList args) =>
      args.arguments.where((a) => a is! NamedArgument).map((a) => a.argumentExpression).toList();
  Expression? named(ArgumentList args, String name) =>
      args.arguments.whereType<NamedArgument>().where((a) => a.name.lexeme == name).firstOrNull?.argumentExpression;

  ParameterFacts? parameter(Expression? expression, [int depth = 0]) {
    if (depth > 32) return null;
    final node = resolve(expression);
    if (node is! InstanceCreationExpression || !runtimeApi(node.constructorName.element, 'HostParameter')) return null;
    final args = positional(node.argumentList);
    final rank = kinds[node.constructorName.element?.name];
    if (rank == null || args.length < 2) return null;
    final marker = named(node.argumentList, 'defaultValue');
    final value = resolve(marker);
    final type = resolve(args[1]);
    Element? typeElement;
    if (type is PrefixedIdentifier) typeElement = type.identifier.element;
    if (type is PropertyAccess) typeElement = type.propertyName.element;
    final hasDefault = value is InstanceCreationExpression && runtimeApi(value.constructorName.element, 'HostDefault');
    final requiredType = runtimeApi(typeElement, 'HostTypes');
    final omittable = type is MethodInvocation && runtimeApi(type.methodName.element, 'HostTypes', 'omittable');
    final optional = hasDefault || omittable
        ? true
        : (marker == null || value is NullLiteral) && requiredType
        ? false
        : null;
    return ParameterFacts(
      name(args[0], node),
      Fact(node.constructorName, FactState.known, rank),
      Fact(marker ?? args[1], optional == null ? FactState.unknown : FactState.known, optional),
    );
  }

  List<Fact<ParameterFacts>> parameters(Expression? expression, [int depth = 0]) {
    final node = resolve(expression);
    if (node == null || depth > 32) return [Fact(expression ?? unit, FactState.unknown)];
    if (node is ListLiteral) {
      final result = <Fact<ParameterFacts>>[];
      for (final item in node.elements) {
        if (_remaining <= 0) {
          result.add(Fact(node, FactState.unknown));
          break;
        }
        if (item is SpreadElement) {
          result.addAll(parameters(item.expression, depth + 1));
        } else if (item is Expression) {
          final p = parameter(item, depth + 1);
          result.add(Fact(item, p == null ? FactState.unknown : FactState.known, p));
        } else {
          _remaining--;
          result.add(Fact(item, FactState.unknown));
        }
      }
      return result;
    }
    if (node is MethodInvocation && node.isCascaded) return [Fact(node, FactState.unknown)];
    if (node is MethodInvocation) {
      final element = node.methodName.element;
      final owner = element?.enclosingElement?.name;
      if ((owner == 'HostSignature' || owner == 'HostParameters') && runtimeApi(element, owner!)) {
        final method = element!.name;
        final args = positional(node.argumentList);
        if (method == 'empty') return [];
        if (method == 'returns' || method == 'withOverloads') return parameters(node.target, depth + 1);
        final previous = owner == 'HostSignature' ? <Fact<ParameterFacts>>[] : parameters(node.target, depth + 1);
        if ((method == 'parameter' || method == 'and') && args.isNotEmpty) {
          final p = parameter(args.first, depth + 1);
          return [...previous, Fact(args.first, p == null ? FactState.unknown : FactState.known, p)];
        }
        if ((method == 'varArgs' || method == 'varKeywords') && args.isNotEmpty) {
          return [
            ...previous,
            Fact(
              node,
              FactState.known,
              ParameterFacts(
                name(args.first, node),
                Fact(node.methodName, FactState.known, kinds[method]),
                Fact(node, FactState.known, false),
              ),
            ),
          ];
        }
      }
    }
    return [Fact(node, FactState.unknown)];
  }
}

typedef DeclarationIssue = ({AstNode span, String category});

List<DeclarationIssue> structuralIssues(List<Fact<ParameterFacts>> parameters) {
  final issues = <DeclarationIssue>[];
  final names = <String>{};
  final variadics = <int>{};
  var rank = -1;
  var optional = false;
  for (final fact in parameters) {
    final p = fact.value;
    if (p == null) continue;
    if (p.name.state == FactState.invalid || (p.name.value != null && !names.add(p.name.value!))) {
      issues.add((span: p.name.span, category: 'parameter name'));
      continue;
    }
    final kind = p.kind.value;
    if (kind == null) continue;
    if (kind < rank) {
      issues.add((span: p.kind.span, category: 'kind order'));
      continue;
    }
    rank = kind;
    if ((kind == 2 || kind == 4) && !variadics.add(kind)) {
      issues.add((span: p.kind.span, category: 'repeated variadic'));
    } else if (kind < 2) {
      if (optional && p.optional.value == false) {
        issues.add((span: p.name.span, category: 'required after default'));
      }
      if (p.optional.value == true) optional = true;
    }
  }
  return issues;
}
