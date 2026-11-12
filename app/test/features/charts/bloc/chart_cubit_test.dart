import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/core/state/section.dart';
import 'package:app/features/charts/bloc/chart_cubit.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/charts_fixture.dart';

// Cubit одной карточки: загрузка / данные / ошибка независимы, после закрытия доступа ошибка не рисуется, период меняется без
// старых данных, запоздавший ответ на прежний период отбрасывается.

class Calls {
  final List<int> months = [];
}

void main() {
  test('первое состояние — загрузка; после load данные', () async {
    final f = ChartsFixture();
    final c = ChartCubit<BalanceChart>(loader: (m) => f.api.balance(months: m));
    addTearDown(c.close);
    expect(c.state.loading, isTrue);
    expect(c.state.data, isNull);
    await c.load();
    expect(c.state.data, sampleBalance());
    expect(c.state.loading, isFalse);
    expect(c.state.failure, isNull);
  });

  test('ошибка без данных: failure, загрузки нет, данных нет', () async {
    final f = ChartsFixture()..balanceThrows(const ApiServerError(500));
    final c = ChartCubit<BalanceChart>(loader: (m) => f.api.balance(months: m));
    addTearDown(c.close);
    await c.load();
    expect(c.state.failure, SectionFailure.server);
    expect(c.state.data, isNull);
    expect(c.state.loading, isFalse);
  });

  test('виды ошибок: нет сети, таймаут, плохой ответ', () async {
    final cases = <Object, SectionFailure>{
      const ApiNetworkError(): SectionFailure.network,
      const ApiTimeout(): SectionFailure.timeout,
      const ApiBadResponse(): SectionFailure.badResponse,
      const ApiServerError(502): SectionFailure.server,
      StateError('x'): SectionFailure.unexpected,
    };
    for (final e in cases.entries) {
      final f = ChartsFixture()..balanceThrows(e.key);
      final c = ChartCubit<BalanceChart>(
        loader: (m) => f.api.balance(months: m),
      );
      await c.load();
      expect(c.state.failure, e.value, reason: '${e.key}');
      await c.close();
    }
  });

  test(
    'обновление, не удавшееся после успеха: данные остаются, ошибка рядом',
    () async {
      final f = ChartsFixture();
      final c = ChartCubit<BalanceChart>(
        loader: (m) => f.api.balance(months: m),
      );
      addTearDown(c.close);
      await c.load();
      final shown = c.state.data;
      f.balanceThrows(const ApiNetworkError());
      await c.refresh();
      expect(c.state.data, shown);
      expect(c.state.failure, SectionFailure.network);
      f.returnsBalance(
        sampleBalance(values: [100, 200, 300, 400, 500, 600], balance: 600),
      );
      await c.refresh();
      expect(c.state.failure, isNull);
      expect(c.state.data!.balanceKopecks, 600);
    },
  );

  test('повторный load во время загрузки новых запросов не создаёт', () async {
    final gate = Completer<BalanceChart>();
    var calls = 0;
    final c = ChartCubit<BalanceChart>(
      loader: (_) {
        calls++;
        return gate.future;
      },
    );
    addTearDown(c.close);
    final a = c.load();
    final b = c.refresh();
    expect(calls, 1);
    gate.complete(sampleBalance());
    await Future.wait([a, b]);
    expect(calls, 1);
  });

  for (final error in const [
    ApiUnauthorized(),
    ApiSubscriptionInactive(),
    ApiSubscriptionUnavailable(),
  ]) {
    test('$error: секция пуста, не грузится, ошибки нет', () async {
      final f = ChartsFixture()..balanceThrows(error);
      final c = ChartCubit<BalanceChart>(
        loader: (m) => f.api.balance(months: m),
      );
      addTearDown(c.close);
      await c.load();
      expect(c.state.isIdle, isTrue);
      expect(c.state.failure, isNull);
    });

    test('$error при обновлении оставляет показанное без ошибки', () async {
      final f = ChartsFixture();
      final c = ChartCubit<BalanceChart>(
        loader: (m) => f.api.balance(months: m),
      );
      addTearDown(c.close);
      await c.load();
      final shown = c.state.data;
      f.balanceThrows(error);
      await c.refresh();
      expect(c.state.data, shown);
      expect(c.state.failure, isNull);
      expect(c.state.loading, isFalse);
    });
  }

  test('обычная 403 (другое тело) — обычная ошибка карточки', () async {
    final f = ChartsFixture()..balanceThrows(const ApiRejected(403));
    final c = ChartCubit<BalanceChart>(loader: (m) => f.api.balance(months: m));
    addTearDown(c.close);
    await c.load();
    expect(c.state.failure, SectionFailure.server);
  });

  group('период', () {
    test('по умолчанию 6; setMonths запрашивает новый период и сразу убирает прежние данные', () async {
      final seen = Calls();
      final gate = Completer<BalanceChart>();
      final c = ChartCubit<BalanceChart>(
        loader: (m) {
          seen.months.add(m);
          return m == 6 ? Future.value(sampleBalance()) : gate.future;
        },
      );
      addTearDown(c.close);
      expect(c.months, 6);
      await c.load();
      expect(c.state.data, isNotNull);
      final run = c.setMonths(12);
      expect(c.months, 12);
      expect(
        c.state.data,
        isNull,
        reason: 'данные другого периода не показываются',
      );
      expect(c.state.loading, isTrue);
      gate.complete(sampleBalance(values: [1, 2]));
      await run;
      expect(seen.months, [6, 12]);
      expect(c.state.data!.points.length, 2);
    });

    test('тот же период — запроса нет', () async {
      final seen = Calls();
      final c = ChartCubit<BalanceChart>(
        loader: (m) async {
          seen.months.add(m);
          return sampleBalance();
        },
      );
      addTearDown(c.close);
      await c.load();
      await c.setMonths(6);
      expect(seen.months, [6]);
    });

    test('запоздавший ответ на прежний период не затирает новый', () async {
      final slow = Completer<BalanceChart>();
      final c = ChartCubit<BalanceChart>(
        loader: (m) => m == 6
            ? slow.future
            : Future.value(sampleBalance(values: [7, 8, 9])),
      );
      addTearDown(c.close);
      final first = c.load();
      await c.setMonths(3);
      expect(c.state.data!.points.length, 3);
      slow.complete(sampleBalance());
      await first;
      expect(
        c.state.data!.points.length,
        3,
        reason: 'ответ на 6 месяцев отброшен',
      );
      expect(c.months, 3);
    });

    test('ошибка прежнего периода после смены не рисуется', () async {
      final slow = Completer<BalanceChart>();
      final c = ChartCubit<BalanceChart>(
        loader: (m) => m == 6 ? slow.future : Future.value(sampleBalance()),
      );
      addTearDown(c.close);
      final first = c.load();
      await c.setMonths(12);
      slow.completeError(const ApiServerError(500));
      await first;
      expect(c.state.failure, isNull);
      expect(c.state.data, isNotNull);
    });

    test(
      'закрытие доступа для прежнего периода после смены состояния не меняет',
      () async {
        final slow = Completer<BalanceChart>();
        final c = ChartCubit<BalanceChart>(
          loader: (m) => m == 6 ? slow.future : Future.value(sampleBalance()),
        );
        addTearDown(c.close);
        final first = c.load();
        await c.setMonths(12);
        slow.completeError(const ApiSubscriptionInactive());
        await first;
        expect(c.state.data, isNotNull);
      },
    );

    test(
      'закрытие доступа для прежнего периода не останавливает загрузку нового',
      () async {
        final slow = Completer<BalanceChart>();
        final next = Completer<BalanceChart>();
        final c = ChartCubit<BalanceChart>(
          loader: (m) => m == 6 ? slow.future : next.future,
        );
        addTearDown(c.close);
        final first = c.load();
        final second = c.setMonths(12);
        slow.completeError(const ApiSubscriptionInactive());
        await first;
        expect(c.state.loading, isTrue, reason: 'новый период ещё грузится');
        next.complete(sampleBalance());
        await second;
        expect(c.state.loading, isFalse);
        expect(c.state.data, sampleBalance());
      },
    );

    test('завершение запроса прежнего периода не открывает дорогу второму запросу нового', () async {
      final slow = Completer<BalanceChart>();
      final next = Completer<BalanceChart>();
      final calls = Calls();
      final c = ChartCubit<BalanceChart>(
        loader: (m) {
          calls.months.add(m);
          return m == 6 ? slow.future : next.future;
        },
      );
      addTearDown(c.close);
      final first = c.load();
      final second = c.setMonths(12);
      slow.complete(sampleBalance());
      await first;
      final again = c.refresh();
      expect(calls.months, [6, 12], reason: 'запрос за 12 месяцев один');
      next.complete(sampleBalance());
      await Future.wait([second, again]);
      expect(calls.months, [6, 12]);
    });

    test('после смены периода и ошибки: ошибка без старых данных, «Повторить» берёт новый период', () async {
      final seen = Calls();
      var fail = true;
      final c = ChartCubit<BalanceChart>(
        loader: (m) async {
          seen.months.add(m);
          if (m == 12 && fail) throw const ApiNetworkError();
          return sampleBalance();
        },
      );
      addTearDown(c.close);
      await c.load();
      await c.setMonths(12);
      expect(c.state.failure, SectionFailure.network);
      expect(c.state.data, isNull);
      fail = false;
      await c.load();
      expect(seen.months.last, 12);
      expect(c.state.data, isNotNull);
    });
  });

  test(
    '429 у карточки — обычная ошибка сервера (у графиков квоты нет)',
    () async {
      final f = ChartsFixture()..balanceThrows(const ApiRateLimited());
      final c = ChartCubit<BalanceChart>(
        loader: (m) => f.api.balance(months: m),
      );
      addTearDown(c.close);
      await c.load();
      expect(c.state.failure, SectionFailure.server);
    },
  );

  test('после close запросов и состояний нет', () async {
    var calls = 0;
    final c = ChartCubit<BalanceChart>(
      loader: (_) async {
        calls++;
        return sampleBalance();
      },
    );
    await c.close();
    await c.load();
    await c.refresh();
    await c.setMonths(12);
    expect(calls, 0);
  });

  test('карточки независимы: ошибка одной не трогает остальные', () async {
    final f = ChartsFixture()..agingThrows(const ApiServerError(500));
    final balance = ChartCubit<BalanceChart>(
      loader: (m) => f.api.balance(months: m),
    );
    final aging = ChartCubit<AgingChart>(
      loader: (_) => f.api.receivablesAging(),
    );
    final payments = ChartCubit<PaymentsChart>(
      loader: (_) => f.api.payments30d(),
    );
    addTearDown(balance.close);
    addTearDown(aging.close);
    addTearDown(payments.close);
    await Future.wait([balance.load(), aging.load(), payments.load()]);
    expect(aging.state.failure, SectionFailure.server);
    expect(balance.state.data, isNotNull);
    expect(balance.state.failure, isNull);
    expect(payments.state.data, isNotNull);
    expect(payments.state.failure, isNull);
  });
}
