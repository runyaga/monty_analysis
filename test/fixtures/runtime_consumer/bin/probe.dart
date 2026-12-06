import 'dart:typed_data';

import 'package:dart_monty/dart_monty.dart';

part 'unions.g.dart';
part 'unions_module.g.dart';
part 'unions_probe.dart';
part 'types.g.dart';
part 'types_module.g.dart';
part 'types_probe.dart';
part 'surface.g.dart';
part 'module.g.dart';
part 'defaults.g.dart';
part 'defaults_module.g.dart';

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

Future<void> checkDefaults() async {
  final values = _$DefaultsValuesShape.parameters;
  check(values[0].defaultValue!.value == -2, 'positional-only default');
  check(values[1].defaultValue!.value == r'cost $5', 'escaped string default');
  check(values[2].defaultValue!.value == true, 'bool default');
  check((values[3].defaultValue!.value as double).isNegative, 'negative zero');
  final bytes = values[4].defaultValue!.value as Uint8List;
  check(bytes.length == 2 && bytes[1] == 255, 'canonical bytes default');
  check(values[5].defaultValue!.value == (), 'explicit None default');
  check(values[6].defaultValue!.value is MontyTuple, 'tagged tuple default');
  check(!values[0].defaultValue!.isRecipe, 'value marker');
  check(values[0].defaultValue!.id == null, 'value has no recipe identity');
  var calls = 0;
  final recipe = HostDefault<int>.recipe(
    id: 'consumer.recipes.value',
    version: 7,
    create: () {
      calls++;
      return 42;
    },
  );
  final tagged = HostDefault<MontyValue>.recipe(
    id: 'consumer.recipes.tagged',
    version: 1,
    create: () {
      calls++;
      return MontyList([]);
    },
  );
  final supplement = _$DefaultsSupplement(
    recipesValueDefault: recipe,
    recipesTaggedDefault: tagged,
  );
  final free = _$defaultsFunctions(
    supplement: supplement,
    $big: (args) => args.value,
    $tags: (args) => (),
    $values: (args) => args.count,
    $recipes: (args) => args.value,
    $collect: (args) => args.first + args.items.length + args.options.length,
    $later: (args) async => args.items.first,
  );
  final module = _$defaults_moduleModule(
    supplement: _$DefaultsModuleSupplement(
      recipesValueDefault: recipe,
      recipesTaggedDefault: tagged,
    ),
    $big: (args) => args.value,
    $tags: (args) => (),
    $values: (args) => args.count,
    $recipes: (args) => args.value,
    $collect: (args) => args.first + args.items.length + args.options.length,
    $later: (args) async => args.items.first,
  );
  final shape = free['recipes']!.shape;
  check(identical(shape.parameters[0].defaultValue, recipe), 'recipe identity');
  check(
    recipe.id == 'consumer.recipes.value' && recipe.version == 7,
    'recipe metadata',
  );
  check(
    identical(
      _$DefaultsRecipesShape(supplement).parameters[1].defaultValue,
      tagged,
    ),
    'handler-free recipe shape',
  );
  check(calls == 0, 'declarations leave recipes unevaluated');
  check(
    identical(
      _$DefaultsModuleRecipesShape(
        _$DefaultsModuleSupplement(
          recipesValueDefault: recipe,
          recipesTaggedDefault: tagged,
        ),
      ).parameters[0].defaultValue,
      recipe,
    ),
    'module recipe shape',
  );
  final recipes = free['recipes']! as _$DefaultsRecipesDeclaration;
  check(
    identical(recipes.signature.shape.parameters[0].defaultValue, recipe),
    'signature recipe identity',
  );
  check(identical(recipes.shape, recipes.shape), 'cached recipe shape');
  check(
    recipes.arguments((42, const MontyNone())).value == 42,
    'recipe product adapter',
  );
  final collect = free['collect']! as _$DefaultsCollectDeclaration;
  final collected = collect.arguments((
    (((3, [1, 2]), true), 'ok'),
    {'a': 'b'},
  ));
  check(collect(collected) == 6, 'variadic product adapter');
  final moduleCollect =
      module.functions['collect']! as _$DefaultsModuleCollectDeclaration;
  check(
    moduleCollect(
          moduleCollect.arguments(((((3, [1, 2]), true), 'ok'), {'a': 'b'})),
        ) ==
        6,
    'module variadic product adapter',
  );
  final params = collect.shape.parameters;
  final kinds = [
    HostParameterKind.positionalOnly,
    HostParameterKind.varArgs,
    HostParameterKind.keywordOnly,
    HostParameterKind.keywordOnly,
    HostParameterKind.varKeywords,
  ];
  for (var i = 0; i < kinds.length; i++) {
    check(params[i].kind == kinds[i], 'variadic order $i');
  }
  check(
    identical(params[1].type, HostTypes.intValue),
    'args element descriptor',
  );
  check(
    identical(params[4].type, HostTypes.string),
    'kwargs element descriptor',
  );
  check(
    params[1].defaultValue == null && params[4].defaultValue == null,
    'variadics have no defaults',
  );
  check(params[2].defaultValue == null, 'required keyword after default');
  check(
    collect(const _$DefaultsCollectArgs(3, [1, 2], true, 'ok', {'a': 'b'})) ==
        6,
    'variadic callback fields',
  );
  final later = free['later']! as _$DefaultsLaterDeclaration;
  check(
    (await later(
          _$DefaultsLaterArgs(
            [
              Uint8List.fromList([9]),
            ],
            {'a': 1},
          ),
        )).single ==
        9,
    'async variadics',
  );
  for (final name in free.keys) {
    final left = free[name]!.shape;
    final right = module.functions[name]!.shape;
    check(
      left.parameters.length == right.parameters.length,
      'module defaults $name',
    );
    for (var i = 0; i < left.parameters.length; i++) {
      check(
        left.parameters[i].kind == right.parameters[i].kind,
        'module kind $name $i',
      );
      check(
        identical(left.parameters[i].type, right.parameters[i].type),
        'module type $name $i',
      );
      check(
        left.parameters[i].defaultValue?.isRecipe ==
            right.parameters[i].defaultValue?.isRecipe,
        'module marker $name $i',
      );
    }
  }
  final big = free['big']! as _$DefaultsBigDeclaration;
  final huge = BigInt.parse('123456789012345678901234567890');
  check(
    big.shape.parameters[0].defaultValue!.value == huge,
    'BigInt value default',
  );
  check(
    identical(big.shape.parameters[1].type, HostTypes.bigInt),
    'BigInt variadic descriptor',
  );
  check(big(_$DefaultsBigArgs(huge, [BigInt.one])) == huge, 'BigInt callback');
  final tags = free['tags']!.shape.parameters;
  check(tags[0].defaultValue!.value is MontyBytes, 'tagged bytes');
  check(tags[1].defaultValue!.value is MontyBigInt, 'tagged BigInt');
  check(tags[2].defaultValue!.value == const MontyBool(false), 'tagged bool');
  check(tags[3].defaultValue!.value == const MontyFloat(1.5), 'tagged float');
  print('PASS: defaults, recipe identity, and variadics');
}

Future<void> main() async {
  await checkDefaults();
  await checkTypes();
  await checkUnions();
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
