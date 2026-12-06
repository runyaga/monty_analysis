part of 'probe.dart';

final class Token {
  const Token(this.value);
  final String value;
}

final class TokenCodec implements HostCodec<Token, MontyValue> {
  var calls = 0;

  @override
  MontyValue encode(Token value) {
    calls++;
    return MontyString(value.value);
  }

  @override
  Token decode(MontyValue payload) {
    calls++;
    return Token((payload as MontyString).value);
  }
}

Future<void> checkUnions() async {
  final codec = TokenCodec();
  var recipes = 0;
  final nominalDefault = HostDefault<Token>.recipe(
    id: 'unions.nominal',
    version: 1,
    create: () {
      recipes++;
      return const Token('default');
    },
  );
  final containersDefault = HostDefault<HostUnion>.recipe(
    id: 'unions.containers',
    version: 1,
    create: () => HostUnion(0, <int>[]),
  );
  final supplement = _$UnionsSupplement(
    tokenCodec: codec,
    nominalValueDefault: nominalDefault,
    containersValueDefault: containersDefault,
  );
  final declarations = _$unionsFunctions(
    supplement: supplement,
    $scalar: (args) => args.value,
    $nullable: (args) => args.value,
    $containers: (args) => args.value,
    $literals: (args) => args.value,
    $overlaps: (args) => args.value,
    $nested: (args) => args.value,
    $nominal: (args) => args.value,
    $wrapped: (args) => {'token': args.value.first.value as Token},
    $later: (args) async => const Token('later'),
  );
  final moduleSupplement = _$UnionsModuleSupplement(
    tokenCodec: codec,
    nominalValueDefault: nominalDefault,
    containersValueDefault: containersDefault,
  );
  final module = _$unions_moduleModule(
    supplement: moduleSupplement,
    $scalar: (args) => args.value,
    $nullable: (args) => args.value,
    $containers: (args) => args.value,
    $literals: (args) => args.value,
    $overlaps: (args) => args.value,
    $nested: (args) => args.value,
    $nominal: (args) => args.value,
    $wrapped: (args) => {'token': args.value.first.value as Token},
    $later: (args) async => const Token('later'),
  );
  final Type hostType = _$UnionsModuleHost;
  check(hostType.toString().contains('Host'), 'class form interface');
  check(
    _$UnionsScalarShape.result.representation == HostUnion,
    'union representation',
  );
  check(
    _$UnionsLiteralsShape.result.arguments.every(
      (arm) => arm.kind == HostTypeKind.literal,
    ),
    'literal arms',
  );
  final overlaps = _$UnionsOverlapsShape.result;
  final manual = HostTypes.union([
    HostTypes.intValue,
    HostTypes.boolean,
    HostTypes.intValue,
    HostTypes.any,
  ]);
  check(
    overlaps.annotation == manual.annotation,
    'duplicate and overlapping arms',
  );
  final nested = HostTypes.union([
    HostTypes.intValue,
    HostTypes.union([HostTypes.string, HostTypes.bytes]),
  ]);
  check(
    nested.arguments[1].kind == HostTypeKind.union,
    'runtime permits nested unions',
  );
  check(
    _$UnionsNestedShape.result.arguments.length == 3,
    'Python unions flatten in order',
  );
  check(
    _$UnionsModuleScalarShape.result.kind == HostTypeKind.union,
    'module scalar shape',
  );
  check(
    _$UnionsModuleLiteralsShape.result.kind == HostTypeKind.union,
    'module literal shape',
  );
  check(
    _$UnionsModuleOverlapsShape.result.arguments.length == 4,
    'module overlap shape',
  );
  check(
    _$UnionsModuleNestedShape.result.arguments.length == 3,
    'module nested shape',
  );
  final scalar = declarations['scalar']! as _$UnionsScalarDeclaration;
  final defaultValue =
      scalar.shape.parameters.single.defaultValue!.value as HostUnion;
  check(
    defaultValue.alternative == 1 && defaultValue.value == 'ok',
    'union default arm',
  );
  final input = HostUnion(0, 3);
  check(identical(scalar(_$UnionsScalarArgs(input)), input), 'union callback');
  final nullable = declarations['nullable']! as _$UnionsNullableDeclaration;
  for (final parameter in nullable.shape.parameters) {
    check(parameter.type.kind == HostTypeKind.nullable, 'nullable wrapper');
    check(
      parameter.type.arguments.single.kind == HostTypeKind.union,
      'nullable union',
    );
    check(
      parameter.type.arguments.single.arguments.length == 2,
      'None has no arm',
    );
  }
  check(
    nullable.shape.parameters[0].defaultValue!.value == null,
    'None default',
  );
  check(
    nullable(const _$UnionsNullableArgs(null, null)) == null,
    'None callback',
  );
  final containers =
      declarations['containers']! as _$UnionsContainersDeclaration;
  check(
    containers.shape.result.arguments[0].kind == HostTypeKind.list,
    'list arm',
  );
  check(
    containers.shape.result.arguments[1].kind == HostTypeKind.set,
    'set arm',
  );
  check(
    identical(
      containers.shape.parameters.single.defaultValue,
      containersDefault,
    ),
    'union recipe',
  );
  final nominal = declarations['nominal']! as _$UnionsNominalDeclaration;
  final type = nominal.shape.result;
  check(type.kind == HostTypeKind.nominal, 'nominal descriptor');
  check(type.representation == Token, 'nominal representation');
  check(type.qualifiedName == 'unions.Token', 'qualified identity');
  check(
    type.codecId == 'unions.Token' && type.codecVersion == 1,
    'codec identity',
  );
  check(type.arguments.single.kind == HostTypeKind.any, 'tagged codec payload');
  check(
    identical(nominal.shape.parameters.single.defaultValue, nominalDefault),
    'nominal recipe',
  );
  const token = Token('value');
  check(
    identical(nominal(const _$UnionsNominalArgs(token)), token),
    'nominal callback',
  );
  final wrapped = declarations['wrapped']! as _$UnionsWrappedDeclaration;
  check(
    wrapped.shape.result.arguments[1].kind == HostTypeKind.nominal,
    'nominal map',
  );
  check(
    wrapped.shape.parameters.single.type.arguments.single.arguments[0].kind ==
        HostTypeKind.nominal,
    'nominal in container union',
  );
  check(
    identical(
      wrapped(_$UnionsWrappedArgs([const HostUnion(0, token)]))['token'],
      token,
    ),
    'nested nominal callback',
  );
  final later = declarations['later']! as _$UnionsLaterDeclaration;
  check(
    later.shape.isAsync &&
        (await later(const _$UnionsLaterArgs())).value == 'later',
    'async nominal callback',
  );
  check(
    codec.calls == 0 && recipes == 0,
    'declarations keep codecs and recipes lazy',
  );
  check(
    codec.decode(codec.encode(token)).value == token.value,
    'HostCodec contract',
  );
  check(
    _$UnionsContainersShape(supplement).result.kind == HostTypeKind.union,
    'free container shape',
  );
  check(
    _$UnionsNominalShape(supplement).result.kind == HostTypeKind.nominal,
    'free nominal shape',
  );
  check(
    _$UnionsWrappedShape(supplement).result.kind == HostTypeKind.map,
    'free wrapped shape',
  );
  check(_$UnionsLaterShape(supplement).isAsync, 'free async shape');
  check(
    _$UnionsModuleContainersShape(moduleSupplement).result.kind ==
        HostTypeKind.union,
    'module container shape',
  );
  check(
    _$UnionsModuleNominalShape(moduleSupplement).result.kind ==
        HostTypeKind.nominal,
    'module nominal shape',
  );
  check(
    _$UnionsModuleWrappedShape(moduleSupplement).result.kind ==
        HostTypeKind.map,
    'module wrapped shape',
  );
  check(
    _$UnionsModuleLaterShape(moduleSupplement).isAsync,
    'module async shape',
  );
  for (final name in declarations.keys) {
    check(
      declarations[name]!.shape.result.kind ==
          module.functions[name]!.shape.result.kind,
      'module kind $name',
    );
  }
  check(
    _$UnionsModuleNullableShape.parameters.first.type.kind ==
        HostTypeKind.nullable,
    'module nullable shape',
  );
  try {
    HostTypes.union([]);
    throw StateError('empty union must fail');
  } on InvalidHostDeclaration {
    print(
      'PASS: unions, nullable arms, nominal codecs, defaults, and module declarations',
    );
  }
}
