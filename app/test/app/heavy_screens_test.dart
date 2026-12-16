import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/shell.dart';
import 'package:app/features/expenses/data/expenses_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/expenses_fixture.dart';
import '../support/money_fixture.dart';
import '../support/roboto.dart';
import '../support/stores_fixture.dart';
import 'shell_test.dart' show pumpShell;

// Тяжёлые экраны открываются без рывка: длинный список «Требует проверки» строится по частям после въезда страницы, а три графика с
// анимацией лежат в своём слое перерисовки (`RepaintBoundary` прямо над `CustomPaint`).

String _date(int i) => '2026-09-${(i % 28 + 1).toString().padLeft(2, '0')}';

void main() {
  setUpAll(loadRoboto);

  testWidgets(
    '«Требует проверки»: 50 строк не строятся одним кадром и после въезда собираются все',
    (t) async {
      final before = moneyLoaderAnimationsEnabled;
      moneyLoaderAnimationsEnabled = true;
      addTearDown(() => moneyLoaderAnimationsEnabled = before);
      final f = ExpensesFixture();
      when(() => f.api.review(offset: any(named: 'offset'))).thenAnswer(
        (_) async => ExpenseReview.fromJson({
          'as_of': '2026-09-15',
          'total_count': 50,
          'total_kopecks': 5000000,
          'offset': 0,
          'items': [
            for (var i = 0; i < 50; i++)
              {
                'key': 'u$i',
                'date': _date(i),
                'counterparty': 'Поставщик $i',
                'doc_kind': 'Списание с расчетного счета',
                'amount_kopecks': 2500000 + i,
              },
          ],
          'categories': ['Аренда'],
        }),
      );
      await pumpShell(t, expenses: f);
      final router = GoRouter.of(t.element(find.byType(AppShell)));
      router.go('/more');
      await t.pumpAndSettle();
      router.push('/more/expenses/review');
      await t.pump();
      await t.pump(detailPushDuration + const Duration(milliseconds: 30));
      // страница въехала, данные открываются: первая часть строк
      await t.pump(const Duration(milliseconds: 1));
      final assign = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('assign-'),
      );
      final first = assign.evaluate().length;
      expect(first, greaterThan(0));
      expect(
        first,
        lessThan(50),
        reason: 'в первом кадре данных не все 50 строк',
      );
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(
        find.byKey(const Key('assign-u49'), skipOffstage: false),
        findsOneWidget,
        reason: 'все строки достроены',
      );
    },
  );

  testWidgets('графики с анимацией лежат в своём слое перерисовки', (t) async {
    await pumpShell(
      t,
      expenses: ExpensesFixture(),
      money: MoneyFixture().api,
      stores: StoresFixture().api,
    );
    final router = GoRouter.of(t.element(find.byType(AppShell)));
    router.go('/more');
    await t.pumpAndSettle();

    bool boundaryAbove(String painter) {
      final custom = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter?.runtimeType.toString() == painter,
      );
      if (custom.evaluate().isEmpty) return false;
      return t.renderObject(custom.first).parent is RenderRepaintBoundary;
    }

    router.push('/more/expenses');
    await t.pumpAndSettle();
    expect(boundaryAbove('DonutPainter'), isTrue, reason: 'кольцо «Расходов»');
    router.pop();
    await t.pumpAndSettle();

    router.push('/more/money');
    await t.pumpAndSettle();
    expect(boundaryAbove('_Painter'), isTrue, reason: 'график прогноза');
    router.pop();
    await t.pumpAndSettle();

    router.push('/more/stores');
    await t.pumpAndSettle();
    expect(boundaryAbove('_BarsPainter'), isTrue, reason: 'столбцы магазинов');
  });
}
