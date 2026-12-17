import 'dart:io';

import 'package:app/app/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/control_fixture.dart';
import '../support/debts_fixture.dart';
import '../support/expenses_fixture.dart';
import '../support/money_fixture.dart';
import '../support/roboto.dart';
import '../support/settings_fixture.dart';
import '../support/stores_fixture.dart';
import '../support/tax_fixture.dart';
import 'route_transitions_guard_test.dart' show detailTable;
import 'shell_test.dart' show openTab, pumpShell;

// Класс ошибок «соседний кусок экрана торчит за границей в покое» (случай соседнего месяца календаря): (1) горизонтальный сдвиг содержимого
// по задумке есть только в листании месяцев, и в нём стоит настоящая обрезка (`ClipRect`); новый сдвиг в `lib/` роняет охрану и требует
// той же обрезки и теста «кадр за кадром» (`tax_calendar_containment_test.dart`); (2) после перехода на любой внутренний экран и вкладку
// в покое все видимые страницы лежат ровно на экране (ни одна не осталась сдвинутой после анимации), а возврат приводит к тому же.

/// Файлы `lib/`, где содержимое смещается по горизонтали при отрисовке (`SlideTransition`, `AnimatedSlide`, `FractionalTranslation`,
/// `PageView`, `Draggable`-подобные ленты). Путь и причина.
const Map<String, String> horizontalMotionAllowed = {
  'lib/features/tax/ui/month_swipe.dart': 'листание месяцев: сдвиг внутри `ClipRect` по внутренней области карточки',
};

final _horizontal = RegExp(
  r'SlideTransition\(|AnimatedSlide\(|FractionalTranslation\(|PageView[.(]|CarouselView[.(]|ListWheelScrollView[.(]',
);

void main() {
  setUpAll(loadRoboto);

  test('горизонтальный сдвиг содержимого есть только там, где названо', () {
    final found = <String>{};
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (_horizontal.hasMatch(f.readAsStringSync())) found.add(f.path);
    }
    expect(
      found,
      horizontalMotionAllowed.keys.toSet(),
      reason: 'новый горизонтальный сдвиг в lib/: добавьте обрезку по границам области и тест «кадр за кадром», затем строку в horizontalMotionAllowed',
    );
    final swipe = File('lib/features/tax/ui/month_swipe.dart')
        .readAsStringSync();
    expect(
      swipe,
      contains('ClipRect('),
      reason: 'сдвиг месяцев идёт под обрезкой',
    );
  });

  Future<GoRouter> pump(WidgetTester t) async {
    await pumpShell(
      t,
      money: MoneyFixture().api,
      tax: TaxFixture().api,
      stores: StoresFixture().api,
      expenses: ExpensesFixture(),
      control: ControlFixture(),
      debts: DebtsFixture(),
      settingsFixture: SettingsFixture(),
    );
    return GoRouter.of(t.element(find.byType(AppShell)));
  }

  void expectOnScreen(WidgetTester t, String where) {
    final screen = Offset.zero & t.view.physicalSize / t.view.devicePixelRatio;
    for (final e in find.byType(Scaffold).evaluate()) {
      final box = e.renderObject! as RenderBox;
      final r = box.localToGlobal(Offset.zero) & box.size;
      expect(r.left, closeTo(0, 0.01), reason: '$where: страница сдвинута $r');
      expect(r.right, closeTo(screen.width, 0.01), reason: '$where: $r');
    }
  }

  for (final tab in const ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё']) {
    testWidgets(
      'вкладка «$tab» после нескольких переключений лежит на экране',
      (t) async {
        await pump(t);
        for (final other in const ['Ещё', 'Графики', 'Сроки', 'Обзор']) {
          await openTab(t, other);
          expectOnScreen(t, 'через «$other»');
        }
        await openTab(t, tab);
        expectOnScreen(t, 'вкладка «$tab»');
      },
    );
  }

  for (final (path, tab) in detailTable) {
    testWidgets('в покое на экране и после возврата: $path', (t) async {
      final router = await pump(t);
      if (tab != '/home') {
        router.go(tab);
        await t.pumpAndSettle();
      }
      router.push(path);
      await t.pumpAndSettle();
      expectOnScreen(t, path);
      router.pop();
      await t.pumpAndSettle();
      expectOnScreen(t, 'после возврата с $path');
    });
  }
}
