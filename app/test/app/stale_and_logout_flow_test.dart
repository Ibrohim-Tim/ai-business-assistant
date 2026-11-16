import 'package:app/core/time/app_clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/clock_fixture.dart';
import '../support/logout_helpers.dart';
import '../support/roboto.dart';
import 'shell_test.dart' show openTab, pumpShell;

// В настоящем приложении (AssistantApp, роутер, оболочка): часы доходят до экранов, плашка устаревших данных на «Обзоре» и
// «Сроках» следует за часами; «Выйти» идёт через подтверждение. Фикстуры: дата данных 29 сентября 2026.

Finder get notice => find.byKey(const Key('stale-notice'));

void main() {
  setUpAll(loadRoboto);

  group('часы доходят до экранов через AssistantApp', () {
    testWidgets('свежие данные: ни на «Обзоре», ни на «Сроках» плашки нет', (
      tester,
    ) async {
      await pumpShell(tester, clock: clockDaysAfterFixtureData(2));
      expect(notice, findsNothing);
      await openTab(tester, 'Сроки');
      expect(notice, findsNothing);
    });

    testWidgets('устаревшие: плашка на «Обзоре» и на «Сроках»', (tester) async {
      await pumpShell(tester, clock: clockDaysAfterFixtureData(10));
      expect(notice, findsOneWidget, reason: '«Обзор»');
      await openTab(tester, 'Сроки');
      expect(notice, findsOneWidget, reason: '«Сроки»');
    });

    testWidgets(
      'часы перешли границу, пока экран открыт: после обновления плашка появилась',
      (tester) async {
        var offsetDays = 3;
        final clock = AppClock(
          () => DateTime.utc(2026, 9, 29, 9).add(Duration(days: offsetDays)),
        );
        await pumpShell(tester, clock: clock);
        await openTab(tester, 'Сроки');
        expect(notice, findsNothing, reason: 'ровно три суток — ещё свежие');
        offsetDays = 4;
        // обновление «вытягиванием» перерисовывает экран и перечитывает часы
        await tester.fling(
          find.byType(Scrollable).first,
          const Offset(0, 400),
          1000,
        );
        await tester.pumpAndSettle();
        expect(notice, findsOneWidget, reason: 'четвёртые сутки — плашка');
      },
    );
  });

  group('«Выйти» через подтверждение в настоящем приложении', () {
    testWidgets('«Отмена»: остаёмся на «Ещё», сессия жива, выхода нет', (
      tester,
    ) async {
      final f = AuthFixture();
      await pumpShell(tester, authFixture: f);
      await openTab(tester, 'Ещё');
      await tester.tap(find.byKey(const Key('logout')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('logout-dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('logout-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('logout-dialog')), findsNothing);
      expect(find.byKey(const Key('company-name')), findsOneWidget);
      verifyNever(() => f.api.logout());
      verifyNever(() => f.tokens.delete());
      // вкладки по-прежнему работают
      await openTab(tester, 'Обзор');
      expect(find.byKey(const Key('insight-card')), findsOneWidget);
    });

    testWidgets('тап вне диалога и системное «назад»: выхода нет', (
      tester,
    ) async {
      final f = AuthFixture();
      await pumpShell(tester, authFixture: f);
      await openTab(tester, 'Ещё');
      await tester.tap(find.byKey(const Key('logout')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('logout-dialog')), findsNothing);
      await tester.tap(find.byKey(const Key('logout')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('logout-dialog')), findsNothing);
      expect(find.byKey(const Key('company-name')), findsOneWidget);
      verifyNever(() => f.api.logout());
    });

    testWidgets('подтверждение: выход один раз и экран кода', (tester) async {
      final f = AuthFixture();
      await pumpShell(tester, authFixture: f);
      await openTab(tester, 'Ещё');
      await tapLogoutAndConfirm(tester, find.byKey(const Key('logout')));
      await tester.pumpAndSettle();
      verify(() => f.api.logout()).called(1);
      verify(() => f.tokens.delete()).called(1);
      expect(find.text('Введите код активации'), findsOneWidget);
      expect(find.byKey(const Key('logout-dialog')), findsNothing);
    });
  });
}
