import 'package:app/app/router.dart';
import 'package:app/core/format/amount_mask.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/features/charts/ui/chart_details.dart' show DetailValueRow;
import 'package:app/features/money/data/money_models.dart';
import 'package:app/features/money/ui/forecast_chart.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/clock_fixture.dart';
import '../../../support/control_fixture.dart';
import '../../../support/expenses_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/money_fixture.dart';
import '../../../support/roboto.dart';

const nb = '\u{A0}';
const minus = '\u{2212}';

Future<void> tapVisible(WidgetTester t, Finder f, {double delta = 180}) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      delta,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  expect(f.hitTestable(), findsOneWidget);
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<MoneyFixture> openMoney(
  WidgetTester t, {
  MoneyCase kind = MoneyCase.gap,
  int? receiptsWindow = 252000000,
  int? withdrawals = 450000,
  Size size = const Size(402, 874),
  double textScale = 1.0,
  SettingsCubit? settings,
  AppClock? clock,
}) async {
  final fixture = MoneyFixture(
    kind: kind,
    receiptsWindow: receiptsWindow,
    withdrawals: withdrawals,
  );
  await pumpShell(
    t,
    money: fixture.api,
    expenses: ExpensesFixture(),
    control: ControlFixture(),
    size: size,
    textScale: textScale,
    settings: settings,
    clock: clock,
  );
  await openTab(t, 'Ещё');
  await tapVisible(t, find.byKey(const Key('open-money')));
  return fixture;
}

String textOf(WidgetTester t, String key) {
  final f = find.byKey(Key(key));
  final w = t.widget(f);
  if (w is Text) return w.data!;
  return t
      .widget<Text>(find.descendant(of: f, matching: find.byType(Text)).first)
      .data!;
}

DetailValueRow row(WidgetTester t, String label) => t.widget<DetailValueRow>(
  find.byWidgetPredicate((w) => w is DetailValueRow && w.label == label),
);

void main() {
  setUpAll(loadRoboto);

  group('главный ответ сверху', () {
    testWidgets('разрыв: красная плашка со словами, дата и низшая точка', (
      t,
    ) async {
      await openMoney(t);
      expect(find.byKey(const Key('money-negative-warning')), findsOneWidget);
      expect(find.byKey(const Key('money-enough')), findsNothing);
      expect(
        textOf(t, 'money-verdict'),
        'Возможен кассовый разрыв с 30$nbсентября, до $minus'
        '712${nb}000$nb₽.',
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('денег хватает: спокойная плашка с минимумом и днём', (
      t,
    ) async {
      await openMoney(t, kind: MoneyCase.enough);
      expect(find.byKey(const Key('money-enough')), findsOneWidget);
      expect(find.byKey(const Key('money-negative-warning')), findsNothing);
      expect(
        textOf(t, 'money-verdict'),
        'Денег хватает на весь период. Минимум: 1${nb}452${nb}000$nb₽ (30$nbсентября).',
      );
    });

    testWidgets('разрыв только в осторожном сценарии назван так', (t) async {
      await openMoney(t, kind: MoneyCase.cautious);
      expect(find.byKey(const Key('money-negative-warning')), findsOneWidget);
      expect(
        textOf(t, 'money-verdict'),
        'В осторожном сценарии возможен кассовый разрыв с 2$nbоктября, до $minus'
        '24${nb}000$nb₽. В ожидаемом денег хватает.',
      );
    });
  });

  group('диапазон без копеек и ложной точности', () {
    testWidgets('«От … до …» в миллионах и тысячах, ожидаемое отдельно', (
      t,
    ) async {
      await openMoney(t, kind: MoneyCase.enough);
      expect(
        textOf(t, 'money-end-range'),
        'От 2,51$nbмлн$nb₽ до 3,59$nbмлн$nb₽',
      );
      expect(textOf(t, 'money-end-expected'), 'Ожидаемо: 3,05$nbмлн$nb₽');
      expect(find.textContaining('Остаток на 29$nbоктября'), findsOneWidget);
    });

    testWidgets('нижняя граница в тысячах, верхняя в миллионах', (t) async {
      await openMoney(t);
      expect(
        textOf(t, 'money-end-range'),
        'От 310$nbтыс.$nb₽ до 1,39$nbмлн$nb₽',
      );
    });
  });

  group('кнопка и ближайшие события', () {
    testWidgets('«Как посчитан прогноз» — настоящая кнопка, не ниже 48 pt', (
      t,
    ) async {
      final fixture = await openMoney(t);
      final button = find.byKey(const Key('money-open-forecast'));
      await t.ensureVisible(button);
      expect(
        find.widgetWithText(FilledButton, 'Как посчитан прогноз'),
        findsOneWidget,
      );
      expect(find.text('Разобрать прогноз'), findsNothing);
      expect(t.getSize(button).height, greaterThanOrEqualTo(48));
      await tapVisible(t, button);
      expect(find.text('Прогноз'), findsWidgets);
      expect(fixture.horizons, [30, 30]);
    });

    testWidgets(
      'три строки: дата, кому, сумма со знаком; «Все события» ведёт на «Прогноз»',
      (t) async {
        await openMoney(t);
        await t.ensureVisible(find.text('Ближайшие события'));
        for (final (label, amount) in [
          (
            'Поставщик 017',
            '$minus'
                '900${nb}000$nb₽',
          ),
          (
            'Поставщик 021',
            '$minus'
                '300${nb}000$nb₽',
          ),
          (
            'Налог УСН',
            '$minus'
                '250${nb}000$nb₽',
          ),
        ]) {
          final r = row(t, label);
          expect(r.value, amount, reason: label);
          expect(r.notes.length, 2, reason: label);
        }
        expect(find.widgetWithText(DetailValueRow, 'Зарплата'), findsNothing);
        expect(row(t, 'Поставщик 017').notes.first, contains('30$nbсентября'));
        expect(
          row(t, 'Поставщик 017').notes.last,
          'Просрочено, срок оплаты оценён',
        );
        await tapVisible(t, find.byKey(const Key('money-all-events')));
        final title = t.element(find.byKey(const Key('detail-title')));
        expect(GoRouter.of(title).state.uri.path, forecastDetailPath);
        expect(find.widgetWithText(DetailValueRow, 'Зарплата'), findsOneWidget);
      },
    );

    testWidgets('без событий: «Событий в этом периоде нет» и без ссылки', (
      t,
    ) async {
      final fixture = MoneyFixture();
      when(() => fixture.api.forecast(any())).thenAnswer(
        (_) async => MoneyForecast.fromJson(
          forecastJson(30, kind: MoneyCase.enough, events: const []),
        ),
      );
      await pumpShell(t, money: fixture.api);
      await openTab(t, 'Ещё');
      await tapVisible(t, find.byKey(const Key('open-money')));
      expect(find.text('Событий в этом периоде нет'), findsOneWidget);
      expect(find.byKey(const Key('money-all-events')), findsNothing);
    });
  });

  group('ключевые цифры и оговорка', () {
    testWidgets(
      'запас в днях, известные платежи, поступления, изъято из кассы, оговорка',
      (t) async {
        await openMoney(t);
        await t.ensureVisible(find.text('Ключевые цифры'));
        expect(row(t, 'Запас хода').value, '17$nbдней');
        // долги и налог без платежей по средним: 900 000 + 300 000 + 250 000 ₽
        expect(row(t, 'Известные платежи').value, '1${nb}450${nb}000$nb₽');
        // 9 000 000 коп. в день за 30 дней
        expect(row(t, 'Ожидаемые поступления').value, '2${nb}700${nb}000$nb₽');
        expect(row(t, 'Изъято из кассы (30 дн.)').value, '4${nb}500$nb₽');
        await t.ensureVisible(find.byKey(const Key('money-disclaimer')));
        expect(textOf(t, 'money-disclaimer'), moneyDisclaimer);
        expect(moneyDisclaimer.endsWith('.'), isTrue);
      },
    );

    testWidgets('«Изъято из кассы» только при ненулевой сумме', (t) async {
      for (final amount in <int?>[0, null]) {
        await openMoney(t, withdrawals: amount);
        await t.ensureVisible(find.text('Ключевые цифры'));
        expect(
          find.text('Изъято из кассы (30 дн.)'),
          findsNothing,
          reason: '$amount',
        );
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets(
      'нет данных о запасе хода и о поступлениях: «Нет данных», не нули',
      (t) async {
        final fixture = MoneyFixture(receiptsWindow: null);
        when(() => fixture.api.forecast(any())).thenAnswer(
          (_) async => MoneyForecast.fromJson(
            forecastJson(30, receiptsWindow: null, runway: null),
          ),
        );
        await pumpShell(t, money: fixture.api);
        await openTab(t, 'Ещё');
        await tapVisible(t, find.byKey(const Key('open-money')));
        await t.ensureVisible(find.text('Ключевые цифры'));
        expect(row(t, 'Запас хода').value, 'Нет данных');
        expect(row(t, 'Ожидаемые поступления').value, 'Нет данных');
        expect(
          find.text(
            'Нет полных данных о поступлениях за 28 дней: прогноз без них.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('нет снимков остатка: «Данных пока нет», без графика', (
      t,
    ) async {
      final fixture = MoneyFixture();
      when(() => fixture.api.forecast(any()))
          .thenAnswer((_) async => MoneyForecast.fromJson(noMoneyForecastJson));
      await pumpShell(t, money: fixture.api);
      await openTab(t, 'Ещё');
      await tapVisible(t, find.byKey(const Key('open-money')));
      expect(find.text('Данных пока нет'), findsOneWidget);
      expect(find.byKey(const Key('money-forecast-range')), findsNothing);
      expect(find.byKey(const Key('money-verdict')), findsNothing);
    });
  });

  group('данные устарели', () {
    testWidgets(
      'через 10 дней после даты данных плашка на всех трёх экранах, свежие данные без плашки',
      (t) async {
        await openMoney(t, clock: clockDaysAfterFixtureData(10));
        expect(find.textContaining('Они могли устареть'), findsOneWidget);
        await tapVisible(t, find.byKey(const Key('money-open-forecast')));
        expect(find.textContaining('Они могли устареть'), findsOneWidget);
        await tapVisible(t, find.byKey(const Key('detail-back')), delta: -180);
        await tapVisible(t, find.byKey(const Key('money-open-flow')));
        expect(find.textContaining('Они могли устареть'), findsOneWidget);
      },
    );

    testWidgets('свежие данные: плашки нет', (t) async {
      await openMoney(t);
      expect(find.textContaining('Они могли устареть'), findsNothing);
    });
  });

  group('график', () {
    testWidgets(
      'нажатие выбирает день: дата, диапазон и ожидаемое под графиком',
      (t) async {
        await openMoney(t, kind: MoneyCase.enough);
        final chart = find.byKey(const Key('money-forecast-range'));
        await t.ensureVisible(chart);
        expect(textOf(t, 'money-chart-info'), forecastChartHint);
        final box = t.getRect(chart);
        // правая граница области рисования — последний день прогноза
        await t.tapAt(Offset(box.right - 10, box.center.dy));
        await t.pumpAndSettle();
        expect(
          textOf(t, 'money-chart-info'),
          '29$nbокт: от 2,51$nbмлн$nb₽ до 3,59$nbмлн$nb₽, ожидаемо 3,05$nbмлн$nb₽',
        );
        // левее «Сегодня» дней прогноза нет: выбирается сегодняшний
        final again = t.getRect(chart);
        await t.tapAt(Offset(again.left + 40, again.center.dy));
        await t.pumpAndSettle();
        expect(textOf(t, 'money-chart-info'), startsWith('29$nbсен: '));
      },
    );

    testWidgets(
      'одна фраза для чтения с экрана: итог, минимум, без перечисления точек',
      (t) async {
        final handle = t.ensureSemantics();
        await openMoney(t, kind: MoneyCase.enough);
        final chart = find.byKey(const Key('money-forecast-range'));
        await t.ensureVisible(chart);
        final node = t.getSemantics(
          find.ancestor(of: chart, matching: find.byType(Semantics)).first,
        );
        final speech = node.label;
        expect(
          speech,
          'График остатка на 30 дней. Сейчас 1${nb}500${nb}000$nb₽. '
          'На 29$nbоктября от 2${nb}510${nb}000$nb₽ до 3${nb}590${nb}000$nb₽, ожидаемо 3${nb}050${nb}000$nb₽. '
          'Минимум по осторожному сценарию 1${nb}452${nb}000$nb₽, 30$nbсентября.',
        );
        handle.dispose();
      },
    );

    testWidgets('легенда одной строкой, без длинного описания', (t) async {
      await openMoney(t);
      await t.ensureVisible(find.text(forecastLegend));
      expect(find.text(forecastLegend), findsOneWidget);
      expect(find.textContaining('Горизонтальная черта'), findsNothing);
    });

    test('шкала: ноль в диапазоне только когда он действительно виден', () {
      // все значения выше нуля: деления не доходят до нуля, линии нуля нет
      final enough = MoneyForecast.fromJson(
        forecastJson(30, kind: MoneyCase.enough),
      );
      expect(ForecastChartModel(enough).zeroVisible, isFalse);
      expect(ForecastChartModel(enough).ticks.first, greaterThan(0));
      // разрыв: ряд уходит в минус, ноль внутри деления
      final gap = MoneyForecast.fromJson(forecastJson(30));
      final model = ForecastChartModel(gap);
      expect(model.zeroVisible, isTrue);
      expect(model.ticks.first, lessThan(0));
      expect(model.ticks.last, greaterThan(0));
    });

    test('подписи шкалы и событий при «Скрывать суммы»: суммы не рисуются', () {
      final f = MoneyForecast.fromJson(forecastJson(30));
      final model = ForecastChartModel(f);
      expect(tickLabels(model, hide: true), isEmpty);
      final shown = tickLabels(model, hide: false);
      expect(shown, hasLength(model.ticks.length));
      expect(shown.every((t) => t.isNotEmpty), isTrue);
      final e = f.events.first;
      expect(eventCaption(e, hide: true), '30\u{A0}сен');
      expect(
        eventCaption(e, hide: false),
        '30\u{A0}сен · \u2212900\u{A0}тыс.\u{A0}₽',
      );
      expect(maskAmounts(eventCaption(e, hide: false)), contains('•••'));
    });

    test('история: только последние 14 дней и только до даты данных', () {
      final m = ForecastChartModel(
        MoneyForecast.fromJson(forecastJson(30, kind: MoneyCase.enough)),
      );
      expect(m.first, -forecastHistoryDays);
      expect(m.historyPoints.every((p) => p.$1 < 0 && p.$1 >= -14), isTrue);
      expect(m.historyPoints, hasLength(14));
    });
  });

  group('скрывать суммы', () {
    testWidgets('вердикт, диапазон, события и ключевые цифры без цифр', (
      t,
    ) async {
      final cubit = SettingsCubit(
        MemorySettingsStore(),
        const AppSettings(hideAmounts: true),
      );
      addTearDown(cubit.close);
      await openMoney(t, settings: cubit);
      for (final key in [
        'money-verdict',
        'money-end-range',
        'money-end-expected',
      ]) {
        final shown = textOf(t, key);
        expect(shown, contains(amountMaskText), reason: key);
        expect(shown, isNot(matches(RegExp(r'\d\s?₽'))), reason: key);
      }
      await t.ensureVisible(find.text('Ключевые цифры'));
      expect(row(t, 'Известные платежи').value, contains(amountMaskText));
    });
  });

  group('«Прогноз»: расчёт по шагам и откуда разброс', () {
    testWidgets('сценарии переключаются, шаги сходятся с платежами сценария', (
      t,
    ) async {
      await openMoney(t);
      await tapVisible(t, find.byKey(const Key('money-open-forecast')));
      // ожидаемый: остаток 200 000, поступления 2 700 000, долги 1 200 000, налоги 250 000, зарплата 600 000, остаток на конец 850 000
      expect(
        row(t, 'Поступления: 100% от среднего за 28 дней').value,
        '2${nb}700${nb}000$nb₽',
      );
      expect(
        row(t, 'Минус долги поставщикам').value,
        '$minus'
        '1${nb}200${nb}000$nb₽',
      );
      expect(
        row(t, 'Минус налоги и взносы').value,
        '$minus'
        '250${nb}000$nb₽',
      );
      expect(
        row(t, 'Минус зарплата, аренда и другое по средним').value,
        '$minus'
        '600${nb}000$nb₽',
      );
      expect(row(t, 'Остаток на 29$nbоктября').value, '850${nb}000$nb₽');
      await tapVisible(
        t,
        find.byKey(const Key('option-forecast-scenario-optimistic')),
      );
      expect(
        row(t, 'Поступления: 120% от среднего за 28 дней').value,
        '3${nb}240${nb}000$nb₽',
      );
      expect(row(t, 'Остаток на 29$nbоктября').value, '1${nb}390${nb}000$nb₽');
      await tapVisible(
        t,
        find.byKey(const Key('option-forecast-scenario-conservative')),
      );
      expect(row(t, 'Остаток на 29$nbоктября').value, '310${nb}000$nb₽');
    });

    testWidgets(
      '«Откуда разброс»: платежи общие, различаются поступления, разница сходится',
      (t) async {
        await openMoney(t);
        await tapVisible(t, find.byKey(const Key('money-open-forecast')));
        await t.ensureVisible(find.text('Откуда разброс'));
        expect(
          row(t, 'Платежи за период').value,
          '$minus'
          '2${nb}050${nb}000$nb₽',
        );
        expect(
          row(t, 'Поступления за последние 28 дней').value,
          '2${nb}520${nb}000$nb₽',
        );
        expect(row(t, 'Осторожный: 80%').value, '2${nb}160${nb}000$nb₽');
        expect(row(t, 'Оптимистичный: 120%').value, '3${nb}240${nb}000$nb₽');
        // оптимистичный минус осторожный на конец: 1 390 000 \u2212 310 000 = 1 080 000 = 3 240 000 \u2212 2 160 000
        expect(
          find.textContaining(
            'Разница между крайними сценариями: 1${nb}080${nb}000$nb₽',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('все события, что учтено и не учтено, оговорка', (t) async {
      await openMoney(t);
      await tapVisible(t, find.byKey(const Key('money-open-forecast')));
      await t.ensureVisible(find.text('Что учтено'));
      expect(find.text('• Налоги и взносы с известной суммой'), findsOneWidget);
      expect(
        find.text('• Налоги и взносы без известной суммы'),
        findsOneWidget,
      );
      await t.ensureVisible(find.byKey(const Key('money-disclaimer')));
      expect(textOf(t, 'money-disclaimer'), moneyDisclaimer);
      // внутренних терминов в человеческих подписях нет
      for (final bad in ['51', '57', 'kopecks', 'TemplateOnly']) {
        expect(find.textContaining(bad), findsNothing, reason: bad);
      }
    });
  });

  group('«Движение денег»', () {
    testWidgets(
      'водопад, пояснение «почему прибыль не равна остатку», периоды',
      (t) async {
        final fixture = await openMoney(t);
        await tapVisible(t, find.byKey(const Key('money-open-flow')));
        expect(find.byKey(const Key('money-waterfall')), findsOneWidget);
        expect(row(t, 'Остаток на начало').value, '150${nb}000$nb₽');
        expect(row(t, 'Поступления на счета').value, '+50${nb}000$nb₽');
        expect(
          row(t, 'Платежи со счетов').value,
          '$minus'
          '20${nb}000$nb₽',
        );
        expect(row(t, 'Остаток на конец').value, '180${nb}000$nb₽');
        expect(
          find.text('Почему прибыль и остаток отличаются'),
          findsOneWidget,
        );
        expect(row(t, 'Прибыль').value, '+40${nb}000$nb₽');
        expect(
          row(t, 'Ушло в кассу').value,
          '$minus'
          '10${nb}000$nb₽',
        );
        expect(row(t, 'Ожидаемое изменение остатка').value, '+30${nb}000$nb₽');
        expect(
          row(t, 'Фактическое изменение остатка').value,
          '+30${nb}000$nb₽',
        );
        // нулевую невязку не показываем
        expect(find.text('Разница без расшифровки'), findsNothing);
        await tapVisible(
          t,
          find.byKey(const Key('option-money-flow-last_month')),
        );
        await tapVisible(t, find.byKey(const Key('option-money-flow-year')));
        expect(fixture.periods, ['this_month', 'last_month', 'year']);
      },
    );

    testWidgets('ссылки на «Расходы» и «Контроль учёта»', (t) async {
      await openMoney(t);
      await tapVisible(t, find.byKey(const Key('money-open-flow')));
      for (final (key, path) in [
        ('flow-open-expenses', expensesPath),
        ('flow-open-control', controlPath),
      ]) {
        await tapVisible(t, find.byKey(Key(key)));
        final title = t.element(find.byKey(const Key('detail-title')));
        expect(GoRouter.of(title).state.uri.path, path);
        await tapVisible(t, find.byKey(const Key('detail-back')), delta: -180);
      }
    });
  });

  for (final scale in [1.0, 2.0, 3.1176]) {
    testWidgets(
      '320 pt, масштаб $scale: ничего не обрезано на всех трёх экранах',
      (t) async {
        await openMoney(t, size: const Size(320, 640), textScale: scale);
        expect(t.takeException(), isNull);
        expectNothingClipped(t, 320);
        await tapVisible(t, find.byKey(const Key('money-open-forecast')));
        expect(t.takeException(), isNull);
        expectNothingClipped(t, 320);
        await tapVisible(t, find.byKey(const Key('detail-back')), delta: -180);
        await tapVisible(t, find.byKey(const Key('money-open-flow')));
        expect(t.takeException(), isNull);
        expectNothingClipped(t, 320);
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets('обе темы: ${brightness.name}', (t) async {
      t.platformDispatcher.platformBrightnessTestValue = brightness;
      await openMoney(t);
      expect(
        Theme.of(t.element(find.byKey(const Key('detail-title')))).brightness,
        brightness,
      );
      expect(find.byKey(const Key('money-forecast-range')), findsOneWidget);
    });
  }
}
