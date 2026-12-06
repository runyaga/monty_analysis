import 'dart:typed_data';

import 'package:dart_monty/dart_monty.dart';

part 'surface.g.dart';
part 'module.g.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void rejects(void Function() action, String message) {
  try {
    action();
  } on UnsupportedError {
    return;
  }
  throw StateError(message);
}

Future<void> main() async {
  check(_$SurfaceGreetShape.parameters.length == 3, 'handler-free shape');
  final declarations = _$surfaceFunctions(
    $greet: (args) => '${args.firstName}:${args.count}:${args.loud}',
    $scalar: (args) => (),
    $identity: (args) => args.value,
    $later: (args) async => Uint8List.fromList([1, 2]),
    $Map: (args) => 11,
    $List: (args) => 12,
    $HostType: (args) => 13,
    $toString: (args) => '${args.$String}:${args.$runtimeType}',
  );
  final module = _$moduleModule(
    $greet: (args) => args.firstName,
    $scalar: (args) => (),
    $identity: (args) => args.value,
    $later: (args) async => Uint8List(0),
    $Map: (args) => 21,
    $List: (args) => 22,
    $HostType: (args) => 23,
    $toString: (args) => args.$String,
  );
  final modules = module.functions;
  check(module.name == 'module', 'module name');
  check(module.docs == 'Scalar host tools.', 'module docs');
  check(declarations.length == 8, 'free function inventory');
  check(modules.length == 8, 'module function inventory');
  check(
    (declarations['Map']! as _$SurfaceMapDeclaration)(
          const _$SurfaceMapArgs(),
        ) ==
        11,
    'free Map callback',
  );
  check(
    (declarations['List']! as _$SurfaceListDeclaration)(
          const _$SurfaceListArgs(),
        ) ==
        12,
    'free List callback',
  );
  check(
    (declarations['HostType']! as _$SurfaceHostTypeDeclaration)(
          const _$SurfaceHostTypeArgs(),
        ) ==
        13,
    'free HostType callback',
  );
  check(
    (modules['Map']! as _$ModuleMapDeclaration)(const _$ModuleMapArgs()) == 21,
    'module Map callback',
  );
  check(
    (modules['List']! as _$ModuleListDeclaration)(const _$ModuleListArgs()) ==
        22,
    'module List callback',
  );
  check(
    (modules['HostType']! as _$ModuleHostTypeDeclaration)(
          const _$ModuleHostTypeArgs(),
        ) ==
        23,
    'module HostType callback',
  );
  print(
    'PASS: Map, List, and HostType callbacks compile and run in both factories',
  );
  final toString = declarations['to_string']! as _$SurfaceToStringDeclaration;
  check(
    toString(const _$SurfaceToStringArgs('text', 3)) == 'text:3',
    'escaped fields',
  );
  check(toString.shape.parameters[0].name == 'String', 'Python String name');
  check(
    toString.shape.parameters[1].name == 'runtime_type',
    'Python Object member name',
  );
  final greet = declarations['greet']! as _$SurfaceGreetDeclaration;
  check(greet.name == 'greet', 'Python name');
  check(greet.docs == 'Return a greeting.', 'Python docs');
  check(
    greet(const _$SurfaceGreetArgs('Ada', 2, true)) == 'Ada:2:true',
    'typed callback arguments',
  );
  check(
    greet.arguments((('Ada', 2), true)).firstName == 'Ada',
    'product adapter',
  );
  check(
    identical(greet.signature.shape.result, HostTypes.string),
    'typed signature',
  );
  final expected = HostCallableShape(
    parameters: const [
      HostParameter<String>.positionalOnly('first_name', HostTypes.string),
      HostParameter<int>.positionalOrKeyword('count', HostTypes.intValue),
      HostParameter<bool>.keywordOnly('loud', HostTypes.boolean),
    ],
    result: HostTypes.string,
  );
  for (var i = 0; i < expected.parameters.length; i++) {
    final actual = greet.shape.parameters[i];
    final manual = expected.parameters[i];
    check(actual.name == manual.name, 'parameter name $i');
    check(actual.kind == manual.kind, 'parameter kind $i');
    check(identical(actual.type, manual.type), 'parameter type $i');
    check(actual.defaultValue == null, 'required parameter $i');
  }
  check(identical(greet.shape.result, expected.result), 'bare result');
  check(!greet.shape.isAsync, 'sync flag');
  rejects(() => greet.shape.parameters.clear(), 'immutable parameters');
  rejects(() => declarations.clear(), 'immutable declaration map');
  final scalar = declarations['scalar']! as _$SurfaceScalarDeclaration;
  check(
    scalar.shape.parameters[2].type.representation == Uint8List,
    'canonical bytes representation',
  );
  check(
    scalar.shape.parameters[3].type.representation == ().runtimeType,
    'canonical None representation',
  );
  check(
    scalar.shape.parameters[4].type.kind == HostTypeKind.any,
    'tagged Any representation',
  );
  check(identical(scalar.shape.result, HostTypes.none), 'None result');
  check(
    scalar(
          _$SurfaceScalarArgs(true, 1.5, Uint8List(0), (), const MontyNone()),
        ) ==
        (),
    'None callback',
  );
  final later = declarations['later']! as _$SurfaceLaterDeclaration;
  check(later.shape.isAsync, 'async flag');
  check(identical(later.shape.result, HostTypes.bytes), 'bare async result');
  check(
    (await later(const _$SurfaceLaterArgs())).length == 2,
    'async callback',
  );
  for (final name in declarations.keys) {
    final free = declarations[name]!.shape;
    final member = modules[name]!.shape;
    check(free.isAsync == member.isAsync, 'module async flag $name');
    check(identical(free.result, member.result), 'module result $name');
    check(
      free.parameters.length == member.parameters.length,
      'module parameter count $name',
    );
  }
  final dynamic hiddenFuture = Future<int>.value(1);
  // The dynamic return probes Dart's callback result check.
  // ignore: return_of_invalid_type_from_closure
  final broken = _$SurfaceIdentityDeclaration((args) => hiddenFuture);
  var rejected = false;
  try {
    broken(const _$SurfaceIdentityArgs(1));
  } on TypeError {
    rejected = true;
  }
  check(rejected, 'sync callback must reject a hidden Future');
  print('PASS: runtime shapes, callbacks, modules, and sync Future rejection');
}
