import 'package:app/core/format/amount_mask.dart' show amountMaskText;
import 'package:app/features/money/ui/forecast_chart.dart' show forecastLegend;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../test/support/layout_checks.dart';

/// Шаги слоя симулятора для экранов «Деньги» (с «Прогнозом» и «Движением денег») и «Настройки». Помощник работает только через
/// [WidgetTester] и функцию [settle]; поэтому те же шаги гоняются без симулятора в виджет-тесте на подставном сервере
/// (`test/integration_support/money_settings_driver_test.dart`). Числа прогноза в слое не сверяются: демо-данные и дата меняются,
/// а сверка с независимым расчётом сделана в тестах сервера (`TestForecastKnownEventsMatchDemoDataset`, `TestForecastRegularPaymentsMatchDemoDataset`)
/// и виджетов. Здесь проверяется, что экраны открываются на настоящем сервере, показывают главное и не обрезаны на масштабах.
class MoneySettingsDriver {
  MoneySettingsDriver(this.tester, this.settle, {this.width = 402});

  final WidgetTester tester;
  final Future<void> Function() settle;
  final double width;

  Finder key(String id) => find.byKey(Key(id));

  Future<void> show(Finder finder, {String? name}) async {
    var guard = 0;
    if (finder.evaluate().isEmpty) {
      // список ленивый: строка могла остаться выше текущей прокрутки, поэтому поиск идёт сверху вниз
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await settle();
    }
    while (finder.evaluate().isEmpty) {
      final scrollable = find.byType(Scrollable).first;
      final state = tester.state<ScrollableState>(scrollable);
      final p = state.position;
      if (p.pixels >= p.maxScrollExtent - 0.5 || guard++ > 80) {
        fail(
          '«${name ?? finder.describeMatch(Plurality.one)}» не построено и после прокрутки до конца',
        );
      }
      p.jumpTo(
        (p.pixels + p.viewportDimension * 0.7).clamp(0.0, p.maxScrollExtent),
      );
      await settle();
    }
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.2);
    await settle();
  }

  Future<void> tap(Finder finder, {String? name}) async {
    await show(finder, name: name);
    expect(
      finder.hitTestable(),
      findsOneWidget,
      reason: 'нажимается: ${name ?? finder.describeMatch(Plurality.one)}',
    );
    await tester.tap(finder);
    await settle();
  }

  Future<void> top() async {
    final state = tester.state<ScrollableState>(find.byType(Scrollable).first);
    state.position.jumpTo(0);
    await settle();
  }

  String textOf(String id) => tester.widget<Text>(key(id)).data!;

  Future<void> back() async {
    await top();
    await tap(key('detail-back'));
  }

  /// «Ещё» → «Деньги»: главный ответ, диапазон, график, события, ключевые цифры, оговорка; переключатель горизонта; «Прогноз»;
  /// «Движение денег»; возврат на «Ещё».
  Future<void> walkMoney() async {
    await tap(key('open-money'));
    await show(key('money-verdict'), name: 'главный ответ «Денег»');
    final verdict = textOf('money-verdict');
    expect(
      verdict.startsWith('Денег хватает на весь период.') ||
          verdict.startsWith('Возможен кассовый разрыв с ') ||
          verdict.startsWith(
            'В осторожном сценарии возможен кассовый разрыв с ',
          ),
      isTrue,
      reason: 'вердикт: «$verdict»',
    );
    final gap = !verdict.startsWith('Денег хватает');
    expect(key('money-negative-warning'), gap ? findsOneWidget : findsNothing);
    expect(key('money-enough'), gap ? findsNothing : findsOneWidget);
    await show(key('money-end-range'));
    expect(textOf('money-end-range'), startsWith('От '));
    expect(textOf('money-end-expected'), startsWith('Ожидаемо: '));
    await show(key('money-forecast-range'), name: 'график прогноза');
    expect(find.text(forecastLegend), findsOneWidget);
    expect(find.text('Как посчитан прогноз'), findsOneWidget);
    expect(find.text('Разобрать прогноз'), findsNothing);
    await show(find.text('Ближайшие события'));
    await show(find.text('Ключевые цифры'));
    await show(key('money-disclaimer'));
    expect(
      textOf('money-disclaimer'),
      'Ас'
      'систент может ошибаться: проверьте у финансового специалиста.',
    );
    expect(tester.takeException(), isNull);
    expectNothingClipped(tester, width);

    // горизонт 60 и 90 дней: ответ приходит, вердикт и график на месте, затем возврат на 30
    for (final days in [60, 90, 30]) {
      await top();
      await tap(key('option-money-horizon-$days'));
      await show(key('money-verdict'), name: 'вердикт на $days дней');
      expect(key('money-forecast-range'), findsOneWidget);
    }

    await tap(key('money-open-forecast'));
    await show(find.text('Откуда разброс'), name: 'расшифровка разброса');
    for (final scenario in ['optimistic', 'conservative', 'expected']) {
      await top();
      await tap(key('option-forecast-scenario-$scenario'));
    }
    await show(find.text('Что учтено'));
    await show(find.text('Не учтено'));
    expect(tester.takeException(), isNull);
    expectNothingClipped(tester, width);
    await back();

    await show(key('money-open-flow'));
    await tap(key('money-open-flow'));
    await show(key('money-waterfall'), name: 'водопад движения денег');
    for (final period in ['last_month', 'year', 'this_month']) {
      await top();
      await tap(key('option-money-flow-$period'));
      await show(key('money-waterfall'));
    }
    await show(find.text('Почему прибыль и остаток отличаются'));
    expect(tester.takeException(), isNull);
    expectNothingClipped(tester, width);
    await back();
    await back();
    expect(key('open-money'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }

  /// «Ещё» → «Настройки»: все строки на месте; «Скрывать суммы» включается, сумма на «Долгах» заменяется на «•••», затем настройка
  /// возвращается (она хранится на устройстве и должна быть исходной для следующего масштаба).
  Future<void> walkSettings({bool checkDebts = true}) async {
    await tap(key('open-settings'));
    await show(key('settings-title'));
    for (final id in [
      'setting-theme',
      'setting-text-size',
      'setting-change-pin',
      'setting-auto-lock',
      'setting-hide-amounts',
      'setting-reminders',
      'setting-list-sort',
      'setting-cloud',
      'setting-support',
      'setting-about',
    ]) {
      await show(key(id), name: id);
    }
    expect(tester.takeException(), isNull);
    expectNothingClipped(tester, width);

    var changed = false;
    try {
      await tap(key('setting-hide-amounts'));
      changed = true;
      await settingsBack();
      if (checkDebts) {
        await tap(key('open-debts'));
        await show(key('debts-summary'), name: 'сводка «Долгов»');
        final summary = find.descendant(
          of: key('debts-summary'),
          matching: find.byType(Text),
        );
        final texts = [
          for (final t in tester.widgetList<Text>(summary)) t.data ?? '',
        ];
        expect(
          texts.any((t) => t.contains(amountMaskText)),
          isTrue,
          reason: 'суммы скрыты: $texts',
        );
        expect(
          texts.any((t) => RegExp(r'\d\s?₽').hasMatch(t)),
          isFalse,
          reason: 'цифры с рублём не должны остаться: $texts',
        );
        await back();
      }
    } finally {
      if (changed) {
        await tap(key('open-settings'));
        await tap(key('setting-hide-amounts'));
        await settingsBack();
      }
    }
    expect(key('open-settings'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }

  Future<void> settingsBack() async {
    await top();
    await tap(key('settings-back'));
  }

  /// Адрес текущего экрана (для проверок возврата).
  Uri get location =>
      GoRouter.of(tester.element(find.byType(Scaffold).first)).state.uri;
}
