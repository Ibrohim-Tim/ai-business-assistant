import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/core/state/section.dart';
import 'package:app/features/debts/bloc/debts_cubit.dart';
import 'package:app/features/debts/data/debts_api.dart';
import 'package:app/features/debts/data/debts_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/debts_fixture.dart';

void main() {
  late DebtsFixture f;

  DebtsCubit make([DebtSide side = DebtSide.customers]) {
    final c = DebtsCubit(
      api: f.api,
      query: DebtQuery(side: side),
    );
    addTearDown(c.close);
    return c;
  }

  setUp(() => f = DebtsFixture());

  group('список', () {
    test('загрузка: сначала загрузка, потом данные', () async {
      final c = make();
      expect(c.state.section.loading, isTrue);
      await c.load();
      expect(c.state.section.data!.counterpartyCount, 4);
      expect(c.state.section.loading, isFalse);
    });

    test('сбой: ошибка секции, повтор исправляет', () async {
      f.overviewThrows(const ApiNetworkError());
      final c = make();
      await c.load();
      expect(c.state.section.failure, SectionFailure.network);
      f.overviewReturns(overviewJson());
      await c.refresh();
      expect(c.state.section.failure, isNull);
      expect(c.state.section.data, isNotNull);
    });

    test('закрытие доступа: ошибки нет, показанное остаётся', () async {
      final c = make();
      await c.load();
      final shown = c.state.section.data;
      f.overviewThrows(const ApiSubscriptionInactive());
      await c.refresh();
      expect(c.state.section.failure, isNull);
      expect(c.state.section.loading, isFalse);
      expect(c.state.section.data, shown);
    });

    test('ошибка обновления оставляет прежние данные', () async {
      final c = make();
      await c.load();
      f.overviewThrows(const ApiServerError(500));
      await c.refresh();
      expect(c.state.section.data, isNotNull);
      expect(c.state.section.failure, SectionFailure.server);
    });
  });

  group('параметры', () {
    test(
      'смена стороны сбрасывает показанное и грузит другую сторону',
      () async {
        final c = make();
        await c.load();
        final gate = Completer<void>();
        when(
          () => f.api.overview(
            any(),
            limit: any(named: 'limit'),
            offset: any(named: 'offset'),
          ),
        ).thenAnswer((i) async {
          await gate.future;
          return overviewOf(overviewJson(side: 'supplier'));
        });
        final pending = c.setQuery(
          c.state.query.copyWith(side: DebtSide.suppliers),
        );
        expect(
          c.state.section.data,
          isNull,
          reason: 'суммы чужой стороны не мелькают',
        );
        expect(c.state.section.loading, isTrue);
        gate.complete();
        await pending;
        expect(c.state.section.data!.side, DebtSide.suppliers);
      },
    );

    test(
      'смена сортировки и фильтра сохраняет показанное на время загрузки',
      () async {
        final c = make();
        await c.load();
        final pending = c.setQuery(
          c.state.query.copyWith(sort: DebtSort.age, filter: DebtFilter.large),
        );
        expect(c.state.section.data, isNotNull);
        await pending;
        final q = f.queries.last;
        expect(q.sort, DebtSort.age);
        expect(q.filter, DebtFilter.large);
      },
    );

    test('устаревший ответ отбрасывается', () async {
      final c = make();
      final first = Completer<DebtsOverview>();
      var n = 0;
      when(
        () => f.api.overview(
          any(),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
        ),
      ).thenAnswer((_) {
        n++;
        return n == 1
            ? first.future
            : Future.value(overviewOf(overviewJson(total: 7)));
      });
      final a = c.load();
      await c.setQuery(c.state.query.copyWith(text: 'x'));
      first.complete(overviewOf(overviewJson(total: 999)));
      await a;
      expect(c.state.section.data!.totalKopecks, 7);
    });
  });

  group('«Ещё N контрагентов»', () {
    test('добавляет следующую страницу со смещением по показанным', () async {
      f.overviewReturns(overviewJson(more: 2));
      final c = make();
      await c.load();
      expect(c.state.section.data!.items, hasLength(4));
      when(
        () => f.api.overview(
          any(),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
        ),
      ).thenAnswer((i) async {
        expect(i.namedArguments[#offset], 4);
        return overviewOf(
          overviewJson(
            items: [
              itemJson('Покупатель 005', 5),
              itemJson('Покупатель 006', 6),
            ],
            more: 0,
          ),
        );
      });
      await c.showMore();
      expect(c.state.section.data!.items, hasLength(6));
      expect(c.state.section.data!.moreCount, 0);
      expect(c.state.loadingMore, isFalse);
    });

    test(
      'без «ещё» ничего не делает; сбой оставляет страницу и просит повторить',
      () async {
        final c = make();
        await c.load();
        await c.showMore();
        verify(
          () => f.api.overview(
            any(),
            limit: any(named: 'limit'),
            offset: any(named: 'offset'),
          ),
        ).called(1);
        f.overviewReturns(overviewJson(more: 3));
        await c.refresh();
        f.overviewThrows(const ApiNetworkError());
        await c.showMore();
        expect(c.state.moreFailed, isTrue);
        expect(c.state.section.data!.items, hasLength(4));
        expect(c.state.loadingMore, isFalse);
      },
    );

    test('повторное нажатие во время загрузки игнорируется', () async {
      f.overviewReturns(overviewJson(more: 3));
      final c = make();
      await c.load();
      final gate = Completer<DebtsOverview>();
      when(
        () => f.api.overview(
          any(),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
        ),
      ).thenAnswer((_) => gate.future);
      final a = c.showMore();
      await c.showMore();
      gate.complete(overviewOf(overviewJson(more: 0)));
      await a;
      verify(
        () => f.api.overview(
          any(),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
        ),
      ).called(2);
    });
  });

  group('карточка и срок', () {
    DebtCardCubit card() {
      final c = DebtCardCubit(
        api: f.api,
        side: DebtSide.customers,
        name: 'Покупатель 001',
      );
      addTearDown(c.close);
      return c;
    }

    test('загрузка и ошибка', () async {
      final c = card();
      await c.load();
      expect(c.state.data!.counterparty, 'Покупатель 001');
      f.cardThrows(const ApiTimeout());
      await c.refresh();
      expect(c.state.failure, SectionFailure.timeout);
      expect(c.state.data, isNotNull);
    });

    test('срок сохранён: карточка заменена ответом', () async {
      final c = card();
      await c.load();
      expect(await c.setTerm(30), TermResult.saved);
      expect(c.state.data!.termSource, TermSource.counterparty);
      expect(f.terms, [30]);
      expect(await c.setTerm(null), TermResult.saved);
      expect(c.state.data!.termSource, TermSource.client);
      expect(f.terms, [30, null]);
    });

    test('сбой записи: карточка прежняя; закрытие доступа — closed', () async {
      final c = card();
      await c.load();
      final before = c.state.data;
      f.termThrows(const ApiNetworkError());
      expect(await c.setTerm(30), TermResult.failed);
      expect(c.state.data, before);
      f.termThrows(const ApiUnauthorized());
      expect(await c.setTerm(30), TermResult.closed);
    });
  });
}
