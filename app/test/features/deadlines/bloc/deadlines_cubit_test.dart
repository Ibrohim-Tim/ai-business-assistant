import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/core/state/section.dart';
import 'package:app/features/deadlines/bloc/deadlines_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/deadlines_fixture.dart';

void main() {
  late DeadlinesFixture f;
  late DeadlinesCubit cubit;
  setUp(() {
    f = DeadlinesFixture();
    cubit = DeadlinesCubit(api: f.api);
  });
  tearDown(() => cubit.close());

  test('начальное состояние — загрузка без данных', () {
    expect(cubit.state.loading, isTrue);
    expect(cubit.state.data, isNull);
    expect(cubit.state.failure, isNull);
  });

  test('load: данные приходят, загрузка снимается', () async {
    await cubit.load();
    expect(cubit.state.loading, isFalse);
    expect(cubit.state.data, sampleDeadlines());
    expect(cubit.state.failure, isNull);
    expect(f.calls, 1);
  });

  test('пока цикл идёт, повторный вызов не создаёт нового запроса', () async {
    final gate = Completer<void>();
    when(f.api.deadlines).thenAnswer((_) async {
      await gate.future;
      return sampleDeadlines();
    });
    final a = cubit.load();
    final b = cubit.refresh();
    expect(identical(a, b) || a == b, isTrue);
    gate.complete();
    await Future.wait([a, b]);
    expect(f.calls, 1);
  });

  test('после завершения цикла refresh запускает новый запрос', () async {
    await cubit.load();
    await cubit.refresh();
    expect(f.calls, 2);
  });

  group('ошибки: понятный тип, текстов ответа нет', () {
    final cases = <String, (Object, SectionFailure)>{
      'нет сети': (const ApiNetworkError(), SectionFailure.network),
      'таймаут': (const ApiTimeout(), SectionFailure.timeout),
      '500': (const ApiServerError(500), SectionFailure.server),
      '429 у отчёта — обычный отказ сервера, не «квота»': (
        const ApiRateLimited(),
        SectionFailure.server,
      ),
      '4xx': (const ApiRejected(400), SectionFailure.server),
      'тело вне контракта': (
        const ApiBadResponse(),
        SectionFailure.badResponse,
      ),
      'непредвиденное': (StateError('x'), SectionFailure.unexpected),
    };
    cases.forEach((name, spec) {
      test(name, () async {
        f.throws(spec.$1);
        await cubit.load();
        expect(cubit.state.failure, spec.$2);
        expect(cubit.state.loading, isFalse);
        expect(cubit.state.data, isNull);
      });
    });
  });

  test(
    '401: состояния не рисуются, секция просто перестаёт грузиться',
    () async {
      f.throws(const ApiUnauthorized());
      await cubit.load();
      expect(cubit.state.isIdle, isTrue);
      expect(cubit.state.failure, isNull);
    },
  );

  test(
    'неудачное обновление оставляет прежние данные и сообщает об ошибке',
    () async {
      await cubit.load();
      f.throws(const ApiNetworkError());
      await cubit.refresh();
      expect(cubit.state.data, sampleDeadlines());
      expect(cubit.state.failure, SectionFailure.network);
    },
  );

  test('удачный повтор снимает ошибку', () async {
    f.throws(const ApiServerError(503));
    await cubit.load();
    f.returns(sampleDeadlines());
    await cubit.load();
    expect(cubit.state.failure, isNull);
    expect(cubit.state.data, sampleDeadlines());
  });

  test('после close запросов и состояний нет', () async {
    final states = <Object>[];
    final sub = cubit.stream.listen(states.add);
    await cubit.close();
    await cubit.load();
    await sub.cancel();
    verifyNever(f.api.deadlines);
    expect(states, isEmpty);
  });
}
