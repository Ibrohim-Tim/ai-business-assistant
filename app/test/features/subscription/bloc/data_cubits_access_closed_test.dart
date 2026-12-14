import 'dart:io';

import 'package:app/core/network/api_error.dart';
import 'package:app/features/deadlines/bloc/deadlines_cubit.dart';
import 'package:app/features/overview/bloc/overview_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/deadlines_fixture.dart';
import '../../../support/overview_fixture.dart';

// Закрытие доступа (401, 403 subscription_inactive, 503 subscription_unavailable): Cubit данных не рисует ошибку (экран
// уже уходит), секция останавливается, данные в ней не меняются. Любой новый Cubit с `classifyFailure` обязан ловить
// `ApiAccessClosed` (страж ниже).

const List<ApiAccessClosed> closing = [
  ApiUnauthorized(),
  ApiSubscriptionInactive(),
  ApiSubscriptionUnavailable(),
];

void main() {
  group('«Обзор»', () {
    for (final error in closing) {
      test(
        '$error у карточки и баланса: секции пусты и не грузятся, ошибок нет',
        () async {
          final f = OverviewFixture()
            ..insightThrows(error)
            ..balanceThrows(error)
            ..highlightsThrows(error);
          final cubit = OverviewCubit(api: f.api);
          addTearDown(cubit.close);
          await cubit.load();
          expect(cubit.state.insight.isIdle, isTrue);
          expect(cubit.state.balance.isIdle, isTrue);
          expect(cubit.state.highlights.isIdle, isTrue);
          expect(cubit.state.insight.failure, isNull);
          expect(cubit.state.balance.failure, isNull);
          expect(cubit.state.highlights.failure, isNull);
        },
      );

      test(
        '$error при обновлении не стирает показанное и не рисует ошибку',
        () async {
          final f = OverviewFixture();
          final cubit = OverviewCubit(api: f.api);
          addTearDown(cubit.close);
          await cubit.load();
          final shown = cubit.state;
          f
            ..insightThrows(error)
            ..balanceThrows(error)
            ..highlightsThrows(error);
          await cubit.refresh();
          expect(cubit.state.highlights.data, shown.highlights.data);
          expect(cubit.state.highlights.failure, isNull);
          expect(cubit.state.highlights.loading, isFalse);
          expect(cubit.state.insight.data, shown.insight.data);
          expect(cubit.state.balance.data, shown.balance.data);
          expect(cubit.state.insight.failure, isNull);
          expect(cubit.state.balance.failure, isNull);
          expect(cubit.state.insight.loading, isFalse);
          expect(cubit.state.balance.loading, isFalse);
        },
      );
    }

    test('обычные ошибки по-прежнему рисуются: 500 у баланса', () async {
      final f = OverviewFixture()..balanceThrows(const ApiServerError(500));
      final cubit = OverviewCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.balance.failure, isNotNull);
    });
  });

  group('«Сроки»', () {
    for (final error in closing) {
      test('$error: секция пуста, не грузится, ошибки нет', () async {
        final f = DeadlinesFixture()..throws(error);
        final cubit = DeadlinesCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        expect(cubit.state.isIdle, isTrue);
        expect(cubit.state.failure, isNull);
      });

      test('$error при обновлении оставляет показанное без ошибки', () async {
        final f = DeadlinesFixture();
        final cubit = DeadlinesCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        final shown = cubit.state.data;
        f.throws(error);
        await cubit.refresh();
        expect(cubit.state.data, shown);
        expect(cubit.state.failure, isNull);
        expect(cubit.state.loading, isFalse);
      });
    }
  });

  group('страж: каждый Cubit данных ловит ApiAccessClosed', () {
    final cubits = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where(
          (f) => f.path.endsWith('_cubit.dart') && f.path.contains('/bloc/'),
        )
        .toList();

    test('Cubit найдены (контроль самого стража)', () {
      final names = cubits.map((f) => f.uri.pathSegments.last).toSet();
      expect(
        names,
        containsAll([
          'overview_cubit.dart',
          'deadlines_cubit.dart',
          'chat_cubit.dart',
          'auth_cubit.dart',
        ]),
      );
    });

    for (final file in cubits) {
      final name = file.uri.pathSegments.last;
      if (name == 'auth_cubit.dart') {
        continue; // сама сессия: ловит и разбирает ответы отдельно
      }
      test('$name: запросы данных не рисуют ошибку при закрытии доступа', () {
        final source = file.readAsStringSync();
        if (RegExp(r'classify\w*Failure\(').hasMatch(source)) {
          expect(
            source.contains('on ApiAccessClosed'),
            isTrue,
            reason:
                '$name классифицирует ошибки данных, но не ловит ApiAccessClosed: при 403/503 подписки мелькнула бы ошибка',
          );
          expect(
            source.indexOf('on ApiAccessClosed'),
            lessThan(source.indexOf('on Object')),
            reason:
                '$name: ApiAccessClosed должен идти раньше общего on Object',
          );
        }
      });
    }

    test('все запросы приложения к защищённым путям перечислены (страж новых запросов)', () {
      final paths = <String>{};
      for (final f in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        for (final m in RegExp(
          r"'(/v1/[a-z0-9/_-]+)'",
        ).allMatches(f.readAsStringSync())) {
          paths.add(m[1]!);
        }
      }
      expect(
        paths,
        protectedDataPaths.union({
          '/v1/auth/activate',
          '/v1/auth/logout',
          '/v1/me',
          '/v1/me/consents',
        }),
      );
    });
  });
}

/// Защищённые замком подписки пути, к которым приложение обращается сейчас. Новый запрос данных сначала добавляется сюда
/// (и получает проверку реакции в `subscription_flow_test.dart`), иначе страж выше падает.
const Set<String> protectedDataPaths = {
  '/v1/charts/series',
  '/v1/reports/balance',
  '/v1/reports/deadlines',
  '/v1/assistant/daily-insight',
  '/v1/assistant/highlights',
  '/v1/assistant/chat',
  '/v1/reports/expenses/overview',
  '/v1/reports/expenses/category',
  '/v1/reports/expenses/review',
  '/v1/expenses/category',
  '/v1/control/findings',
  '/v1/control/finding',
  '/v1/control/status',
  '/v1/control/quality',
  '/v1/control/summary',
  '/v1/me/consents/cloud_llm', // выдача согласия (отзыв доступен по токену)
  '/v1/me/settings',
  '/v1/debts',
  '/v1/forecast',
  '/v1/money/flow',
  '/v1/tax/overview',
  '/v1/messages',
  '/v1/tax/usn',
  '/v1/tax/calendar',
  '/v1/dimensions',
  '/v1/stores/overview',
  '/v1/stores/store',
  '/v1/stores/employees',
  '/v1/debts/counterparty',
  '/v1/debts/term',
};
