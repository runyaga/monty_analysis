import 'dart:io';
import 'dart:typed_data';

import 'package:dart_monty/dart_monty.dart';

part 'probe.g.dart';
part 'surface.g.dart';
part 'module.g.dart';
part 'defaults.g.dart';
part 'defaults_module.g.dart';
part 'types.g.dart';
part 'types_module.g.dart';
part 'unions.g.dart';
part 'unions_module.g.dart';

final class PythonStubs {
  const PythonStubs();
}

@PythonStubs()
const free = 'def free_order(first: int, second: int) -> int: ...';

final class Token {
  const Token(this.value);
  final String value;
}

final class TokenCodec implements HostCodec<Token, MontyValue> {
  @override
  MontyValue encode(Token value) => MontyString(value.value);
  @override
  Token decode(MontyValue value) => Token((value as MontyString).value);
}

ExternalModule manualRuntime() => ExternalModule.declared(
  'runtime',
  functions: [
    HostSignature.parameter(
          const HostParameter.positionalOrKeyword('first', HostTypes.intValue),
        )
        .and(
          const HostParameter.positionalOrKeyword('second', HostTypes.intValue),
        )
        .returns(HostTypes.intValue)
        .bindSync('order', (_, args) => args.$1 * 10 + args.$2),
    HostSignature.parameter(
      HostParameter.positionalOnly(
        'value',
        HostTypes.intValue,
        defaultValue: HostDefault<int>.value(7),
      ),
    ).returns(HostTypes.intValue).bindSync('defaults', (_, value) => value),
    HostSignature.parameter(
          const HostParameter.positionalOnly('first', HostTypes.intValue),
        )
        .varArgs('items', HostTypes.intValue)
        .and(const HostParameter.keywordOnly('flag', HostTypes.boolean))
        .varKeywords('options', HostTypes.intValue)
        .returns(HostTypes.intValue)
        .bindSync('collect', (_, args) {
          final (((first, items), flag), options) = args;
          return first +
              items.fold<int>(0, (a, b) => a + b) +
              options.values.fold<int>(0, (a, b) => a + b) +
              (flag ? 1 : 0);
        }),
    HostSignature.parameter(
          HostParameter.positionalOrKeyword(
            'value',
            HostTypes.union([HostTypes.intValue, HostTypes.string]),
          ),
        )
        .returns(HostTypes.union([HostTypes.intValue, HostTypes.string]))
        .bindSync('union', (_, value) => value),
    HostSignature.parameter(
          HostParameter.keywordOnly(
            'value',
            HostTypes.omittable(HostTypes.nullable(HostTypes.intValue)),
          ),
        )
        .returns(HostTypes.boolean)
        .bindSync('omitted', (_, value) => value.isPresent),
  ],
);

ExternalModule manualNominal(TokenCodec codec) {
  final type = HostTypes.nominal<Token, MontyValue>(
    'nominal.Token',
    payload: HostTypes.any,
    codec: codec,
    codecId: 'nominal.Token',
    codecVersion: 1,
  );
  return ExternalModule.declared(
    'nominal',
    functions: [
      HostSignature.empty()
          .returns(type)
          .bindSync('create', (_, _) => const Token('token')),
      HostSignature.parameter(HostParameter.positionalOrKeyword('value', type))
          .returns(HostTypes.string)
          .bindSync('read', (_, value) => value.value),
    ],
  );
}

Future<void> main() async {
  final worker = Platform.environment['DART_MONTY_WORKER'];
  final library =
      worker != null && ['.dylib', '.so', '.dll'].any(worker.endsWith);
  final codec = TokenCodec();
  final freeBindings = _$freeFunctions(
    $freeOrder: (_, args) => args.first * 10 + args.second,
  );
  final generated = _$runtimeModule(
    $order: (call, args) {
      if (call.invocationId.isEmpty) throw StateError('missing invocation ID');
      return args.first * 10 + args.second;
    },
    $defaults: (_, args) => args.value,
    $collect: (_, args) =>
        args.first +
        args.items.fold<int>(0, (a, b) => a + b) +
        args.options.values.fold<int>(0, (a, b) => a + b) +
        (args.flag ? 1 : 0),
    $union: (_, args) => args.value,
    $omitted: (_, args) => args.value.isPresent,
  );
  final nominal = _$nominalModule(
    supplement: _$NominalSupplement(codec: codec),
    $create: (_, _) => const Token('token'),
    $read: (_, args) => args.value.value,
  );
  const script = '''
import runtime
import nominal
assert runtime.order(2, 7) == 27
assert runtime.order(7, 2) == 72
assert runtime.defaults() == 7
assert runtime.defaults(9) == 9
assert runtime.collect(1, 2, 3, flag=True, extra=4) == 11
assert runtime.union('text') == 'text'
assert runtime.union(3) == 3
assert runtime.omitted() == False
assert runtime.omitted(value=None) == True
assert nominal.read(nominal.create()) == 'token'
42
''';
  await Monty.withPool(
    (pool) async {
      for (final modules in [
        [generated, nominal],
        [manualRuntime(), manualNominal(codec)],
      ]) {
        await pool.withSession(
          (session) async {
            final result = await session.feedRun(script);
            if (result != const MontyInt(42)) throw StateError('$result');
          },
          limits: const ResourceLimits(maxTurnDuration: Duration(seconds: 5)),
          hostBindings: HostBindings(modules: modules),
        );
      }
      await pool.withSession(
        (session) async {
          final result = await session.feedRun('free_order(2, 7)');
          if (result != const MontyInt(27)) throw StateError('$result');
        },
        limits: const ResourceLimits(maxTurnDuration: Duration(seconds: 5)),
        hostBindings: freeBindings,
      );
    },
    maxProcesses: 1,
    workerLocation: worker,
    backend: library ? MontyBackend.ffi : MontyBackend.process,
  );
  print(
    'PASS: generated and hand-written modules invoke every declared function',
  );
}
