import 'package:app/app/router.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/chat_fixture.dart';
import '../support/control_fixture.dart';
import '../support/debts_fixture.dart';
import '../support/money_fixture.dart';
import '../support/stores_fixture.dart';
import '../support/tax_fixture.dart';
import '../support/expenses_fixture.dart';
import '../support/roboto.dart';
import 'shell_test.dart' show pumpShell;

// Охрана «Скрывать суммы» (этап S2): с включённой настройкой ни на одном экране с деньгами не должно остаться суммы ни в тексте, ни
// в подписи для диктора. Тест обходит экраны на фикстурах и ищет в `Text`, `RichText` и дереве семантики сумму «цифры + ₽».
// Шаблон поиска здесь свой, независимый от кода маскировки. Контрольный проход без настройки обязан находить суммы на каждом из
// проверяемых экранов: иначе обход ничего не доказывает. Текст, нарисованный CustomPainter (подписи осей, анимация числа), этим
// обходом не виден: его проверяют отдельные тесты у рисующих классов (у графика прогноза: `eventCaption` и `tickLabels`).
//
// Единственное исключение (решение владельца 2026-12-13): цена подписки на экране «Оплата истекла» не маскируется, это цена приложения,
// а не данные компании. Этот экран в обход не входит; исключение закреплено именем теста в `expired_screen_test.dart` и проверяется
// последним тестом этого файла: переименовать или убрать его можно только вместе с решением.

final RegExp _money = RegExp(
  r'\d[\d\s\u00A0\u202F,]*(?:тыс\.|млн|млрд)?[\s\u00A0\u202F]*₽',
);

/// Всё, что экран показывает как текст или читает вслух: строки `Text`, `RichText` и подписи узлов семантики.
List<String> shownStrings(WidgetTester tester) {
  final out = <String>[];
  void add(String kind, String s) => out.add('[$kind] $s');
  for (final e in find.byType(Text).evaluate()) {
    final w = e.widget as Text;
    final text = w.data ?? w.textSpan?.toPlainText();
    if (text != null) add('Text', text);
    if (w.semanticsLabel != null) add('Text.semanticsLabel', w.semanticsLabel!);
  }
  for (final e in find.byType(RichText).evaluate()) {
    final r = e.renderObject;
    if (r is RenderParagraph) add('RichText', r.text.toPlainText());
  }
  final root =
      tester.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode;
  void walk(SemanticsNode n) {
    final d = n.getSemanticsData();
    for (final s in [
      d.label,
      d.value,
      d.hint,
      d.tooltip,
      d.increasedValue,
      d.decreasedValue,
    ]) {
      if (s.isNotEmpty) add('семантика', s);
    }
    n.visitChildren((c) {
      walk(c);
      return true;
    });
  }

  if (root != null) walk(root);
  return out;
}

List<String> amountsOnScreen(WidgetTester tester) => [
  for (final s in shownStrings(tester))
    for (final m in _money.allMatches(s)) m.group(0)!,
];

Future<void> go(WidgetTester tester, String path) async {
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
  await tester.pumpAndSettle();
}

Future<void> askChat(WidgetTester tester) async {
  await go(tester, aiPath);
  await tester.enterText(
    find.byKey(const Key('chat-input')),
    'Сколько денег на счетах?',
  );
  await tester.pump();
  await tester.tap(find.byKey(const Key('chat-send')));
  await tester.pumpAndSettle();
}

/// Экраны с деньгами: (название, переход). Все пути приложения, где показываются суммы.
final List<(String, Future<void> Function(WidgetTester))> screens = [
  ('Обзор', (t) => go(t, '/home')),
  ('Графики', (t) => go(t, '/charts')),
  ('Сроки', (t) => go(t, deadlinesPath)),
  ('Чат', askChat),
  for (final p in chartDetailPaths) ('Графики: $p', (t) => go(t, p)),
  for (final p in homeDetailPaths) ('Обзор: $p', (t) => go(t, p)),
  ('Долги', (t) => go(t, debtsUri('/more/debts', 'customers'))),
  ('Долги: поставщики', (t) => go(t, debtsUri('/more/debts', 'suppliers'))),
  (
    'Долги: карточка',
    (t) => go(t, debtCardUri('/more/debts', 'customers', 'Покупатель 001')),
  ),
  for (final p in moneyPaths) (p, (t) => go(t, p)),
  for (final p in taxPaths) (p, (t) => go(t, p)),
  ('Магазины', (t) => go(t, storesPath)),
  ('Магазин', (t) => go(t, '$storePath?id=$s1Id')),
  ('Сотрудники', (t) => go(t, employeesPath)),
  ('Расходы', (t) => go(t, expensesPath)),
  (
    'Расходы: статья',
    (t) => go(t, expenseCategoryUri(expensesPath, 'Аренда', 'month', null)),
  ),
  ('Расходы: проверка', (t) => go(t, expenseReviewUri(expensesPath))),
  ('Контроль', (t) => go(t, controlPath)),
  (
    'Контроль: находка',
    (t) => go(t, controlFindingUri('supplier_advances|payables|2026-09')),
  ),
  ('Контроль: качество данных', (t) => go(t, controlQualityPath)),
];

void main() {
  setUpAll(loadRoboto);

  Future<SemanticsHandle> pump(WidgetTester tester, bool hide) async {
    final taxFixture = TaxFixture();
    await pumpShell(
      tester,
      chat: ChatFixture(),
      expenses: ExpensesFixture(),
      control: ControlFixture(),
      debts: DebtsFixture(),
      money: MoneyFixture().api,
      tax: taxFixture.api,
      messages: taxFixture.messages,
      stores: StoresFixture(withMargin: true).api,
      settings: SettingsCubit(
        MemorySettingsStore(),
        AppSettings(hideAmounts: hide),
      ),
    );
    return tester.ensureSemantics();
  }

  testWidgets(
    'контроль: без настройки суммы видны на экранах с деньгами (обход чего-то стоит)',
    (tester) async {
      final handle = await pump(tester, false);
      final withAmounts = <String>{};
      for (final (name, open) in screens) {
        await open(tester);
        if (amountsOnScreen(tester).isNotEmpty) withAmounts.add(name);
      }
      for (final must in [
        'Долги',
        'Долги: карточка',
        ...moneyPaths,
        ...taxPaths,
        'Магазины',
        'Магазин',
        'Сотрудники',
        'Обзор',
        'Графики',
        'Сроки',
        'Чат',
        'Расходы',
        'Контроль: находка',
      ]) {
        expect(
          withAmounts,
          contains(must),
          reason:
              'на экране «$must» обход не нашёл ни одной суммы: фикстура или шаблон поиска не годятся',
        );
      }
      handle.dispose();
    },
  );

  testWidgets(
    'со «Скрывать суммы» ни на одном экране нет суммы ни в тексте, ни в подписи',
    (tester) async {
      final handle = await pump(tester, true);
      final leaks = <String, String>{};
      for (final (name, open) in screens) {
        await open(tester);
        final found = [
          for (final line in shownStrings(tester))
            if (_money.hasMatch(line)) line,
        ];
        if (found.isNotEmpty) {
          final kinds = <String, int>{};
          for (final l in found) {
            final k = l.substring(1, l.indexOf(']'));
            kinds[k] = (kinds[k] ?? 0) + 1;
          }
          leaks[name] = '$kinds, например: ${found.take(2).join(' | ')}';
        }
      }
      handle.dispose();
      expect(leaks, isEmpty, reason: 'суммы остались на экранах');
    },
  );

  test(
    'исключение: цена подписки на «Оплата истекла» закреплена своим тестом',
    () {
      final text = File(
        'test/features/subscription/ui/expired_screen_test.dart',
      ).readAsStringSync();
      expect(
        text,
        contains('цена подписки не маскируется настройкой «Скрывать суммы»'),
      );
      // и этого экрана нет среди обходимых: иначе обход потребовал бы маскировать цену
      expect(screens.map((s) => s.$1), isNot(contains('Оплата истекла')));
    },
  );
}
