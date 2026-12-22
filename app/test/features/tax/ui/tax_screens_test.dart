import 'package:app/app/ui/detail_page.dart' show DetailValueRow;
import 'package:app/features/settings/ui/settings_messages.dart'
    show remindersTitle;
import 'package:app/features/tax/data/tax_models.dart';
import 'package:app/features/tax/domain/tax_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/auth_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/tax_fixture.dart';

const nb = '\u{A0}';

Future<void> tapVisible(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      180,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<TaxFixture> openTax(
  WidgetTester t, {
  bool empty = false,
  bool future = false,
  bool minApplies = false,
  bool noExtra = false,
  bool noExcluded = false,
  bool noReview = false,
  bool income = false,
  bool overpaid = false,
  bool vat = false,
  int? toPay,
}) async {
  final fixture = TaxFixture(
    empty: empty,
    future: future,
    minApplies: minApplies,
    noExtra: noExtra,
    noExcluded: noExcluded,
    noReview: noReview,
    income: income,
    overpaid: overpaid,
    vat: vat,
    toPay: toPay,
  );
  await pumpShell(
    t,
    authFixture: AuthFixture(hasTaxProfile: true),
    tax: fixture.api,
    messages: fixture.messages,
  );
  await openTab(t, 'Ещё');
  await tapVisible(t, find.byKey(const Key('open-tax')));
  return fixture;
}

DetailValueRow row(WidgetTester t, String label) => t.widget<DetailValueRow>(
  find.byWidgetPredicate((w) => w is DetailValueRow && w.label == label),
);

void main() {
  setUpAll(loadRoboto);

  group('«Ещё»: строка «Налоги»', () {
    testWidgets('есть только у клиента с налоговым профилем', (t) async {
      await pumpShell(t, tax: TaxFixture().api);
      await openTab(t, 'Ещё');
      expect(find.byKey(const Key('open-tax')), findsNothing);
    });

    testWidgets('профиль есть, экраны не подключены: строки нет', (t) async {
      await pumpShell(t, authFixture: AuthFixture(hasTaxProfile: true));
      await openTab(t, 'Ещё');
      expect(find.byKey(const Key('open-tax')), findsNothing);
    });
  });

  group('«Налоги»', () {
    testWidgets('ближайший платёж, четыре периода, год и вопросы бухгалтеру', (
      t,
    ) async {
      await openTax(t);
      expect(find.text('Налоги'), findsWidgets);
      expect(find.text('Ближайший платёж'), findsOneWidget);
      expect(row(t, 'Единый налоговый платёж').value, '42${nb}091$nb₽');
      for (final (key, pay) in [
        ('q1', '15${nb}000$nb₽'),
        ('h1', '85${nb}000$nb₽'),
        ('m9', '155${nb}000$nb₽'),
        ('year', '170${nb}000$nb₽'),
      ]) {
        final r = t.widget<DetailValueRow>(find.byKey(Key('tax-period-$key')));
        expect(r.value, pay, reason: key);
        expect(r.onOpen, isNotNull, reason: key);
      }
      final year = t.widget<DetailValueRow>(
        find.byKey(const Key('tax-period-year')),
      );
      expect(
        year.notes,
        contains('Период идёт: расчёт по данным на последнюю дату'),
      );
      expect(
        t.widget<DetailValueRow>(find.byKey(const Key('tax-period-h1'))).notes,
        contains('Аванс за период (оценка): 70${nb}000$nb₽'),
      );
      expect(find.text('Оценка за год'), findsOneWidget);
      expect(find.textContaining('Доплата к'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('К проверке у бухгалтера'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // первые три сообщения сразу, остальные по «Ещё 2»
      for (final q in taxMessageTexts.take(3)) {
        expect(find.text(q), findsOneWidget);
      }
      expect(find.text(taxMessageTexts[3]), findsNothing);
      await tapVisible(t, find.byKey(const Key('messages-more')));
      for (final q in taxMessageTexts) {
        expect(find.text(q), findsOneWidget);
      }
      expect(find.byKey(const Key('messages-more')), findsNothing);
      await t.scrollUntilVisible(
        find.text(taxDisclaimer),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(taxDisclaimer), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('нет данных: сообщение сервера вместо цифр', (t) async {
      await openTax(t, empty: true);
      expect(find.text('Данных пока нет'), findsOneWidget);
      expect(find.byKey(const Key('tax-period-q1')), findsNothing);
    });

    testWidgets('строка периода ведёт на расчёт этого периода', (t) async {
      final f = await openTax(t);
      await tapVisible(t, find.byKey(const Key('tax-period-h1')));
      expect(find.text('Расчёт УСН'), findsWidgets);
      expect(f.periods, ['h1']);
      expect(find.text('Полугодие 2026'), findsOneWidget);
    });
  });

  group('«Налоги»: варианты данных', () {
    testWidgets('период ещё не начался: «—», без перехода и без аванса', (
      t,
    ) async {
      await openTax(t, future: true);
      final m9 = t.widget<DetailValueRow>(
        find.byKey(const Key('tax-period-m9')),
      );
      expect(m9.value, '—');
      expect(m9.onOpen, isNull);
      expect(m9.notes, ['Период ещё не начался']);
      final year = t.widget<DetailValueRow>(
        find.byKey(const Key('tax-period-year')),
      );
      expect(year.onOpen, isNull);
      final h1 = t.widget<DetailValueRow>(
        find.byKey(const Key('tax-period-h1')),
      );
      expect(h1.onOpen, isNotNull);
    });

    testWidgets('минимальный налог больше расчётного: пометка у строки', (
      t,
    ) async {
      await openTax(t, minApplies: true);
      final h1 = t.widget<DetailValueRow>(
        find.byKey(const Key('tax-period-h1')),
      );
      expect(h1.notes, contains('Минимальный налог больше расчётного'));
      final q1 = t.widget<DetailValueRow>(
        find.byKey(const Key('tax-period-q1')),
      );
      expect(q1.notes, isNot(contains('Минимальный налог больше расчётного')));
    });

    testWidgets('доплаты нет: строки «Доплата к…» нет', (t) async {
      await openTax(t, noExtra: true);
      expect(find.textContaining('Доплата к'), findsNothing);
      expect(find.text('Оценка за год'), findsOneWidget);
    });

    testWidgets(
      'прежние авансы больше налога: аванс ноль и излишек, не минус',
      (t) async {
        await openTax(t, overpaid: true);
        final m9 = t.widget<DetailValueRow>(
          find.byKey(const Key('tax-period-m9')),
        );
        expect(
          m9.notes,
          contains(
            'Прежние авансы больше налога на 40${nb}000$nb₽: аванс ноль',
          ),
        );
        expect(m9.notes.where((n) => n.startsWith('Аванс за период')), isEmpty);
        final over = row(t, 'Прежние авансы больше налога за год');
        expect(over.value, '35${nb}000$nb₽');
        expect(find.textContaining('Доплата к'), findsNothing);
        expect(find.textContaining('-'), findsNothing);
      },
    );

    testWidgets('аванс не больше налога: строки излишка нет', (t) async {
      await openTax(t);
      expect(find.byKey(const Key('tax-year-overpaid')), findsNothing);
      final m9 = t.widget<DetailValueRow>(
        find.byKey(const Key('tax-period-m9')),
      );
      expect(m9.notes.where((n) => n.startsWith('Прежние авансы')), isEmpty);
    });

    testWidgets('ближайший платёж: сумма и метка «сумма известна»', (t) async {
      await openTax(t);
      final next = row(t, 'Единый налоговый платёж');
      expect(next.notes.length, 2);
      expect(next.notes.first, contains('28'));
      expect(next.notes.last, 'сумма известна');
    });

    testWidgets('период «Год» подписан как доплата, а не аванс', (t) async {
      await openTax(t);
      final year = t.widget<DetailValueRow>(
        find.byKey(const Key('tax-period-year')),
      );
      expect(
        year.notes,
        contains('Доплата по итогам года (оценка): 15${nb}000$nb₽'),
      );
      expect(year.notes.where((n) => n.startsWith('Аванс')), isEmpty);
    });
  });

  group('«Расчёт УСН»: варианты', () {
    Future<void> openUsn(
      WidgetTester t,
      String key, {
      bool minApplies = false,
      bool noExcluded = false,
      bool noReview = false,
    }) async {
      await openTax(
        t,
        minApplies: minApplies,
        noExcluded: noExcluded,
        noReview: noReview,
      );
      await tapVisible(t, find.byKey(Key('tax-period-$key')));
    }

    testWidgets('год: шаг 8 называется доплатой', (t) async {
      await openUsn(t, 'year');
      expect(
        row(t, '8. Доплата по итогам года (оценка)').value,
        '15${nb}000$nb₽',
      );
      expect(find.text('8. Аванс за период (оценка)'), findsNothing);
    });

    testWidgets('расчёт периода: излишек авансов показан строкой, аванс ноль', (
      t,
    ) async {
      await openTax(t, overpaid: true);
      await tapVisible(t, find.byKey(const Key('tax-period-m9')));
      expect(row(t, 'Прежние авансы больше налога').value, '40${nb}000$nb₽');
      expect(row(t, '8. Аванс за период (оценка)').value, '0$nb₽');
      expect(row(t, '8. Аванс за период (оценка)').notes, [
        'Налог периода минус уже исчисленные авансы',
      ]);
    });

    testWidgets('плательщик НДС: доход показан до и после НДС', (t) async {
      await openTax(t, vat: true);
      await tapVisible(t, find.byKey(const Key('tax-period-m9')));
      expect(find.byKey(const Key('tax-usn-income-with-vat')), findsOneWidget);
      expect(row(t, 'Поступления с НДС').value, '4${nb}506${nb}000$nb₽');
      expect(row(t, '1. Доходы без НДС').value, '4${nb}500${nb}000$nb₽');
      expect(row(t, 'НДС в поступлениях').value, '6${nb}000$nb₽');
      expect(row(t, 'НДС в поступлениях').notes, ['Не входит в доход УСН']);
      expect(find.text('1. Доходы без НДС'), findsOneWidget);
      expect(find.text('1. Доходы'), findsNothing);
    });

    testWidgets('без НДС в доходе строк «до и после» нет', (t) async {
      await openTax(t);
      await tapVisible(t, find.byKey(const Key('tax-period-m9')));
      expect(find.byKey(const Key('tax-usn-income-with-vat')), findsNothing);
      expect(find.byKey(const Key('tax-usn-vat')), findsNothing);
      expect(find.text('1. Доходы'), findsOneWidget);
    });

    testWidgets('аванс не больше налога: строки излишка в расчёте нет', (
      t,
    ) async {
      await openTax(t);
      await tapVisible(t, find.byKey(const Key('tax-period-m9')));
      expect(find.byKey(const Key('tax-usn-overpaid')), findsNothing);
    });

    testWidgets('«доходы», аванс не больше налога: строки излишка нет', (
      t,
    ) async {
      await openTax(t, income: true);
      await tapVisible(t, find.byKey(const Key('tax-period-m9')));
      expect(find.byKey(const Key('tax-usn-overpaid')), findsNothing);
    });

    testWidgets('«доходы»: излишек авансов показан и там, аванс ноль', (
      t,
    ) async {
      await openTax(t, income: true, overpaid: true);
      await tapVisible(t, find.byKey(const Key('tax-period-m9')));
      expect(row(t, 'Прежние авансы больше налога').value, '40${nb}000$nb₽');
      expect(row(t, '4. Аванс за период (оценка)').value, '0$nb₽');
      expect(row(t, '4. Аванс за период (оценка)').notes, [
        'Налог периода минус уже исчисленные авансы',
      ]);
    });

    testWidgets('минимальный налог больше расчётного: пометка у шага 7', (
      t,
    ) async {
      await openUsn(t, 'h1', minApplies: true);
      final topay = t.widget<DetailValueRow>(
        find.byKey(const Key('tax-usn-topay')),
      );
      expect(topay.notes, ['Минимальный налог больше расчётного']);
    });

    testWidgets('всё учтено: сообщение вместо списка', (t) async {
      await openUsn(t, 'h1', noExcluded: true);
      await t.scrollUntilVisible(
        find.text('Не учтено'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Всё учтено.'), findsOneWidget);
      expect(find.text('Основные средства'), findsNothing);
      // подсказки про «Расходы» нет: платежей без категории в списке нет
      expect(
        find.textContaining('Платежи без категории проверьте'),
        findsNothing,
      );
    });

    testWidgets(
      'не учтено только другое: подсказки про платежи без категории нет',
      (t) async {
        await openUsn(t, 'h1', noReview: true);
        await t.scrollUntilVisible(
          find.text('Не учтено'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        expect(find.text('Основные средства'), findsOneWidget);
        expect(find.text('Требует проверки'), findsNothing);
        expect(
          find.textContaining('Платежи без категории проверьте'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'подсказка про «Расходы» есть, пока в «Не учтено» стоят платежи без категории',
      (t) async {
        await openUsn(t, 'h1');
        await t.scrollUntilVisible(
          find.text('Не учтено'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        expect(find.text('Требует проверки'), findsOneWidget);
        expect(
          find.textContaining('Платежи без категории проверьте'),
          findsOneWidget,
        );
      },
    );

    testWidgets('при обычных данных текста «Всё учтено.» нет', (t) async {
      await openUsn(t, 'h1');
      await t.scrollUntilVisible(
        find.text('Не учтено'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Всё учтено.'), findsNothing);
    });
  });

  // Режим «доходы» (блок 3a): ставка из профиля, расходы налог не уменьшают, минимального налога нет; числа приходят с сервера.
  group('«Налоги»: режим «доходы»', () {
    testWidgets(
      'обзор: ставка от доходов без слов про расходы и минимальный налог',
      (t) async {
        await openTax(t, income: true);
        expect(
          find.text('Нарастающим итогом с 1 января. Ставка 1% от доходов.'),
          findsOneWidget,
        );
        expect(find.textContaining('минус принимаемые расходы'), findsNothing);
        expect(find.textContaining('минимальный налог 0%'), findsNothing);
        expect(find.textContaining('от доходов минус'), findsNothing);
        expect(row(t, 'Год').value, '50${nb}000$nb₽');
        expect(row(t, 'Полугодие').value, '30${nb}000$nb₽');
      },
    );

    testWidgets('расчёт: четыре шага, карточек про расходы нет', (t) async {
      await openTax(t, income: true);
      await tapVisible(t, find.byKey(const Key('tax-period-h1')));
      expect(row(t, '1. Доходы').value, '3${nb}000${nb}000$nb₽');
      expect(row(t, '2. Налог 1% от доходов').value, '30${nb}000$nb₽');
      expect(
        t.widget<DetailValueRow>(find.byKey(const Key('tax-usn-topay'))).value,
        '30${nb}000$nb₽',
      );
      expect(row(t, '4. Аванс за период (оценка)').value, '20${nb}000$nb₽');
      for (final gone in [
        '2. Расходы по учёту',
        '3. Из них принимаются',
        '4. База (1 − 3, не меньше нуля)',
        '6. Минимальный налог 0% от доходов',
        '8. Аванс за период (оценка)',
      ]) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      expect(find.text('Что вошло в расходы'), findsNothing);
      expect(find.text('Не учтено'), findsNothing);
    });

    testWidgets('расчёт: «к уплате» берётся из ответа, а не из налога', (
      t,
    ) async {
      await openTax(t, income: true, toPay: 3100000);
      await tapVisible(t, find.byKey(const Key('tax-period-h1')));
      expect(row(t, '2. Налог 1% от доходов').value, '30${nb}000$nb₽');
      expect(
        t.widget<DetailValueRow>(find.byKey(const Key('tax-usn-topay'))).value,
        '31${nb}000$nb₽',
      );
    });

    testWidgets('расчёт за год: доплата по итогам года', (t) async {
      await openTax(t, income: true);
      await tapVisible(t, find.byKey(const Key('tax-period-year')));
      expect(
        row(t, '4. Доплата по итогам года (оценка)').value,
        '5${nb}000$nb₽',
      );
    });

    testWidgets('«доходы минус расходы» остаётся как раньше', (t) async {
      await openTax(t);
      expect(find.textContaining('минус принимаемые расходы'), findsOneWidget);
      await tapVisible(t, find.byKey(const Key('tax-period-h1')));
      expect(find.text('Что вошло в расходы'), findsOneWidget);
      expect(find.text('2. Налог 1% от доходов'), findsNothing);
    });
  });

  group('«Расчёт УСН»', () {
    Future<TaxFixture> openUsn(WidgetTester t, String key) async {
      final f = await openTax(t);
      await tapVisible(t, find.byKey(Key('tax-period-$key')));
      return f;
    }

    testWidgets('шаги расчёта сходятся с ответом сервера', (t) async {
      await openUsn(t, 'h1');
      expect(row(t, '1. Доходы').value, '3${nb}000${nb}000$nb₽');
      expect(row(t, '3. Из них принимаются').value, '1${nb}300${nb}000$nb₽');
      expect(
        row(t, '4. База (1 − 3, не меньше нуля)').value,
        '1${nb}700${nb}000$nb₽',
      );
      expect(row(t, '5. Налог 5% от базы').value, '85${nb}000$nb₽');
      expect(
        row(t, '6. Минимальный налог 1% от доходов').value,
        '30${nb}000$nb₽',
      );
      expect(
        t.widget<DetailValueRow>(find.byKey(const Key('tax-usn-topay'))).value,
        '85${nb}000$nb₽',
      );
      expect(row(t, '8. Аванс за период (оценка)').value, '70${nb}000$nb₽');
    });

    testWidgets('показано, что вошло в расходы и что не учтено', (t) async {
      await openUsn(t, 'h1');
      await t.scrollUntilVisible(
        find.text('Не учтено'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(row(t, 'Закупка товара').value, '1${nb}000${nb}000$nb₽');
      expect(row(t, 'Аренда').value, '300${nb}000$nb₽');
      expect(row(t, 'Основные средства').value, '70${nb}000$nb₽');
      expect(row(t, 'Требует проверки').value, '50${nb}000$nb₽');
    });

    testWidgets('переключатель периода запрашивает новый период', (t) async {
      final f = await openUsn(t, 'q1');
      await tapVisible(t, find.byKey(const Key('option-tax-usn-m9')));
      expect(f.periods, ['q1', 'm9']);
      expect(find.text('9 месяцев 2026'), findsOneWidget);
    });
  });

  group('«Налоговый календарь»', () {
    Future<TaxFixture> openCalendar(WidgetTester t) async {
      final f = await openTax(t);
      await tapVisible(t, find.byKey(const Key('tax-open-calendar')));
      return f;
    }

    testWidgets(
      'сетка декабря, выбран ближайший срок, карточка с суммой и тегом',
      (t) async {
        await openCalendar(t);
        expect(find.text('Налоговый календарь'), findsWidgets);
        expect(find.byKey(const Key('cal-month-title')), findsOneWidget);
        expect(
          t.widget<Text>(find.byKey(const Key('cal-month-title'))).data,
          'Декабрь 2026',
        );
        // ближайший срок от 14 декабря: 25 декабря, отчёт без суммы
        expect(
          t.widget<Text>(find.byKey(const Key('cal-selected-title'))).data,
          '25$nb'
          'декабря, пятница',
        );
        expect(
          find.byKey(
            const Key(
              'cal-card-2026-12-25-Уведомление об исчисленных налогах и взносах',
            ),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('cal-tag-unknown')), findsWidgets);
        expect(find.byKey(const Key('cal-day-2026-12-25')), findsOneWidget);
        expect(
          find.byKey(const Key('cal-dot-2026-12-25-unknown')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cal-dot-2026-12-28-known')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('cal-dot-2026-12-26-known')), findsNothing);
      },
    );

    testWidgets('выбор даты показывает сумму и тег её срока', (t) async {
      await openCalendar(t);
      await tapVisible(t, find.byKey(const Key('cal-day-2026-12-28')));
      expect(
        t.widget<Text>(find.byKey(const Key('cal-selected-title'))).data,
        '28$nb'
        'декабря, понедельник',
      );
      expect(
        t.widget<Text>(find.byKey(const Key('cal-card-amount'))).data,
        '42${nb}091$nb₽',
      );
      expect(find.byKey(const Key('cal-tag-known')), findsWidgets);
      await tapVisible(t, find.byKey(const Key('cal-day-2026-12-10')));
      expect(find.byKey(const Key('cal-no-deadlines')), findsOneWidget);
      expect(find.text('В этот день сроков нет.'), findsOneWidget);
    });

    testWidgets('стрелки месяцев: назад на один, вперёд до последнего срока', (
      t,
    ) async {
      await openCalendar(t);
      String title() =>
          t.widget<Text>(find.byKey(const Key('cal-month-title'))).data!;
      Future<void> tapArrow(String k) async {
        await tapVisible(t, find.byKey(Key(k)));
      }

      await tapArrow('cal-prev');
      expect(title(), 'Ноябрь 2026');
      await tapArrow('cal-prev');
      expect(
        title(),
        'Ноябрь 2026',
        reason: 'дальше одного месяца назад нельзя',
      );
      for (final m in [
        'Декабрь 2026',
        'Январь 2027',
        'Февраль 2027',
        'Март 2027',
        'Апрель 2027',
      ]) {
        await tapArrow('cal-next');
        expect(title(), m);
      }
      await tapArrow('cal-next');
      expect(title(), 'Апрель 2027', reason: 'последний месяц со сроком');
    });

    testWidgets('легенда одной строкой и список ближайших сроков', (t) async {
      await openCalendar(t);
      final legend = find.byKey(const Key('cal-legend'));
      for (final w in [
        'сумма известна',
        'оценка',
        'без суммы',
        'напоминание',
      ]) {
        expect(
          find.descendant(of: legend, matching: find.text(w)),
          findsOneWidget,
        );
      }
      expect(find.text('Все ближайшие сроки'), findsOneWidget);
      // в списке три срока и «Ещё 1 срок»
      expect(find.byKey(const Key('cal-more')), findsOneWidget);
      expect(find.text('Ещё 1 срок'), findsOneWidget);
      expect(
        find.byKey(const Key('cal-list-2027-04-28-Аванс по УСН')),
        findsNothing,
      );
      await tapVisible(t, find.byKey(const Key('cal-more')));
      expect(
        find.byKey(const Key('cal-list-2027-04-28-Аванс по УСН')),
        findsOneWidget,
      );
      expect(find.text('Свернуть'), findsOneWidget);
    });

    testWidgets(
      'нажатие на напоминания открывает тот же выбор, что в «Настройках»',
      (t) async {
        await openCalendar(t);
        await tapVisible(t, find.byKey(const Key('tax-reminders')));
        expect(find.text(remindersTitle), findsWidgets);
        expect(find.byKey(const Key('reminders-oneDay')), findsOneWidget);
      },
    );

    testWidgets('напоминания: то же значение, что в настройках', (t) async {
      await openCalendar(t);
      final tile = find.byKey(const Key('tax-reminders'));
      expect(tile, findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.text('Выключены')),
        findsOneWidget,
      );
    });
  });

  group('тексты', () {
    test('ставка словами', () {
      expect(formatRate(500), '5%');
      expect(formatRate(100), '1%');
      expect(formatRate(650), '6,5%');
      expect(formatRate(605), '6,05%');
    });

    test('периоды в порядке года, фильтры календаря', () {
      expect(taxPeriodOptions.map((o) => o.$1), ['q1', 'h1', 'm9', 'year']);
      expect(taxCalendarFilters.map((o) => o.$1), [
        'all',
        'payments',
        'reports',
      ]);
    });

    test('метки суммы и срока', () {
      expect(tagLabel(TaxAmountTag.known), 'сумма известна');
      expect(tagLabel(TaxAmountTag.estimate), 'оценка');
      expect(tagLabel(TaxAmountTag.unknown), 'сумма неизвестна');
      expect(TaxAmountTag.parse('что-то новое'), TaxAmountTag.unknown);
      expect(TaxPeriodStatus.parse('что-то новое'), TaxPeriodStatus.partial);
      expect(dueNote(0), 'сегодня');
      expect(dueNote(1), 'завтра');
      expect(dueNote(11), 'через 11 дн.');
      expect(dueNote(-3), 'просрочено на 3 дн.');
    });
  });
}
