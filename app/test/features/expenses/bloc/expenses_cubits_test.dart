import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/core/state/section.dart';
import 'package:app/features/expenses/bloc/category_cubit.dart';
import 'package:app/features/expenses/bloc/expenses_cubit.dart';
import 'package:app/features/expenses/bloc/review_cubit.dart';
import 'package:app/features/expenses/data/expenses_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/expenses_fixture.dart';
import '../../subscription/bloc/data_cubits_access_closed_test.dart'
    show closing;

// Cubit экранов «Расходы»: загрузка, переключатели, устаревшие ответы, закрытие доступа (401, 403 и 503 подписки состояния не
// рисуют), ошибки, назначение категории.

void main() {
  group('ExpensesCubit', () {
    test('загрузка: данные в секции, диапазон по умолчанию «месяц»', () async {
      final f = ExpensesFixture();
      final cubit = ExpensesCubit(api: f.api);
      addTearDown(cubit.close);
      expect(cubit.state.section.loading, isTrue);
      await cubit.load();
      expect(cubit.state.range, ExpensesRange.month);
      expect(cubit.state.section.data, sampleOverview());
      expect(cubit.state.section.loading, isFalse);
    });

    test(
      'смена диапазона убирает данные прежнего и просит новый диапазон',
      () async {
        final f = ExpensesFixture();
        final cubit = ExpensesCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        final never = Completer<ExpensesOverview>();
        when(
          () =>
              f.api.overview(ExpensesRange.year, period: any(named: 'period')),
        ).thenAnswer((_) => never.future);
        unawaited(cubit.selectRange(ExpensesRange.year));
        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.range, ExpensesRange.year);
        expect(
          cubit.state.section.data,
          isNull,
          reason: 'данные месяца не показываются под заголовком «Год»',
        );
        expect(cubit.state.section.loading, isTrue);
      },
    );

    test('ответ на прежний диапазон, пришедший позже, отбрасывается', () async {
      final f = ExpensesFixture();
      final year = Completer<ExpensesOverview>();
      when(
        () => f.api.overview(ExpensesRange.year, period: any(named: 'period')),
      ).thenAnswer((_) => year.future);
      final cubit = ExpensesCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      unawaited(cubit.selectRange(ExpensesRange.year));
      await Future<void>.delayed(Duration.zero);
      await cubit.selectRange(
        ExpensesRange.month,
      ); // быстро вернулись на «месяц»
      final shown = cubit.state.section.data;
      expect(shown, isNotNull);
      year.complete(
        ExpensesOverview.fromJson({
          ...overviewJson(),
          'period_label': '2026 год',
        }),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.range, ExpensesRange.month);
      expect(
        cubit.state.section.data,
        shown,
        reason: 'поздний ответ «года» не должен перекрыть месяц',
      );
    });

    test('повторный выбор того же диапазона новый запрос не создаёт', () async {
      final f = ExpensesFixture();
      final cubit = ExpensesCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      clearInteractions(f.api);
      await cubit.selectRange(ExpensesRange.month);
      verifyNever(() => f.api.overview(any(), period: any(named: 'period')));
    });

    for (final error in closing) {
      test('$error: секция пуста, не грузится, ошибки нет', () async {
        final f = ExpensesFixture()..overviewThrows(error);
        final cubit = ExpensesCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        expect(cubit.state.section.isIdle, isTrue);
      });

      test('$error при обновлении оставляет показанное без ошибки', () async {
        final f = ExpensesFixture();
        final cubit = ExpensesCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        final shown = cubit.state.section.data;
        f.overviewThrows(error);
        await cubit.refresh();
        expect(cubit.state.section.data, shown);
        expect(cubit.state.section.failure, isNull);
        expect(cubit.state.section.loading, isFalse);
      });
    }

    test(
      'обычная ошибка при обновлении: данные остаются, ошибка рисуется',
      () async {
        final f = ExpensesFixture();
        final cubit = ExpensesCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        f.overviewThrows(const ApiServerError(500));
        await cubit.refresh();
        expect(cubit.state.section.data, isNotNull);
        expect(cubit.state.section.failure, SectionFailure.server);
      },
    );
  });

  group('CategoryCubit', () {
    CategoryCubit make(ExpensesFixture f) => CategoryCubit(
      api: f.api,
      name: 'Аренда',
      range: ExpensesRange.month,
      period: '2026-09',
    );

    test(
      'загрузка просит статью, диапазон, период и разбивку по поставщикам',
      () async {
        final f = ExpensesFixture();
        final cubit = make(f);
        addTearDown(cubit.close);
        await cubit.load();
        verify(
          () => f.api.category(
            'Аренда',
            range: ExpensesRange.month,
            period: '2026-09',
            by: ExpensesBreakdown.suppliers,
          ),
        ).called(1);
        expect(cubit.state.section.data?.name, 'Аренда');
      },
    );

    test(
      'смена разбивки: новый запрос, прежние данные остаются под индикатором',
      () async {
        final f = ExpensesFixture();
        final cubit = make(f);
        addTearDown(cubit.close);
        await cubit.load();
        await cubit.selectBreakdown(ExpensesBreakdown.payments);
        verify(
          () => f.api.category(
            'Аренда',
            range: ExpensesRange.month,
            period: '2026-09',
            by: ExpensesBreakdown.payments,
          ),
        ).called(1);
        expect(cubit.state.by, ExpensesBreakdown.payments);
        expect(cubit.state.section.data?.payments, isNotEmpty);
      },
    );

    for (final error in closing) {
      test('$error: секция пуста, ошибки нет', () async {
        final f = ExpensesFixture()..categoryThrows(error);
        final cubit = make(f);
        addTearDown(cubit.close);
        await cubit.load();
        expect(cubit.state.section.isIdle, isTrue);
      });
    }

    test('обычная ошибка: сбой секции', () async {
      final f = ExpensesFixture()..categoryThrows(const ApiNetworkError());
      final cubit = make(f);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.section.failure, SectionFailure.network);
    });
  });

  group('ReviewCubit', () {
    test('загрузка: платежи и статьи для выбора', () async {
      final f = ExpensesFixture();
      final cubit = ReviewCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.data?.items.length, 2);
      expect(cubit.state.data?.categories, ['Аренда', 'Закупки', 'Реклама']);
    });

    test('назначение: сохранено, список читается заново с начала', () async {
      final f = ExpensesFixture();
      final cubit = ReviewCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      final r = await cubit.assign('u0', 'Аренда', remember: true);
      expect(r, AssignResult.saved);
      verify(() => f.api.assign('u0', 'Аренда', remember: true)).called(1);
      verify(() => f.api.review(offset: 0)).called(2);
    });

    test('сбой записи: список не перечитывается, платёж остаётся', () async {
      final f = ExpensesFixture();
      final cubit = ReviewCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      f.assignThrows(const ApiServerError(500));
      expect(
        await cubit.assign('u0', 'Аренда', remember: false),
        AssignResult.failed,
      );
      verify(() => f.api.review(offset: 0)).called(1);
      expect(cubit.state.data?.items.length, 2);
    });

    for (final error in closing) {
      test('$error при записи: экран уходит, ошибка не рисуется', () async {
        final f = ExpensesFixture()..assignThrows(error);
        final cubit = ReviewCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        expect(
          await cubit.assign('u0', 'Аренда', remember: false),
          AssignResult.closed,
        );
        expect(cubit.state.failure, isNull);
      });

      test('$error при чтении: секция пуста', () async {
        final f = ExpensesFixture()..reviewThrows(error);
        final cubit = ReviewCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        expect(cubit.state.isIdle, isTrue);
      });
    }

    test('«Показать ещё»: следующая страница добавляется, на последней ничего не делает', () async {
      final f = ExpensesFixture()
        ..reviewReturns(
          ExpenseReview.fromJson({...reviewJson(count: 2), 'total_count': 3}),
        );
      final cubit = ReviewCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      when(() => f.api.review(offset: 2)).thenAnswer(
        (_) async => ExpenseReview.fromJson({
          ...reviewJson(count: 1),
          'total_count': 3,
          'items': [
            {
              'key': 'u9',
              'date': '2026-08-01',
              'counterparty': 'Поставщик 009',
              'doc_kind': 'Документ',
              'amount_kopecks': 100,
            },
          ],
        }),
      );
      await cubit.loadMore();
      expect(cubit.state.data?.items.map((e) => e.key), ['u0', 'u1', 'u9']);
      clearInteractions(f.api);
      await cubit.loadMore();
      verifyNever(() => f.api.review(offset: any(named: 'offset')));
    });
  });
}
