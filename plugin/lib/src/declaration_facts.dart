// dart format width=120
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_system.dart';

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

class TypeFacts {
  TypeFacts(this.span, this.kind, this.representation, this.children, [this.choices]);
  final Expression span;
  final String kind;
  final DartType representation;
  final List<TypeFacts> children;
  final List<ValueFacts>? choices;
  String get root => switch (kind) {
    'intValue' || 'bigInt' => 'int',
    'floatValue' => 'float',
    'boolean' => 'bool',
    'string' => 'str',
    'any' => 'Any',
    'none' => 'None',
    'map' => 'dict',
    'literal' => 'Literal',
    'nullable' || 'omittable' || 'union' => children.first.root,
    _ => kind,
  };
}

class ValueFacts {
  ValueFacts(this.span, this.scalar, [this.items = const []]);
  final Expression span;
  final Object? scalar;
  final List<ValueFacts> items;
}

extension DeclarationValues on DeclarationFacts {
  DartType? representation(Expression node) {
    final type = node.staticType;
    return type is InterfaceType && type.typeArguments.length == 1 ? type.typeArguments.single : null;
  }

  TypeFacts? descriptor(Expression? expression, [int depth = 0]) {
    final node = resolve(expression);
    if (node == null || depth > 32) return null;
    Element? element;
    if (node is PrefixedIdentifier) element = node.identifier.element;
    if (node is PropertyAccess) element = node.propertyName.element;
    final rep = representation(node);
    if (rep == null) return null;
    if (runtimeApi(element, 'HostTypes')) return TypeFacts(node, element!.name!, rep, []);
    if (node is! MethodInvocation || node.isCascaded || !runtimeApi(node.methodName.element, 'HostTypes')) return null;
    final kind = node.methodName.element?.name;
    if (!{'nullable', 'omittable', 'list', 'set', 'map', 'tuple', 'union', 'literal'}.contains(kind)) return null;
    final args = positional(node.argumentList);
    final arity = {'map': 2, 'literal': 2}[kind] ?? 1;
    if (args.length != arity) return null;
    var inputs = args;
    if (kind == 'tuple' || kind == 'union') {
      final list = args.isEmpty ? null : resolve(args.first);
      if (list is! ListLiteral || list.elements.any((e) => e is! Expression)) return null;
      inputs = list.elements.cast<Expression>();
    } else if (kind == 'literal') {
      inputs = args.take(1).toList();
    }
    final children = <TypeFacts>[];
    for (final input in inputs) {
      final child = descriptor(input, depth + 1);
      if (child == null) return null;
      children.add(child);
    }
    if (children.isEmpty && kind != 'tuple') return null;
    List<ValueFacts>? choices;
    if (kind == 'literal') {
      if (args.length != 2) return null;
      choices = constant(args[1], depth + 1)?.items;
      if (choices == null || choices.isEmpty) return null;
    }
    return TypeFacts(node, kind!, rep, children, choices);
  }

  ValueFacts? constant(Expression? expression, [int depth = 0]) {
    final node = resolve(expression);
    if (node == null || depth > 32) return null;
    if (node is IntegerLiteral) return ValueFacts(node, node.value);
    if (node is DoubleLiteral) return ValueFacts(node, node.value);
    if (node is BooleanLiteral) return ValueFacts(node, node.value);
    if (node is SimpleStringLiteral) return ValueFacts(node, node.value);
    if (node is NullLiteral) return ValueFacts(node, null);
    if (node is RecordLiteral && node.fields.isEmpty) return ValueFacts(node, ());
    if (node is PrefixExpression && node.operator.lexeme == '-') {
      final value = constant(node.operand, depth + 1)?.scalar;
      if (value is num) return ValueFacts(node, -value);
    }
    if (node is SetOrMapLiteral && node.isConst) {
      final items = <ValueFacts>[];
      for (final item in node.elements) {
        final expressions = item is MapLiteralEntry
            ? [item.key, item.value]
            : item is Expression
            ? [item]
            : <Expression>[];
        if (expressions.isEmpty) return null;
        for (final expression in expressions) {
          final value = constant(expression, depth + 1);
          if (value == null) return null;
          items.add(value);
        }
      }
      return ValueFacts(node, null, items);
    }
    if (node is ListLiteral && node.isConst) {
      final items = <ValueFacts>[];
      for (final item in node.elements) {
        if (item is! Expression) return null;
        final value = constant(item, depth + 1);
        if (value == null) return null;
        items.add(value);
      }
      return ValueFacts(node, null, items);
    }
    if (node is InstanceCreationExpression && node.isConst) {
      final constructor = node.constructorName.element;
      final owner = constructor?.enclosingElement.name;
      if (owner != 'HostOptional' && owner != 'HostUnion') return null;
      if (!runtimeApi(constructor, owner!)) return null;
      final items = <ValueFacts>[];
      for (final arg in positional(node.argumentList)) {
        final value = constant(arg, depth + 1);
        if (value == null) return null;
        items.add(value);
      }
      return ValueFacts(node, constructor?.name, items);
    }
    return null;
  }

  DeclarationIssue? defaultIssue(Expression expression, TypeSystem types) {
    final node = resolve(expression);
    if (node is! InstanceCreationExpression || !runtimeApi(node.constructorName.element, 'HostParameter')) return null;
    final args = positional(node.argumentList);
    if (args.length != 2) return null;
    final type = descriptor(args[1]);
    final markerExpression = named(node.argumentList, 'defaultValue');
    final marker = resolve(markerExpression);
    if (type == null ||
        marker is! InstanceCreationExpression ||
        !runtimeApi(marker.constructorName.element, 'HostDefault', 'value'))
      return null;
    final values = positional(marker.argumentList);
    if (values.length != 1) return null;
    final value = constant(values.single);
    if (value == null) return null;
    final parameterRep = representation(node);
    final defaultRep = representation(marker);
    if (parameterRep == null || defaultRep == null) return null;
    if (!types.isAssignableTo(value.span.staticType!, defaultRep)) return null;
    if (!types.isAssignableTo(defaultRep, parameterRep)) return null;
    if (parameterRep != type.representation) return null;
    bool wellTyped(ValueFacts value) {
      final own = value.span.staticType;
      if (own is InterfaceType && (value.span is ListLiteral || value.span is SetOrMapLiteral)) {
        for (final (index, item) in value.items.indexed) {
          final slot = own.typeArguments.length == 2 ? index % 2 : 0;
          if (own.typeArguments.isEmpty || !types.isAssignableTo(item.span.staticType!, own.typeArguments[slot]))
            return false;
        }
      }
      return value.items.every(wellTyped);
    }

    if (!wellTyped(value)) return null;
    final category = defaultRep != type.representation ? 'default representation' : validateValue(type, value, types);
    return category == null ? null : (span: markerExpression!, category: category);
  }

  String? validateValue(TypeFacts type, ValueFacts value, TypeSystem types, [int depth = 0]) {
    if (depth > 32 || --_remaining < 0) return null;
    final valueType = value.span.staticType;
    if (valueType == null) return null;
    if (!types.isSubtypeOf(valueType, type.representation)) return 'default representation';
    final children = type.children;
    if (type.kind == 'nullable') {
      return value.span is NullLiteral ? null : validateValue(children.single, value, types, depth + 1);
    }
    if (type.kind == 'omittable') {
      return value.scalar == 'present' && value.items.length == 1
          ? validateValue(children.single, value.items.single, types, depth + 1)
          : null;
    }
    if (type.kind == 'union' && value.items.length == 2) {
      final tag = value.items.first.scalar;
      if (tag is! int) return null;
      if (tag < 0 || tag >= children.length) return 'union tag';
      return validateValue(children[tag], value.items.last, types, depth + 1);
    }
    if (type.kind == 'literal') {
      final nested = validateValue(children.single, value, types, depth + 1);
      if (nested != null) return nested;
      return type.choices!.any((choice) => choice.scalar == value.scalar) ? null : 'literal membership';
    }
    if (type.kind == 'tuple' && children.length != value.items.length) return 'tuple length';
    if (type.kind == 'map') {
      for (final (index, item) in value.items.indexed) {
        final issue = validateValue(children[index % 2], item, types, depth + 1);
        if (issue != null) return issue;
      }
    }
    if (type.kind == 'tuple' || type.kind == 'list' || type.kind == 'set') {
      for (final (index, item) in value.items.indexed) {
        final issue = validateValue(type.kind == 'tuple' ? children[index] : children.single, item, types, depth + 1);
        if (issue != null) return issue;
      }
    }
    if (type.kind == 'intValue' &&
        value.scalar is int &&
        ((value.scalar! as int) < -9007199254740992 || (value.scalar! as int) > 9007199254740992)) {
      return 'portable int range';
    }
    return null;
  }
}
