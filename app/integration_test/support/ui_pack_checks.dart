import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/tax/domain/calendar_view.dart' show reminderWhen;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/layout_checks.dart';
import 'money_settings_checks.dart';

/// Шаги слоя симулятора для пакета правок интерфейса 2026-12-15: налоговый календарь (сетка, дата, карточка срока, выбор напоминания,
/// фильтр, строка «Ещё N»), закреплённая панель «назад», кнопка «вверх», строки «Ещё N» в «Долгах», плашка выбора магазинов.
/// Как и [MoneySettingsDriver], работает только через [WidgetTester] и функцию [settle], поэтому те же шаги гоняются без симулятора
/// в `test/integration_support/ui_pack_driver_test.dart` на подставном сервере (только масштаб 1.0).
///
/// [grantsPermission]: можно ли ставить напоминание срока. На симуляторе `requestPermission` показывает системное окно, которое тест
/// закрыть не может и которое повисло бы на `await`; поэтому в слое [grantsPermission] ложно: меню выбора открывается, четыре варианта
/// проверяются, выбирается «Как в настройках» (разрешения не требует). Варианты «за 1 день / за 3 дня / в день срока» проходят в
/// виджет-тесте с памятной заменой планировщика.
class UiPackDriver extends MoneySettingsDriver {
  UiPackDriver(
    super.tester,
    super.settle, {
    super.width,
    this.grantsPermission = false,
    this.strict = false,
    this.requireUp = false,
  });

  final bool grantsPermission;

  /// Длинные списки обязательны (строка «Ещё N», прокрутка на два экрана для «вверх»): в виджет-тесте данные известны заранее; на симуляторе
  /// длина списков демо меняется, и короткий список не ошибка.
  final bool strict;

  /// «Вверх» обязана проверяться на каждом длинном экране (список длиннее двух экранов), а не пропускаться как для короткого списка.
  final bool requireUp;

  /// Ключи видимых виджетов, начинающиеся с [prefix] (`Key('cal-day-…')`).
  List<String> keysWith(String prefix) => [
    for (final w in tester.widgetList(
      find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> && k.value.startsWith(prefix);
      }),
    ))
      (w.key! as ValueKey<String>).value,
  ];

  Future<void> tapFirst(Finder finder, {String? name}) async {
    await show(finder.first, name: name);
    await tester.tap(finder.first);
    await settle();
  }

  /// Закреплённая панель «назад» нажимается на разных смещениях прокрутки (список прокручивается вниз, панель остаётся).
  Future<void> expectBackBarPinned() async {
    final state = tester.state<ScrollableState>(find.byType(Scrollable).first);
    final position = state.position;
    for (final fraction in [0.0, 0.4, 1.0]) {
      position.jumpTo(position.maxScrollExtent * fraction);
      await settle();
      expect(
        key('detail-back').hitTestable(),
        findsOneWidget,
        reason:
            '«назад» видна и нажимается при прокрутке ${position.pixels.round()} из ${position.maxScrollExtent.round()}',
      );
    }
    await top();
  }

  /// Кнопка «вверх»: наверху скрыта; если список длиннее двух с небольшим экранов, после прокрутки появляется, нажатие возвращает в начало.
  /// Короткий список кнопки не показывает (данные демо меняются, поэтому длина не предполагается).
  Future<void> expectScrollToTop({required String where}) async {
    double opacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: key('scroll-to-top'),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    await top();
    expect(
      key('scroll-to-top'),
      findsOneWidget,
      reason: '«вверх» на «$where» есть в дереве',
    );
    expect(opacity(), 0, reason: '«вверх» на «$where» наверху скрыта');
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    if (position.maxScrollExtent < position.viewportDimension * 2.3) {
      expect(
        requireUp,
        isFalse,
        reason:
            '«$where»: список короче двух экранов (${position.maxScrollExtent.round()} из ${position.viewportDimension.round()}), «вверх» не проверена',
      );
      return;
    }
    position.jumpTo(position.viewportDimension * 2.3);
    await settle();
    expect(opacity(), 1, reason: '«вверх» на «$where» после двух экранов');
    expect(key('scroll-to-top').hitTestable(), findsOneWidget);
    await tester.tap(key('scroll-to-top'));
    await settle();
    expect(position.pixels, 0, reason: '«вверх» на «$where» вернула в начало');
    expect(opacity(), 0, reason: '«вверх» на «$where» снова скрыта');
  }

  /// «Ещё» → «Налоги» → «Налоговый календарь»: сетка месяца, точки, дата, карточка срока, выбор напоминания, фильтр, строка «Ещё N»,
  /// закреплённая «назад», «вверх»; возврат на «Ещё».
  Future<void> walkCalendar() async {
    await tap(
      key('open-tax'),
      name: 'строка «Налоги» в «Ещё» (у демо есть налоговый профиль)',
    );
    await tap(key('tax-open-calendar'), name: 'строка «Налоговый календарь»');
    await show(key('cal-month-title'), name: 'заголовок месяца календаря');
    expect(tester.takeException(), isNull);
    expectNothingClipped(tester, width);

    // сетка: от 28 до 42 ячеек с числами, легенда одной строкой
    await show(key('cal-legend'), name: 'легенда календаря');
    final days = keysWith('cal-day-');
    expect(
      days.length,
      inInclusiveRange(28, 31),
      reason: 'дней в показанном месяце: $days',
    );

    // стрелки: если есть куда листать, месяц меняется, обратная стрелка возвращает прежний
    final monthBefore = textOf('cal-month-title');
    if (tester.widget<IconButton>(key('cal-next')).onPressed != null) {
      await tap(key('cal-next'));
      expect(
        textOf('cal-month-title'),
        isNot(monthBefore),
        reason: 'стрелка вперёд меняет месяц',
      );
      await tap(key('cal-prev'));
      expect(
        textOf('cal-month-title'),
        monthBefore,
        reason: 'стрелка назад возвращает месяц',
      );
    }

    // месяц с точками: листаем вперёд, пока не найдём срок (не больше шести раз)
    var dots = keysWith('cal-dot-');
    var guard = 0;
    while (dots.isEmpty &&
        guard++ < 6 &&
        key('cal-next').evaluate().isNotEmpty) {
      await tap(key('cal-next'));
      dots = keysWith('cal-dot-');
    }
    expect(
      dots,
      isNotEmpty,
      reason: 'в календаре демо-клиента нет ни одного срока с точкой',
    );
    final date = RegExp(r'cal-dot-(\d{4}-\d{2}-\d{2})-')
        .firstMatch(dots.first)!
        .group(1)!;
    await tap(key('cal-day-$date'), name: 'дата со сроком $date');
    expect(
      keysWith('cal-card-$date-'),
      isNotEmpty,
      reason: 'под сеткой карточка срока даты $date',
    );
    expect(key('cal-selected-title'), findsOneWidget);
    expect(
      keysWith('cal-tag-'),
      isNotEmpty,
      reason: 'в карточке тег вида суммы',
    );

    // дата без сроков: «В этот день сроков нет»
    final plain = [
      for (final d in keysWith('cal-day-'))
        if (!dots.any((k) => k.startsWith('cal-dot-${d.substring(8)}-'))) d,
    ];
    if (plain.isNotEmpty) {
      await tap(key(plain.first), name: 'дата без сроков');
      expect(key('cal-no-deadlines'), findsOneWidget);
      await tap(key('cal-day-$date'));
    }

    // напоминание срока: меню из четырёх вариантов
    await show(key('cal-reminder-when').first, name: 'строка «Напомнить»');
    final subtitleBefore = _subtitle();
    await tapFirst(key('cal-reminder-when'));
    for (final id in ['inherit', '1', '3', '0']) {
      expect(
        key('cal-choice-$id'),
        findsOneWidget,
        reason: 'в меню напоминания нет варианта «$id»',
      );
    }
    if (grantsPermission) {
      final due = CalendarDate.tryParse(date)!;
      for (final d in [1, 3, 0]) {
        await tester.tap(key('cal-choice-$d'));
        await settle();
        expect(
          _subtitle(),
          reminderWhen(d, due),
          reason: 'подпись напоминания «$d»',
        );
        await tapFirst(key('cal-reminder-when'));
      }
    }
    await tester.tap(key('cal-choice-inherit'));
    await settle();
    expect(key('cal-choice-inherit'), findsNothing, reason: 'меню закрылось');
    expect(
      _subtitle(),
      subtitleBefore,
      reason: '«Как в настройках» возвращает прежнюю подпись',
    );

    // список «Все ближайшие сроки» и строка «Ещё N срока»
    final calMore =
        key('cal-more').evaluate().isNotEmpty || (await _scrollTo('cal-more'));
    expect(
      calMore || !strict,
      isTrue,
      reason: 'у списка сроков должна быть строка «Ещё N срока»',
    );
    if (calMore) {
      final label = tester
          .widget<Text>(
            find.descendant(
              of: key('cal-more'),
              matching: key('more-row-label'),
            ),
          )
          .data!;
      expect(
        label,
        startsWith('Ещё '),
        reason: 'строка раскрытия списка сроков: «$label»',
      );
      await tap(key('cal-more'));
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: key('cal-more'),
                matching: key('more-row-label'),
              ),
            )
            .data,
        'Свернуть',
        reason: 'после раскрытия строка превращается в «Свернуть»',
      );
      await tap(key('cal-more'));
    }

    // фильтр «Платежи / Отчёты / Все»: данные грузятся заново, сетка остаётся
    await top();
    for (final id in ['payments', 'reports', 'all']) {
      await tap(key('option-tax-calendar-$id'), name: 'фильтр календаря «$id»');
      await show(
        key('cal-month-title'),
        name: 'месяц календаря после фильтра «$id»',
      );
    }

    await expectBackBarPinned();
    await expectScrollToTop(where: 'Налоговый календарь');
    expect(tester.takeException(), isNull);
    expectNothingClipped(tester, width);
    await back();
    expect(
      key('tax-open-calendar'),
      findsOneWidget,
      reason: 'вернулись на «Налоги»',
    );
    await back();
    expect(key('open-tax'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }

  String _subtitle() =>
      tester.widget<Text>(key('cal-reminder-subtitle').first).data!;

  Future<bool> _scrollTo(String id) async {
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    var guard = 0;
    while (key(id).evaluate().isEmpty) {
      if (position.pixels >= position.maxScrollExtent - 0.5 || guard++ > 80) {
        return false;
      }
      position.jumpTo(
        (position.pixels + position.viewportDimension * 0.7).clamp(
          0.0,
          position.maxScrollExtent,
        ),
      );
      await settle();
    }
    return true;
  }

  /// «Ещё» → «Долги»: если контрагентов больше страницы, строка «Ещё N контрагентов» подгружает следующую порцию; «вверх» и панель «назад»
  /// на длинном списке; возврат на «Ещё».
  Future<void> walkDebtsMore() async {
    await tap(key('open-debts'));
    await show(key('debts-summary'), name: 'сводка «Долгов»');
    final debtsMore = await _scrollTo('debts-more');
    expect(
      debtsMore || !strict,
      isTrue,
      reason: 'у списка контрагентов должна быть строка «Ещё N контрагентов»',
    );
    if (debtsMore) {
      final label = tester
          .widget<Text>(
            find.descendant(
              of: key('debts-more'),
              matching: key('more-row-label'),
            ),
          )
          .data!;
      expect(
        label,
        matches(RegExp(r'^Ещё \d+ контрагент')),
        reason: 'строка «Ещё N контрагентов»: «$label»',
      );
      await tap(key('debts-more'));
      expect(
        key('debts-more').evaluate().isEmpty ||
            key('debts-more').hitTestable().evaluate().isNotEmpty,
        isTrue,
      );
    }
    await expectBackBarPinned();
    await expectScrollToTop(where: 'Долги');
    await back();
    expect(key('open-debts'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }

  /// Плашка выбора магазинов на «Обзоре». У клиента без разбивки по магазинам (демо) её нет: проверяется отсутствие. С разбивкой:
  /// открыть, снять один магазин, «Готово», подпись изменилась; снова открыть, отметить «Все магазины», «Готово», вернулись к исходному.
  /// Сколько раз [walkStorePlate] меняет набор магазинов (снять один, вернуть «Все магазины»).
  static const storePlateFilterChanges = 2;

  Future<void> walkStorePlate({required bool expectPresent}) async {
    final plate = key('store-plate');
    if (!expectPresent) {
      expect(
        plate,
        findsNothing,
        reason: 'у клиента без разбивки по магазинам плашки нет',
      );
      return;
    }
    await show(plate, name: 'плашка магазинов');
    final labelBefore = textOf('store-filter-label');
    expect(labelBefore, 'Все магазины');
    await tap(key('store-filter'));
    expect(
      key('store-done'),
      findsOneWidget,
      reason: 'открытая плашка показывает «Готово»',
    );
    final rows = keysWith('store-row-')
        .where((k) => k != 'store-row-all')
        .toList();
    expect(rows, isNotEmpty, reason: 'в открытой плашке есть строки магазинов');
    await tap(key(rows.first));
    await tap(key('store-done'));
    expect(key('store-done'), findsNothing, reason: 'плашка закрылась');
    // после закрытия содержимое короче и список может сдвинуться: плашка вне экрана не построена, подводим её обратно
    await show(plate, name: 'плашка магазинов после «Готово»');
    expect(
      textOf('store-filter-label'),
      isNot(labelBefore),
      reason: 'подпись плашки показывает выбор',
    );
    await tap(key('store-filter'));
    await tap(key('store-row-all'));
    await tap(key('store-done'));
    await show(plate, name: 'плашка магазинов после «Готово»');
    expect(
      textOf('store-filter-label'),
      labelBefore,
      reason: 'выбор возвращён к «Все магазины»',
    );
  }
}
