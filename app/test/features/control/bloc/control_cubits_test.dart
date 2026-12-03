import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/core/state/section.dart';
import 'package:app/features/control/bloc/control_cubit.dart';
import 'package:app/features/control/data/control_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/control_fixture.dart';
import '../../subscription/bloc/data_cubits_access_closed_test.dart'
    show closing;

// Cubit «Контроля учёта»: загрузка, статусы, устаревшие ответы, закрытие доступа (состояния не рисует), ошибки.

void main() {
  group('ControlListCubit', () {
    test('загрузка и переключатель скрытых', () async {
      final f = ControlFixture();
      final cubit = ControlListCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.section.data?.findings.length, 3);
      expect(cubit.state.showResolved, isFalse);
      verify(() => f.api.findings(includeResolved: false)).called(1);
      await cubit.toggleResolved();
      expect(cubit.state.showResolved, isTrue);
      expect(cubit.state.section.data?.resolved, isNotEmpty);
      verify(() => f.api.findings(includeResolved: true)).called(1);
    });

    test(
      'статус из списка: сохранено — список читается заново; сбой — нет',
      () async {
        final f = ControlFixture();
        final cubit = ControlListCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        expect(
          await cubit.setStatus('k', FindingStatus.open),
          StatusResult.saved,
        );
        verify(() => f.api.findings(includeResolved: false)).called(2);
        clearInteractions(f.api);
        f.statusThrows(const ApiServerError(500));
        expect(
          await cubit.setStatus('k', FindingStatus.open),
          StatusResult.failed,
        );
        verifyNever(
          () => f.api.findings(includeResolved: any(named: 'includeResolved')),
        );
      },
    );

    for (final error in closing) {
      test(
        '$error: секция пуста, ошибки нет; при обновлении показанное остаётся',
        () async {
          final f = ControlFixture();
          final cubit = ControlListCubit(api: f.api);
          addTearDown(cubit.close);
          await cubit.load();
          final shown = cubit.state.section.data;
          f.listThrows(error);
          await cubit.refresh();
          expect(cubit.state.section.data, shown);
          expect(cubit.state.section.failure, isNull);
          expect(cubit.state.section.loading, isFalse);
          final fresh = ControlListCubit(api: f.api);
          addTearDown(fresh.close);
          await fresh.load();
          expect(fresh.state.section.isIdle, isTrue);
          expect(
            await cubit.setStatus('k', FindingStatus.checked),
            StatusResult.saved,
          );
        },
      );

      test(
        '$error при записи статуса: «закрыто», ошибка не рисуется',
        () async {
          final f = ControlFixture()..statusThrows(error);
          final cubit = ControlListCubit(api: f.api);
          addTearDown(cubit.close);
          await cubit.load();
          expect(
            await cubit.setStatus('k', FindingStatus.checked),
            StatusResult.closed,
          );
          expect(cubit.state.section.failure, isNull);
        },
      );
    }

    test('обычная ошибка: данные остаются, ошибка рисуется', () async {
      final f = ControlFixture();
      final cubit = ControlListCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      f.listThrows(const ApiNetworkError());
      await cubit.refresh();
      expect(cubit.state.section.data, isNotNull);
      expect(cubit.state.section.failure, SectionFailure.network);
    });
  });

  group('FindingCubit', () {
    test('загрузка по ключу и смена статуса', () async {
      final f = ControlFixture();
      final cubit = FindingCubit(api: f.api, key: 'a|b|c');
      addTearDown(cubit.close);
      await cubit.load();
      verify(() => f.api.finding('a|b|c')).called(1);
      expect(cubit.state.data?.id, 'cash_accumulates');
      expect(await cubit.setStatus(FindingStatus.hidden), StatusResult.saved);
      verify(() => f.api.setStatus('a|b|c', FindingStatus.hidden)).called(1);
    });

    test('пока запись идёт, вторая не уходит', () async {
      final f = ControlFixture();
      final slow = Completer<void>();
      when(() => f.api.setStatus(any(), any())).thenAnswer((_) => slow.future);
      final cubit = FindingCubit(api: f.api, key: 'k');
      addTearDown(cubit.close);
      await cubit.load();
      final first = cubit.setStatus(FindingStatus.checked);
      expect(await cubit.setStatus(FindingStatus.hidden), StatusResult.failed);
      slow.complete();
      expect(await first, StatusResult.saved);
      verify(() => f.api.setStatus(any(), any())).called(1);
    });

    for (final error in closing) {
      test('$error: секция пуста; запись даёт «закрыто»', () async {
        final f = ControlFixture()
          ..findingThrows(error)
          ..statusThrows(error);
        final cubit = FindingCubit(api: f.api, key: 'k');
        addTearDown(cubit.close);
        await cubit.load();
        expect(cubit.state.isIdle, isTrue);
        expect(
          await cubit.setStatus(FindingStatus.checked),
          StatusResult.closed,
        );
      });
    }

    test('неизвестный ключ (404): сбой секции', () async {
      final f = ControlFixture()..findingThrows(const ApiRejected(404));
      final cubit = FindingCubit(api: f.api, key: 'k');
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.failure, isNotNull);
    });
  });

  group('QualityCubit и ControlSummaryCubit', () {
    test('качество: данные, закрытие доступа, ошибка', () async {
      final f = ControlFixture();
      final cubit = QualityCubit(api: f.api);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.data?.coverage.length, 2);
      f.qualityThrows(const ApiNetworkError());
      await cubit.refresh();
      expect(cubit.state.failure, SectionFailure.network);
      expect(cubit.state.data, isNotNull);
      for (final e in closing) {
        f.qualityThrows(e);
        final fresh = QualityCubit(api: f.api);
        addTearDown(fresh.close);
        await fresh.load();
        expect(fresh.state.isIdle, isTrue, reason: '$e');
      }
    });

    test(
      'сводка: число, закрытие доступа без ошибки, повреждённый ответ',
      () async {
        final f = ControlFixture()..summaryReturns(3);
        final cubit = ControlSummaryCubit(api: f.api);
        addTearDown(cubit.close);
        await cubit.load();
        expect(cubit.state.data, 3);
        for (final e in closing) {
          f.summaryThrows(e);
          final fresh = ControlSummaryCubit(api: f.api);
          addTearDown(fresh.close);
          await fresh.load();
          expect(fresh.state.isIdle, isTrue, reason: '$e');
        }
        f.summaryThrows(const ApiBadResponse());
        await cubit.refresh();
        expect(cubit.state.failure, SectionFailure.badResponse);
      },
    );
  });
}
