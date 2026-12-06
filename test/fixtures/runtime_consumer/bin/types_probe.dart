part of 'probe.dart';

Future<void> checkTypes() async {
  var calls = 0;
  final nestedDefault = HostDefault<List<Map<int, List<Object?>>>>.recipe(
    id: 'types.nested',
    version: 1,
    create: () {
      calls++;
      return <Map<int, List<Object?>>>[];
    },
  );
  final items = HostDefault<List<int>>.recipe(
    id: 'types.items',
    version: 1,
    create: () => [-9007199254740992, 9007199254740992],
  );
  final flags = HostDefault<Set<bool>>.recipe(
    id: 'types.flags',
    version: 1,
    create: () => {true},
  );
  final mapping = HostDefault<Map<int, String>>.recipe(
    id: 'types.mapping',
    version: 1,
    create: () => {1: 'a'},
  );
  final pair = HostDefault<List<Object?>>.recipe(
    id: 'types.pair',
    version: 1,
    create: () => [1, 'a'],
  );
  final empty = HostDefault<List<Object?>>.recipe(
    id: 'types.empty',
    version: 1,
    create: () => [],
  );
  final supplement = _$TypesSupplement(
    nestedValueDefault: nestedDefault,
    emptyValueDefault: empty,
    defaultsItemsDefault: items,
    defaultsFlagsDefault: flags,
    defaultsMappingDefault: mapping,
    defaultsPairDefault: pair,
  );
  check(
    _$TypesNestedShape(supplement).parameters.single.defaultValue!.isRecipe,
    'free recipe shape',
  );
  check(
    _$TypesEmptyShape(supplement).result.arguments.isEmpty,
    'free empty shape',
  );
  check(
    _$TypesDefaultsShape(supplement).parameters.length == 4,
    'free default shape',
  );
  final declarations = _$typesFunctions(
    supplement: supplement,
    $nested: (args) => args.value,
    $nullable: (args) => args.value,
    $literals: (args) => args.text,
    $empty: (args) => args.value,
    $defaults: (args) => args.mapping,
    $omitted: (args) => args.value.isPresent,
    $later: (args) async => [<int>[], <bool, Set<String>>{}],
  );
  final moduleSupplement = _$TypesModuleSupplement(
    nestedValueDefault: nestedDefault,
    emptyValueDefault: empty,
    defaultsItemsDefault: items,
    defaultsFlagsDefault: flags,
    defaultsMappingDefault: mapping,
    defaultsPairDefault: pair,
  );
  check(
    _$TypesModuleNestedShape(moduleSupplement)
        .parameters
        .single
        .defaultValue!
        .isRecipe,
    'module recipe shape',
  );
  check(
    _$TypesModuleEmptyShape(moduleSupplement).result.arguments.isEmpty,
    'module empty shape',
  );
  check(
    _$TypesModuleDefaultsShape(moduleSupplement).parameters.length == 4,
    'module default shape',
  );
  final module = _$types_moduleModule(
    supplement: moduleSupplement,
    $nested: (args) => args.value,
    $nullable: (args) => args.value,
    $literals: (args) => args.text,
    $empty: (args) => args.value,
    $defaults: (args) => args.mapping,
    $omitted: (args) => args.value.isPresent,
    $later: (args) async => [<int>[], <bool, Set<String>>{}],
  );
  check(calls == 0, 'construction preserves recipe laziness');
  final nested = declarations['nested']! as _$TypesNestedDeclaration;
  final expected = HostTypes.list(
    HostTypes.map(
      HostTypes.intValue,
      HostTypes.tuple([
        HostTypes.string,
        HostTypes.set(HostTypes.boolean),
        HostTypes.list(HostTypes.nullable(HostTypes.intValue)),
      ]),
    ),
  );
  check(
    nested.shape.result.annotation == expected.annotation,
    'nested descriptor tree',
  );
  check(
    nested.shape.result.representation == List<Map<int, List<Object?>>>,
    'nested representation',
  );
  check(
    identical(nested.shape.parameters.single.defaultValue, nestedDefault),
    'nested recipe identity',
  );
  final value = <Map<int, List<Object?>>>[
    {
      1: [
        'a',
        {true},
        <int?>[1, null],
      ],
    },
  ];
  check(identical(nested(_$TypesNestedArgs(value)), value), 'nested callback');
  final nullable = declarations['nullable']! as _$TypesNullableDeclaration;
  for (final parameter in nullable.shape.parameters) {
    check(parameter.type.kind == HostTypeKind.nullable, 'nullable descriptor');
    check(
      parameter.type.arguments.single.kind != HostTypeKind.nullable,
      'one nullable wrapper',
    );
    check(!parameter.defaultValue!.isRecipe, 'nullable value default');
  }
  check(
    nullable.shape.parameters[2].type.annotation == 'int | None',
    'canonical nullable int',
  );
  check(
    nullable.shape.parameters[3].type.annotation == 'int | None',
    'canonical mixed nullable int',
  );
  check(
    nullable.shape.parameters[2].defaultValue!.value == null,
    'explicit None value',
  );
  check(
    nullable.shape.parameters[3].defaultValue!.value == 1,
    'nullable int default',
  );
  check(
    nullable(const _$TypesNullableArgs(null, null, null, 1)) == null,
    'nullable callback',
  );
  final literals = declarations['literals']! as _$TypesLiteralsDeclaration;
  final bases = [
    HostTypeKind.string,
    HostTypeKind.intValue,
    HostTypeKind.boolean,
  ];
  for (var i = 0; i < bases.length; i++) {
    final type = literals.shape.parameters[i].type;
    check(type.kind == HostTypeKind.literal, 'literal descriptor');
    check(type.arguments.single.kind == bases[i], 'literal scalar base');
    check(type.literals.length == 2, 'literal values');
  }
  check(
    literals(const _$TypesLiteralsArgs('b', 2, false)) == 'b',
    'literal callback',
  );
  final omitted = declarations['omitted']! as _$TypesOmittedDeclaration;
  check(
    !omitted(
      const _$TypesOmittedArgs(HostOptional.absent(), HostOptional.absent()),
    ),
    'absent value',
  );
  check(
    omitted(
      const _$TypesOmittedArgs(
        HostOptional.present([1]),
        HostOptional.present(null),
      ),
    ),
    'present null',
  );
  check(
    omitted.shape.parameters[0].type.kind == HostTypeKind.omittable,
    'omittable descriptor',
  );
  check(
    omitted.shape.parameters[0].defaultValue == null,
    'omission has no default',
  );
  final emptyDeclaration = declarations['empty']! as _$TypesEmptyDeclaration;
  check(emptyDeclaration.shape.result.arguments.isEmpty, 'empty fixed tuple');
  check(emptyDeclaration(_$TypesEmptyArgs([])).isEmpty, 'empty tuple callback');
  final defaults = declarations['defaults']! as _$TypesDefaultsDeclaration;
  check(
    defaults(_$TypesDefaultsArgs([1], {true}, {1: 'a'}, [1, 'a']))[1] == 'a',
    'non-string map key',
  );
  for (final parameter in defaults.shape.parameters) {
    check(parameter.defaultValue!.isRecipe, 'container recipe');
  }
  final later = declarations['later']! as _$TypesLaterDeclaration;
  check(later.shape.isAsync, 'async container flag');
  check(
    (await later(const _$TypesLaterArgs())).length == 2,
    'async tuple result',
  );
  for (final name in declarations.keys) {
    check(
      declarations[name]!.shape.result.annotation ==
          module.functions[name]!.shape.result.annotation,
      'module result $name',
    );
  }
  print(
    'PASS: recursive types, literals, omission, nullable defaults, and container recipes',
  );
}
