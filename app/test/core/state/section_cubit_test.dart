import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/core/state/section.dart';
import 'package:app/core/state/section_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

class _Cubit extends SectionCubit<int> {
  _Cubit(this.next);

  Future<int> Function() next;
  int calls = 0;

  @override
  Future<int> fetch() {
    calls++;
    return next();
  }

  void write(int value) => put(state.loaded(value));
}

Future<List<Section<int>>> _record(
  _Cubit cubit,
  Future<void> Function() act,
) async {
  final seen = <Section<int>>[];
  final sub = cubit.stream.listen(seen.add);
  await act();
  await Future<void>.delayed(Duration.zero);
  await sub.cancel();
  return seen;
}

void main() {
  test('load: загрузка, затем данные', () async {
    final c = _Cubit(() async => 7);
    expect(c.state, const Section<int>.loading());
    final seen = await _record(c, c.load);
    // начальное состояние уже «загрузка», повторно оно не излучается
    expect(seen, [const Section<int>(data: 7)]);
    await c.close();
  });

  test('refresh оставляет прежние данные, пока идёт запрос', () async {
    final gate = Completer<int>();
    final c = _Cubit(() async => 1);
    await c.load();
    c.next = () => gate.future;
    final run = c.refresh();
    expect(c.state, const Section<int>(data: 1, loading: true));
    gate.complete(2);
    await run;
    expect(c.state, const Section<int>(data: 2));
    await c.close();
  });

  test('сбой сети: данные остаются, причина по classifyFailure', () async {
    final c = _Cubit(() async => 1);
    await c.load();
    c.next = () async => throw const ApiNetworkError();
    await c.refresh();
    expect(
      c.state,
      const Section<int>(data: 1, failure: SectionFailure.network),
    );
    await c.close();
  });

  test('429 у секции без квоты это обычный отказ сервера', () async {
    final c = _Cubit(
      () async => throw const ApiRateLimited(retryAfterSeconds: 5),
    );
    await c.load();
    expect(c.state.failure, SectionFailure.server);
    await c.close();
  });

  test('ApiAccessClosed не рисует ошибку и снимает загрузку', () async {
    final c = _Cubit(() async => throw const ApiUnauthorized());
    await c.load();
    expect(c.state.isIdle, isTrue);
    expect(c.state.failure, isNull);
    await c.close();
  });

  test('закрытый cubit запросов не делает и состояний не излучает', () async {
    final c = _Cubit(() async => 1);
    await c.close();
    await c.load();
    await c.refresh();
    expect(c.calls, 0);
  });

  test('ответ после close не излучается и не падает', () async {
    final gate = Completer<int>();
    final c = _Cubit(() => gate.future);
    final run = c.load();
    await c.close();
    gate.complete(3);
    await run;
  });

  test('одинаковое состояние не излучается повторно', () async {
    final c = _Cubit(() async => 1);
    await c.load();
    final seen = await _record(c, () async => c.write(1));
    expect(seen, isEmpty);
    await c.close();
  });
}
