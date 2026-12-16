import 'package:app/app/detail_top_bar.dart' show detailBackShortLabel;
import 'package:app/app/shell.dart' show AppNavBar;
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/money.dart';
import 'package:app/features/debts/bloc/debts_cubit.dart';
import 'package:app/features/debts/ui/debts_messages.dart';
import 'package:app/features/debts/ui/debts_screen.dart' show DebtsScreen;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../test/support/layout_checks.dart';
import 'e2e_support.dart';

/// Проверяет разметку кадра и границы символов подсказки в пустом поле.
void expectDebtsFrameNotClipped(WidgetTester tester, double width) {
  final field = find.byKey(const Key('debts-search'));
  if (field.evaluate().isNotEmpty &&
      tester.widget<TextField>(field).controller!.text.isEmpty) {
    final hint = find.descendant(of: field, matching: find.byType(Text));
    expect(hint, findsOneWidget, reason: 'подсказка пустого поиска');
    final text = tester.widget<Text>(hint).data!;
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: hint, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse, reason: 'подсказка обрезана');
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    expect(boxes, hasLength(1), reason: 'подсказка целиком в одной строке');
    final glyphs = MatrixUtils.transformRect(
      paragraph.getTransformTo(null),
      boxes.single.toRect(),
    );
    final bounds = tester.getRect(field).intersect(tester.getRect(hint));
    expect(glyphs.width, greaterThan(0));
    expect(
      bounds.inflate(0.5).contains(glyphs.topLeft) &&
          bounds.inflate(0.5).contains(glyphs.bottomRight),
      isTrue,
      reason: 'подсказка выходит за границы поля: $glyphs вне $bounds',
    );
  }
  expectNothingClipped(tester, width);
}

/// Адрес для сравнения с ожидаемым [want]: у ожидаемого без запроса берётся только путь (`Uri(path:)` не оставляет пустого «?»).
Uri routeComparable(Uri got, Uri want) =>
    want.hasQuery ? got : Uri(path: got.path);

/// Отмечена ли строка листа фильтров «Долгов» (`sort-…`, `filter-…`): признак `selected` лежит у `Semantics` внутри строки, а ключ
/// стоит на самой строке, поэтому ищется потомок ключа, а не предок (предок ключа это лист, у него признака нет).
bool? debtOptionSelected(WidgetTester tester, Finder option) => tester
    .widget<Semantics>(
      find.descendant(of: option, matching: find.byType(Semantics)).first,
    )
    .properties
    .selected;

class DebtsReader {
  DebtsReader(this.e) : tester = e.tester;

  final E2e e;
  final WidgetTester tester;

  Finder key(String id) => find.byKey(Key(id));
  Finder row(String name) => key('debt-$name');
  Finder get rows => find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('debt-'),
    description: 'строки контрагентов',
  );

  Future<void> show(Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await e.revealInList(finder, name: finder.describeMatch(Plurality.one));
    }
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.15);
    await e.settle();
  }

  Future<void> tap(Finder finder) async {
    await show(finder);
    expect(finder.hitTestable(), findsOneWidget);
    await tester.tap(finder);
    await e.settle();
  }

  Future<void> typeSearch(String query) async {
    final field = key('debts-search');
    await tap(field);
    await tester.showKeyboard(field);
    tester.testTextInput.enterText(query);
    await e.pump();
    expect(tester.widget<TextField>(field).controller!.text, query);
  }

  Future<void> waitList() async {
    await e.pumpUntil(find.byType(DebtsScreen));
    final cubit = tester.element(find.byType(DebtsScreen)).read<DebtsCubit>();
    for (var i = 0; i < 125 && cubit.state.section.loading; i++) {
      await e.pump(const Duration(milliseconds: 200));
    }
    expect(cubit.state.section.loading, isFalse, reason: 'ответ списка долгов');
    expect(cubit.state.section.failure, isNull);
    expect(cubit.state.section.data, isNotNull);
    await e.settle();
  }

  Future<void> waitCard() => e.pumpUntilShown([
    key('card-amount'),
  ], what: 'сумма в карточке контрагента');

  Future<void> expectList(String origin) async {
    await waitList();
    await e.scrollTop();
    expect(key('detail-title'), findsOneWidget);
    expect(find.text(debtsTitle), findsWidgets);
    expect(
      find.descendant(
        of: key('detail-back'),
        // длинное название не влезает в четверть панели: правило панели «назад» (Б1) показывает «Назад»
        matching: find.byWidgetPredicate(
          (w) =>
              w is Text && (w.data == origin || w.data == detailBackShortLabel),
        ),
      ),
      findsOneWidget,
    );
    expect(find.byType(AppNavBar), findsNothing);
  }

  void expectRoute(String route) {
    final context = tester.element(find.byType(Scaffold).first);
    final want = Uri.parse(route);
    final got = GoRouter.of(context).state.uri;
    // «назад» из экрана, открытого переходом go (а не push), возвращает на корень вкладки, но go_router оставляет в адресе запрос ушедшего
    // экрана («/home?side=suppliers»): на экране это «Обзор». Для адреса без запроса сверяется путь.
    expect(routeComparable(got, want), want);
  }

  Future<void> back({String? route}) async {
    await e.scrollTop();
    await tap(key('detail-back'));
    if (route != null) expectRoute(route);
  }

  Future<void> openMore() async {
    await tester.tap(key('nav-Ещё'));
    await e.settle();
    await tap(key('open-debts'));
    await expectList(debtsBackMore);
  }

  Future<void> expectTexts(Finder scope, Iterable<String> values) async {
    await show(scope);
    for (final value in values) {
      expect(
        find.descendant(of: scope, matching: find.text(value)),
        findsOneWidget,
      );
    }
  }

  Future<void> expectSummary(Map<String, dynamic> ref, String asOf) async {
    final items = referenceItems(ref);
    final count = ref['overdue_count'] as int;
    final suffix = count == 0
        ? 'просрочки нет'
        : 'просрочено на ${formatKopecks(ref['overdue'] as int)} у $count';
    await expectTexts(key('debts-summary'), [
      formatKopecks(ref['total'] as int),
      '${counterpartiesText(items.length)}, $suffix',
      'Данные на ${formatLongDate(CalendarDate.tryParse(asOf)!)}',
    ]);
    for (final bucket in referenceItems(ref, field: 'buckets')) {
      final row = key('bucket-${bucket['key']}');
      final amount = bucket['amount'] as int;
      if (amount == 0) {
        expect(row, findsNothing);
      } else {
        await expectTexts(row, [
          bucketLabel(bucket['key'] as String),
          formatKopecks(amount),
        ]);
        expect(
          tester
              .widget<Semantics>(
                find.ancestor(of: row, matching: find.byType(Semantics)).first,
              )
              .properties
              .label,
          contains('счетов: ${bucket['count']}'),
        );
      }
    }
  }

  Future<void> expectRows(List<Map<String, dynamic>> items) async {
    await show(key('debts-filters'));
    final rowKeys = tester
        .widgetList<Widget>(rows)
        .map((w) => (w.key! as ValueKey<String>).value);
    expect(rowKeys, items.map((item) => 'debt-${item['name']}'));
    for (final item in items) {
      final overdue = item['days_overdue'] as int;
      await expectTexts(row(item['name'] as String), [
        item['name'] as String,
        formatKopecks(item['amount'] as int),
        oldestLine(item['age'] as int),
        if (overdue > 0) overdueChip(overdue),
      ]);
    }
  }

  Future<void> expectDemoCard(
    Map<String, dynamic> item,
    Map<String, dynamic> ref,
  ) async {
    await waitCard();
    expect(find.byType(AppNavBar), findsNothing);
    expect(find.text(item['name'] as String), findsOneWidget);
    final amount = formatKopecks(item['amount'] as int);
    final days = item['days_overdue'] as int;
    final overdue = days == 0 ? cardNotOverdue : overdueChip(days);
    await expectTexts(key('card-summary'), [amount, overdue]);
    await expectTexts(key('card-term'), ['по договору']);
    final history = referenceItems(ref, field: 'history');
    expect(
      history,
      isEmpty,
      reason: 'в стандартном демо нет снимков по месяцам',
    );
    await expectTexts(key('card-history'), [cardNoHistory]);
    await expectTexts(key('card-documents'), [
      'Без даты документа',
      'Срок ${formatLongDate(CalendarDate.tryParse(item['due'] as String)!)}',
      amount,
      overdue,
      cardFifoNote,
    ]);
    expect(
      find.descendant(
        of: key('card-documents'),
        matching: find.byType(Divider),
      ),
      findsNothing,
      reason: 'один открытый документ',
    );
  }
}

List<Map<String, dynamic>> referenceItems(
  Map<String, dynamic> ref, {
  String field = 'items',
}) => (ref[field] as List).cast<Map<String, dynamic>>();
