import 'package:app/app/router.dart';
import 'package:app/core/format/amount_mask.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/app/ui/detail_page.dart' show DetailValueRow;
import 'package:app/features/money/data/money_models.dart';
import 'package:app/features/money/domain/money_view.dart';
import 'package:app/features/money/ui/forecast_chart.dart';
import 'package:app/features/money/ui/money_flow_screen.dart'
    show waterfallBarWidth;
import 'package:app/features/money/ui/money_screen.dart'
    show MoneyNumbers, moneyHowText;
import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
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
  MoneyFixture? fixture,
}) async {
  final fx =
      fixture ??
      MoneyFixture(
        kind: kind,
        receiptsWindow: receiptsWindow,
        withdrawals: withdrawals,
      );
  await pumpShell(
    t,
    money: fx.api,
    expenses: ExpensesFixture(),
    control: ControlFixture(),
    size: size,
    textScale: textScale,
    settings: settings,
    clock: clock,
  );
  await openTab(t, 'Ещё');
  await tapVisible(t, find.byKey(const Key('open-money')));
  return fx;
}

/// Прокручивает экран к началу: заголовок и подзаголовок лежат в ленивом списке и после прокрутки к кнопке не построены.
void scrollToTop(WidgetTester t) {
  t.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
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

  group('заголовок, подзаголовок и горизонт', () {
    testWidgets('«Деньги на счёте», подзаголовок с месяцем истории, кнопки', (
      t,
    ) async {
      final fixture = await openMoney(t);
      expect(find.text('Деньги на счёте'), findsWidgets);
      // история на месяц: последние 14 дней от 29 сентября, то есть с 15 сентября
      expect(
        find.text('История с сентября и прогноз на месяц вперёд'),
        findsOneWidget,
      );
      for (final label in ['Месяц', '2 месяца', '3 месяца']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('30 дней'), findsNothing);
      await tapVisible(t, find.byKey(const Key('option-money-horizon-60')));
      scrollToTop(t);
      await t.pumpAndSettle();
      expect(
        find.text('История с августа и прогноз на 2 месяца вперёд'),
        findsOneWidget,
      );
      await tapVisible(t, find.byKey(const Key('option-money-horizon-90')));
      scrollToTop(t);
      await t.pumpAndSettle();
      expect(
        find.text('История с августа и прогноз на 3 месяца вперёд'),
        findsOneWidget,
      );
      expect(fixture.horizons, [30, 60, 90]);
    });

    test('слова горизонта и длина истории', () {
      expect(horizonWord(30), 'месяц');
      expect(horizonWord(60), '2 месяца');
      expect(horizonWord(90), '3 месяца');
      expect(horizonButton(30), 'Месяц');
      expect(horizonButton(60), '2 месяца');
      expect([30, 60, 90].map(historyDaysFor).toList(), [14, 30, 45]);
      expect(
        moneySubtitle(horizon: 30, historyStart: CalendarDate(2026, 11, 30)),
        'История с ноября и прогноз на месяц вперёд',
      );
      expect(moneySubtitle(horizon: 90), 'Прогноз на 3 месяца вперёд');
    });
  });

  group('фраза: остаток сейчас и ожидаемый, диапазон', () {
    testWidgets('разрыв: числа до 0,1 млн, нижняя граница в тысячах', (
      t,
    ) async {
      await openMoney(t);
      expect(
        find.text(
          'Сейчас на счёте 200${nb}000$nb₽. На 29$nbоктября, скорее всего,',
        ),
        findsOneWidget,
      );
      // ожидаемый остаток на 29 октября 850 000 ₽: меньше миллиона, в тысячах
      expect(textOf(t, 'money-end-expected'), 'около 850$nbтыс.$nb₽');
      // нижняя 310 000 ₽ (тысячи), верхняя 1 390 000 ₽ (1,4 млн): у каждой своя единица
      expect(
        textOf(t, 'money-end-range'),
        'Диапазон: от 310$nbтыс.$nb₽ до 1,4$nbмлн$nb₽',
      );
    });

    testWidgets('денег хватает: единица один раз в конце диапазона', (t) async {
      await openMoney(t, kind: MoneyCase.enough);
      expect(textOf(t, 'money-end-expected'), 'около 3,1$nbмлн$nb₽');
      expect(textOf(t, 'money-end-range'), 'Диапазон: от 2,5 до 3,6$nbмлн$nb₽');
    });

    test('округление до 0,1 млн, тысячи и ноль', () {
      expect(
        formatTenthMillions(-510000000),
        '$minus'
        '5,1$nbмлн$nb₽',
      );
      expect(formatTenthMillions(305000000), '3,1$nbмлн$nb₽');
      expect(formatTenthMillions(100000000), '1,0$nbмлн$nb₽');
      expect(formatTenthMillions(99950000), '1,0$nbмлн$nb₽');
      expect(formatTenthMillions(99949999), '999$nbтыс.$nb₽');
      expect(formatTenthMillions(23159400), '232$nbтыс.$nb₽');
      expect(
        formatTenthMillions(-23159400),
        '$minus'
        '232$nbтыс.$nb₽',
      );
      expect(formatTenthMillions(40000), '0$nb₽');
      expect(formatTenthMillions(0), '0$nb₽');
      expect(
        formatPhraseRange(-550000000, -480000000),
        'от $minus'
        '5,5 до $minus'
        '4,8$nbмлн$nb₽',
      );
      expect(formatPhraseRange(23000000, 41000000), 'от 230 до 410$nbтыс.$nb₽');
      expect(
        formatPhraseRange(-510000000, -510000000),
        '$minus'
        '5,1$nbмлн$nb₽',
      );
      expect(
        formatPhraseRange(-100000, 150000000),
        'от $minus'
        '1$nbтыс.$nb₽ до 1,5$nbмлн$nb₽',
      );
    });
  });

  group('плашка вердикта: четыре вида, слова считает сервер', () {
    testWidgets('разрыв: красная, заголовок, подробность и причина', (t) async {
      await openMoney(t);
      expect(find.byKey(const Key('money-negative-warning')), findsOneWidget);
      expect(find.byKey(const Key('money-enough')), findsNothing);
      expect(find.byKey(const Key('money-cautious-warning')), findsNothing);
      expect(textOf(t, 'money-verdict-headline'), 'Возможен кассовый разрыв');
      expect(
        textOf(t, 'money-verdict'),
        'С 30$nbсентября денег может не хватать. Самый низкий остаток: $minus'
        '712$nbтыс.$nb₽ (3$nbоктября).',
      );
      expect(
        textOf(t, 'money-verdict-reason'),
        'Причина: просрочено 1,20$nbмлн$nb₽ поставщикам, а на счетах 200$nbтыс.$nb₽.',
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('денег хватает: зелёная, без заголовка и причины', (t) async {
      await openMoney(t, kind: MoneyCase.enough);
      expect(find.byKey(const Key('money-enough')), findsOneWidget);
      expect(find.byKey(const Key('money-negative-warning')), findsNothing);
      expect(find.byKey(const Key('money-verdict-headline')), findsNothing);
      expect(find.byKey(const Key('money-verdict-reason')), findsNothing);
      expect(
        textOf(t, 'money-verdict'),
        'Денег хватает на весь период. Самый низкий остаток: 1,45$nbмлн$nb₽ (30$nbсентября).',
      );
    });

    testWidgets(
      'прогноз ненадёжен: жёлтая, слова сервера, «хватает» не обещано',
      (t) async {
        await openMoney(t, kind: MoneyCase.unreliable);
        expect(find.byKey(const Key('money-unreliable')), findsOneWidget);
        expect(find.byKey(const Key('money-enough')), findsNothing);
        expect(find.byKey(const Key('money-negative-warning')), findsNothing);
        expect(find.byKey(const Key('money-cautious-warning')), findsNothing);
        expect(textOf(t, 'money-verdict-headline'), 'Прогноз ненадёжен');
        expect(
          textOf(t, 'money-verdict'),
          'Истории мало: прошлых месяцев для проверки 1 из 3.',
        );
        expect(find.byKey(const Key('money-verdict-reason')), findsNothing);
        // строка запаса хода не говорит «хватает на весь период»
        expect(find.text('хватает на весь период'), findsNothing);
        expect(find.text('прогноз ненадёжен'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'прогноз ненадёжен: цвета и значок осторожности, запас хода не красный',
      (t) async {
        final handle = t.ensureSemantics();
        await openMoney(t, kind: MoneyCase.unreliable);
        final plate = find.byKey(const Key('money-unreliable'));
        final palette = t.element(plate).palette;
        final box = t.widget<Container>(plate).decoration! as BoxDecoration;
        expect(box.color, palette.alertBackground);
        expect((box.border! as Border).top.color, palette.alertBorder);
        expect(
          find.descendant(
            of: plate,
            matching: find.byIcon(Icons.help_outline_rounded),
          ),
          findsOneWidget,
        );
        expect(
          t
              .widget<Text>(find.byKey(const Key('money-verdict-headline')))
              .style
              ?.color,
          palette.alertText,
        );
        // голос читает заголовок и подробность вместе
        expect(
          t.getSemantics(plate).label,
          'Прогноз ненадёжен Истории мало: прошлых месяцев для проверки 1 из 3.',
        );
        await t.ensureVisible(find.byKey(const Key('money-runway')));
        final runway = t.widget<Text>(
          find.descendant(
            of: find.byKey(const Key('money-runway')),
            matching: find.text('прогноз ненадёжен'),
          ),
        );
        expect(runway.style?.color, isNot(palette.error));
        handle.dispose();
      },
    );

    testWidgets('разрыв только в осторожном сценарии: жёлтая', (t) async {
      await openMoney(t, kind: MoneyCase.cautious);
      expect(find.byKey(const Key('money-cautious-warning')), findsOneWidget);
      expect(find.byKey(const Key('money-negative-warning')), findsNothing);
      expect(
        textOf(t, 'money-verdict-headline'),
        'Только в осторожном сценарии',
      );
      expect(
        textOf(t, 'money-verdict'),
        'С 2$nbоктября денег может не хватать. Самый низкий остаток: $minus'
        '24$nbтыс.$nb₽ (2$nbоктября). В ожидаемом сценарии денег хватает.',
      );
      // просрочки в наборе нет: причину сервер не называет
      expect(find.byKey(const Key('money-verdict-reason')), findsNothing);
    });
  });

  group('ключевые цифры и ссылки', () {
    testWidgets(
      'запас хода, известные платежи, поступления, изъято, движение',
      (t) async {
        await openMoney(t);
        Finder valueIn(String key) => find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(Text),
        );
        String rowValue(String key) =>
            (t.widgetList<Text>(valueIn(key)).last).data!;
        await t.ensureVisible(find.byKey(const Key('money-runway')));
        // разрыв со следующего дня после даты данных: хватит на один день
        expect(rowValue('money-runway'), 'хватит на 1$nbдень');
        // долги и налог без платежей по средним: 900 000 + 300 000 + 250 000 ₽
        expect(rowValue('money-known-payments'), '1,5$nbмлн$nb₽');
        // 9 000 000 коп. в день за 30 дней
        expect(rowValue('money-expected-receipts'), '2,7$nbмлн$nb₽');
        expect(rowValue('money-withdrawals'), '5$nbтыс.$nb₽');
        expect(find.text('Движение денег за месяц'), findsOneWidget);
        expect(find.text('Запас хода'), findsOneWidget);
      },
    );

    testWidgets(
      'запас хода: «денег уже не хватает» красным и «хватает на весь период»',
      (t) async {
        // разрыв с сегодняшнего дня: просроченный платёж в день данных
        final fixture = MoneyFixture();
        when(() => fixture.api.forecast(any())).thenAnswer(
          (_) async => MoneyForecast.fromJson(
            forecastJson(
              30,
              events: const [(0, 'overdue', 'Поставщик 181', 90000000)],
            ),
          ),
        );
        await pumpShell(t, money: fixture.api);
        await openTab(t, 'Ещё');
        await tapVisible(t, find.byKey(const Key('open-money')));
        await t.ensureVisible(find.byKey(const Key('money-runway')));
        final today = t.widget<Text>(
          find.descendant(
            of: find.byKey(const Key('money-runway')),
            matching: find.text('денег уже не хватает'),
          ),
        );
        expect(
          today.style?.color,
          t.element(find.byKey(const Key('money-runway'))).palette.error,
        );
        expect(find.text('денег уже не хватает'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
        await openMoney(t, kind: MoneyCase.enough);
        await t.ensureVisible(find.byKey(const Key('money-runway')));
        expect(find.text('хватает на весь период'), findsOneWidget);
      },
    );

    testWidgets('«Изъято из кассы» только при ненулевой сумме', (t) async {
      for (final amount in <int?>[0, null]) {
        await openMoney(t, withdrawals: amount);
        await t.ensureVisible(find.byKey(const Key('money-runway')));
        expect(
          find.text('Изъято из кассы (30 дн.)'),
          findsNothing,
          reason: '$amount',
        );
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('нет данных о поступлениях: «Нет данных», не нули', (t) async {
      final fixture = MoneyFixture(receiptsWindow: null);
      when(() => fixture.api.forecast(any())).thenAnswer(
        (_) async => MoneyForecast.fromJson(
          forecastJson(30, receiptsWindow: null, runway: null),
        ),
      );
      await pumpShell(t, money: fixture.api);
      await openTab(t, 'Ещё');
      await tapVisible(t, find.byKey(const Key('open-money')));
      await t.ensureVisible(find.byKey(const Key('money-runway')));
      expect(find.text('Нет данных'), findsOneWidget);
      expect(
        find.text(
          'Нет полных данных о поступлениях за 28 дней: прогноз без них.',
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      '«Изъято из кассы» и «Движение денег за месяц» ведут на «Движение денег»',
      (t) async {
        await openMoney(t);
        await tapVisible(t, find.byKey(const Key('money-withdrawals')));
        var title = t.element(find.byKey(const Key('detail-title')));
        expect(GoRouter.of(title).state.uri.path, moneyFlowPath);
        expect(
          GoRouter.of(title).state.uri.queryParameters['show'],
          'withdrawals',
        );
        await tapVisible(t, find.byKey(const Key('detail-back')), delta: -180);
        await tapVisible(t, find.byKey(const Key('money-open-flow')));
        title = t.element(find.byKey(const Key('detail-title')));
        expect(GoRouter.of(title).state.uri.path, moneyFlowPath);
        expect(GoRouter.of(title).state.uri.queryParameters, isEmpty);
      },
    );
  });

  group('«Как посчитано», «Расчёт по шагам» и оговорка', () {
    testWidgets('текст блока, ссылка ведёт на «Расчёт прогноза» с горизонтом', (
      t,
    ) async {
      final fixture = await openMoney(t);
      await t.ensureVisible(find.text('Как посчитано'));
      expect(find.text(moneyHowText), findsOneWidget);
      expect(find.text('Расчёт по шагам ›'), findsOneWidget);
      // кнопок «Разобрать прогноз» и «Как посчитан прогноз» нет
      expect(find.text('Разобрать прогноз'), findsNothing);
      expect(find.text('Как посчитан прогноз'), findsNothing);
      final link = find.byKey(const Key('money-open-forecast'));
      expect(t.getSize(link).height, greaterThanOrEqualTo(48));
      await tapVisible(t, link);
      expect(find.text('Расчёт прогноза'), findsWidgets);
      expect(fixture.horizons, [30, 30]);
    });

    testWidgets(
      'оговорка серой плашкой, текст сервера, без фразы про «8 из 10»',
      (t) async {
        await openMoney(t);
        await t.ensureVisible(find.byKey(const Key('money-disclaimer')));
        expect(textOf(t, 'money-disclaimer'), moneyDisclaimer);
        final plate = t.widget<Container>(
          find
              .ancestor(
                of: find.byKey(const Key('money-disclaimer')),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(
          (plate.decoration! as BoxDecoration).color,
          Theme.of(t.element(find.byKey(const Key('money-disclaimer'))))
                      .brightness ==
                  Brightness.light
              ? AppPalette.light.note
              : AppPalette.dark.note,
        );
        expect(moneyDisclaimer.endsWith('.'), isTrue);
        expect(find.textContaining('8 случаях'), findsNothing);
        expect(find.textContaining('из 10'), findsNothing);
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

  group('график: легенда и нажатие', () {
    testWidgets('легенда: названия, значения на конце горизонта и проценты', (
      t,
    ) async {
      await openMoney(t);
      await t.ensureVisible(find.byKey(const Key('money-legend-optimistic')));
      // конец горизонта: 310, 850 тысяч и 1,39 млн; график в тысячах и миллионах, единица по крупнейшему значению
      expect(find.text('Оптимистичный: 1,4$nbмлн$nb₽'), findsOneWidget);
      expect(find.text('Ожидаемый: 0,9$nbмлн$nb₽'), findsOneWidget);
      expect(find.text('Осторожный: 0,3$nbмлн$nb₽'), findsOneWidget);
      expect(
        find.text('верхняя граница: поступления на 20% выше обычных'),
        findsOneWidget,
      );
      expect(
        find.text(
          'самое вероятное значение: известные платежи и обычные поступления',
        ),
        findsOneWidget,
      );
      expect(
        find.text('нижняя граница: поступления на 20% ниже обычных'),
        findsOneWidget,
      );
      expect(find.text(forecastChartHint), findsOneWidget);
    });

    testWidgets('нажатие выбирает день: дата и три сценария одной строкой', (
      t,
    ) async {
      await openMoney(t, kind: MoneyCase.enough);
      final chart = find.byKey(const Key('money-forecast-range'));
      await t.ensureVisible(chart);
      expect(textOf(t, 'money-chart-info'), forecastChartHint);
      final box = t.getRect(chart);
      // правая граница области рисования: подписи концов линий справа, поэтому берём точку в области рисования
      await t.tapAt(Offset(box.right - 60, box.center.dy));
      await t.pumpAndSettle();
      final shown = textOf(t, 'money-chart-info');
      expect(
        shown,
        matches(
          RegExp(r'^\d+ \S+: оптим\. .* · ожид\. .* · осторожн\. .* млн ₽$'),
        ),
      );
      final numbers = RegExp('[$minus]?\\d+,\\d')
          .allMatches(shown)
          .map(
            (m) =>
                double.parse(m[0]!.replaceAll(minus, '-').replaceAll(',', '.')),
          )
          .toList();
      // три значения: оптимистичное не ниже ожидаемого, ожидаемое не ниже осторожного
      expect(numbers, hasLength(3));
      expect(numbers[0] >= numbers[1] && numbers[1] >= numbers[2], isTrue);
      // левее «сегодня» дней прогноза нет: выбирается сегодняшний
      final again = t.getRect(chart);
      await t.tapAt(Offset(again.left + 40, again.center.dy));
      await t.pumpAndSettle();
      expect(textOf(t, 'money-chart-info'), startsWith('29$nbсен: '));
    });

    testWidgets('одна фраза для чтения с экрана без перечисления точек', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await openMoney(t, kind: MoneyCase.enough);
      final chart = find.byKey(const Key('money-forecast-range'));
      await t.ensureVisible(chart);
      final node = t.getSemantics(
        find.ancestor(of: chart, matching: find.byType(Semantics)).first,
      );
      expect(
        node.label,
        'График остатка на 30 дней. Сейчас 1${nb}500${nb}000$nb₽. '
        'На 29$nbоктября от 2${nb}510${nb}000$nb₽ до 3${nb}590${nb}000$nb₽, ожидаемо 3${nb}050${nb}000$nb₽. '
        'Минимум по осторожному сценарию 1${nb}452${nb}000$nb₽, 30$nbсентября.',
      );
      handle.dispose();
    });
  });

  group('скрывать суммы', () {
    testWidgets('плашка, фраза, ключевые цифры и легенда без цифр', (t) async {
      final cubit = SettingsCubit(
        MemorySettingsStore(),
        const AppSettings(hideAmounts: true),
      );
      addTearDown(cubit.close);
      await openMoney(t, settings: cubit);
      for (final key in [
        'money-verdict',
        'money-verdict-reason',
        'money-end-range',
        'money-end-expected',
      ]) {
        final shown = textOf(t, key);
        expect(shown, contains(amountMaskText), reason: key);
        expect(shown, isNot(matches(RegExp(r'\d\s?₽'))), reason: key);
      }
      await t.ensureVisible(find.byKey(const Key('money-runway')));
      expect(
        find.descendant(
          of: find.byKey(const Key('money-known-payments')),
          matching: find.textContaining(amountMaskText),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('money-legend-optimistic')),
          matching: find.textContaining(amountMaskText),
        ),
        findsOneWidget,
      );
      // единицы над осью нет, выбор дня показывает только дату
      expect(find.byKey(const Key('money-chart-unit')), findsNothing);
    });
  });

  group('«Расчёт прогноза»: расчёт по шагам и откуда разброс', () {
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
      expect(row(t, 'Известные платежи').value, '1${nb}450${nb}000$nb₽');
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
      'заголовок, названия сценариев и блок «Как посчитано» те же, что на главном',
      (t) async {
        await openMoney(t);
        await tapVisible(t, find.byKey(const Key('money-open-forecast')));
        expect(find.text('Расчёт прогноза'), findsWidgets);
        expect(find.text('Прогноз'), findsNothing);
        for (final name in ['Осторожный', 'Ожидаемый', 'Оптимистичный']) {
          expect(find.text(name), findsWidgets, reason: name);
        }
        await t.ensureVisible(find.text(moneyHowText));
        expect(find.text(moneyHowText), findsOneWidget);
        expect(find.text('Что учтено'), findsOneWidget);
        expect(find.text('Не учтено'), findsOneWidget);
      },
    );

    testWidgets(
      'пустые «Что учтено» и «Не учтено»: карточек нет, остальное на месте',
      (t) async {
        final f = MoneyFixture();
        when(() => f.api.forecast(any())).thenAnswer((call) async {
          final json = forecastJson(call.positionalArguments.single as int);
          json['included'] = <String>[];
          json['excluded'] = <String>[];
          return MoneyForecast.fromJson(json);
        });
        await openMoney(t, fixture: f);
        await tapVisible(t, find.byKey(const Key('money-open-forecast')));
        await t.ensureVisible(find.text(moneyHowText));
        expect(find.text('Как посчитано'), findsOneWidget);
        expect(find.text('Что учтено'), findsNothing);
        expect(find.text('Не учтено'), findsNothing);
      },
    );

    testWidgets('только «Не учтено»: карточка «Что учтено» не рисуется', (
      t,
    ) async {
      final f = MoneyFixture();
      when(() => f.api.forecast(any())).thenAnswer((call) async {
        final json = forecastJson(call.positionalArguments.single as int);
        json['included'] = <String>[];
        return MoneyForecast.fromJson(json);
      });
      await openMoney(t, fixture: f);
      await tapVisible(t, find.byKey(const Key('money-open-forecast')));
      await t.ensureVisible(find.text('Не учтено'));
      expect(find.text('Что учтено'), findsNothing);
      expect(find.text('Не учтено'), findsOneWidget);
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
        // оптимистичный минус осторожный на конец: 1 390 000 − 310 000 = 1 080 000 = 3 240 000 − 2 160 000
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
      await t.ensureVisible(find.text('Поставщик 017'));
      expect(
        row(t, 'Поставщик 017').value,
        '$minus'
        '900${nb}000$nb₽',
      );
      expect(
        row(t, 'Поставщик 017').notes.last,
        'Просрочено, срок оплаты оценён',
      );
      expect(find.widgetWithText(DetailValueRow, 'Зарплата'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('money-disclaimer')));
      expect(textOf(t, 'money-disclaimer'), moneyDisclaimer);
      // внутренних терминов в человеческих подписях нет
      for (final bad in ['51', '57', 'kopecks', 'TemplateOnly']) {
        expect(find.textContaining(bad), findsNothing, reason: bad);
      }
    });
  });

  group('числа на трёх экранах согласованы', () {
    testWidgets('остаток, известные платежи, поступления, минимум и его день', (
      t,
    ) async {
      final report = MoneyForecast.fromJson(forecastJson(30));
      final n = MoneyNumbers(report);
      await openMoney(t);
      // главный: те же числа через компактную запись
      expect(
        textOf(t, 'money-end-expected'),
        'около ${formatTenthMillions(n.endExpected)}',
      );
      expect(
        textOf(t, 'money-verdict'),
        contains(formatCompactRubles(n.minBalance)),
      );
      expect(textOf(t, 'money-verdict'), contains(formatDayMonth(n.minDate)));
      await tapVisible(t, find.byKey(const Key('money-open-forecast')));
      // «Расчёт прогноза»: те же числа целыми рублями
      expect(row(t, 'Известные платежи').value, formatWholeRubles(n.known));
      expect(
        row(t, 'Остаток на ${formatDayMonth(n.endDate)}').value,
        formatWholeRubles(n.endExpected),
      );
      expect(
        row(t, 'Поступления: 100% от среднего за 28 дней').value,
        formatWholeRubles(n.receipts!),
      );
      await tapVisible(
        t,
        find.byKey(const Key('option-forecast-scenario-conservative')),
      );
      expect(
        find.textContaining(
          'Самый низкий остаток: ${formatWholeRubles(n.minBalance)} (${formatDayMonth(n.minDate)})',
        ),
        findsOneWidget,
      );
      // округлённое на главном экране равно целому рублёвому на втором
      expect(
        formatTenthMillions(n.known),
        formatTenthMillions((n.known + 50) ~/ 100 * 100),
      );
    });
  });

  group('«Движение денег»', () {
    test('ширина полосы водопада: ненулевое значение не уже 4 pt, нуль и «нет данных» без полосы', () {
      expect(waterfallBarWidth(300, 0.5, 1), 150);
      expect(waterfallBarWidth(300, 1, 1), 300);
      expect(waterfallBarWidth(300, 0.001, 1), 4);
      expect(waterfallBarWidth(300, 0.0, 5), 4);
      expect(waterfallBarWidth(300, 0.0, 0), 0);
      expect(waterfallBarWidth(300, 0.0, null), 0);
      expect(waterfallBarWidth(3, 0.5, 1), 3, reason: 'не шире дорожки');
    });

    testWidgets(
      'у каждой из четырёх полос своя дорожка на всю ширину, шкала общая',
      (t) async {
        await openMoney(t);
        await tapVisible(t, find.byKey(const Key('money-open-flow')));
        final tracks = find.byKey(const Key('waterfall-track'));
        final bars = find.byKey(const Key('waterfall-bar'));
        expect(tracks, findsNWidgets(4));
        expect(bars, findsNWidgets(4));
        final trackWidth = t.getSize(tracks.first).width;
        for (var i = 0; i < 4; i++) {
          expect(t.getSize(tracks.at(i)).width, trackWidth);
          expect(t.getSize(tracks.at(i)).height, greaterThanOrEqualTo(8));
        }
        // 150, 50, 20 и 180 тысяч на общей шкале 180: доли от внутренней ширины дорожки (без рамки в 1 pt)
        // дорожка светлая, с тонким контуром, цвета из токенов темы (не белая на белом)
        final palette = t.element(tracks.first).palette;
        for (var i = 0; i < 4; i++) {
          final d =
              t.widget<Container>(tracks.at(i)).decoration! as BoxDecoration;
          expect(d.color, palette.note, reason: 'заливка дорожки $i');
          expect(d.border, isNotNull, reason: 'контур дорожки $i');
          expect((d.border! as Border).top.color, palette.cardBorder);
        }
        final inner = trackWidth - 2;
        final want = [150 / 180, 50 / 180, 20 / 180, 1.0];
        for (var i = 0; i < 4; i++) {
          expect(
            t.getSize(bars.at(i)).width,
            closeTo(inner * want[i], 0.6),
            reason: 'полоса $i',
          );
          expect(t.getSize(bars.at(i)).width, greaterThanOrEqualTo(4));
        }
      },
    );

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

    testWidgets(
      'оплаты картами, ещё не на счёте: своя строка и часть ожидаемого изменения остатка',
      (t) async {
        // прибыль +40 000, в пути +20 000, ушло в кассу −10 000: ожидаемое изменение +50 000
        final fixture = MoneyFixture(
          flow: {
            ...moneyFlowJson,
            'card_transit_kopecks': 2000000,
            'change_kopecks': 5000000,
          },
        );
        await openMoney(t, fixture: fixture);
        await tapVisible(t, find.byKey(const Key('money-open-flow')));
        expect(
          row(t, 'Оплаты картами, ещё не на счёте').value,
          '+20${nb}000$nb₽',
        );
        expect(row(t, 'Ожидаемое изменение остатка').value, '+50${nb}000$nb₽');
        // деньги в пути не смешаны с выплатами собственнику, займами и взносами
        expect(row(t, 'Выплаты собственнику, займы, взносы').value, '0$nb₽');
      },
    );

    testWidgets(
      'оплаты картами в пути: нуль и старый ответ без поля не показываются',
      (t) async {
        for (final flow in [
          {...moneyFlowJson, 'card_transit_kopecks': 0},
          {...moneyFlowJson}..remove('card_transit_kopecks'),
        ]) {
          await openMoney(t, fixture: MoneyFixture(flow: flow));
          await tapVisible(t, find.byKey(const Key('money-open-flow')));
          expect(find.text('Оплаты картами, ещё не на счёте'), findsNothing);
          expect(
            row(t, 'Ожидаемое изменение остатка').value,
            '+30${nb}000$nb₽',
          );
          await t.pumpWidget(const SizedBox());
        }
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

    testWidgets('обе темы, прогноз ненадёжен: ${brightness.name}', (t) async {
      t.platformDispatcher.platformBrightnessTestValue = brightness;
      await openMoney(t, kind: MoneyCase.unreliable);
      expect(find.byKey(const Key('money-unreliable')), findsOneWidget);
      expect(find.byKey(const Key('money-verdict-headline')), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
