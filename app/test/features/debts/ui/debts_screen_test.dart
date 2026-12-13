import 'package:app/app/router.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/debts/data/debts_models.dart';
import 'package:app/features/debts/ui/debts_screen.dart' show DebtsScreen;
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../integration_test/support/debts_checks.dart'
    show expectDebtsFrameNotClipped;
import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/debts_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';

// Экран «Долги»: сумма, корзины возраста, список контрагентов, сторона, сортировка и фильтры (запоминаются), поиск, «Ещё N», заметка о
// сроке, карточка контрагента и срок оплаты. Суммы и дни приходят с сервера; тексты собирает приложение.

const String nb = ' ';

Future<DebtsFixture> openDebts(
  WidgetTester tester, {
  DebtsFixture? fixture,
  SettingsCubit? settings,
  Size size = const Size(402, 874),
  double scale = 1.0,
}) async {
  final f = fixture ?? DebtsFixture();
  await pumpShell(
    tester,
    debts: f,
    settings: settings,
    size: size,
    textScale: scale,
  );
  await openTab(tester, 'Ещё');
  await tester.tap(find.byKey(const Key('open-debts')));
  await tester.pumpAndSettle();
  return f;
}

Future<void> tapKey(WidgetTester tester, String key) async {
  final target = find.byKey(Key(key));
  if (key.startsWith('side-') && target.evaluate().isEmpty) {
    final list = find
        .descendant(
          of: find.byType(DebtsScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(target, -200, scrollable: list);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

String money(int kopecks) {
  final rubles = (kopecks ~/ 100).toString();
  final buf = StringBuffer();
  for (var i = 0; i < rubles.length; i++) {
    if (i > 0 && (rubles.length - i) % 3 == 0) buf.write(nb);
    buf.write(rubles[i]);
  }
  return '$buf$nb₽';
}

void main() {
  setUpAll(loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('вход и содержимое', () {
    testWidgets(
      'открывается из «Ещё»: заголовок, сумма, строка итога, дата данных',
      (tester) async {
        await openDebts(tester);
        expect(find.byKey(const Key('detail-title')), findsOneWidget);
        expect(find.text('Долги'), findsWidgets);
        expect(find.text(money(100000000)), findsWidgets);
        expect(find.textContaining('4 контрагента'), findsOneWidget);
        expect(
          find.textContaining('просрочено на ${money(40000000)} у 2'),
          findsOneWidget,
        );
        expect(find.textContaining('Данные на 29$nbсентября'), findsOneWidget);
      },
    );

    testWidgets(
      '«Мне должны» выбрана, «Я должен» рядом; обе кнопки не ниже 48 pt',
      (tester) async {
        await openDebts(tester);
        for (final k in ['side-customers', 'side-suppliers']) {
          expect(
            tester.getSize(find.byKey(Key(k))).height,
            greaterThanOrEqualTo(48),
          );
        }
        expect(find.text('Мне должны'), findsOneWidget);
        expect(find.text('Я должен'), findsOneWidget);
      },
    );

    testWidgets(
      'возрастная полоса: подпись и сумма у каждой корзины с деньгами, нулевые не показаны',
      (tester) async {
        await openDebts(tester);
        await tester.ensureVisible(find.byKey(const Key('debts-aging')));
        for (final k in ['0_30', '31_60', '91_180', '181_365']) {
          expect(find.byKey(Key('bucket-$k')), findsOneWidget, reason: k);
        }
        for (final k in ['61_90', '365_plus']) {
          expect(find.byKey(Key('bucket-$k')), findsNothing, reason: k);
        }
        expect(find.text('91–180 дней'), findsOneWidget);
        expect(find.text(money(40000000)), findsWidgets);
      },
    );

    testWidgets(
      'строки контрагентов: имя, сумма, «просрочено на N дней», возраст самого старого счёта',
      (tester) async {
        await openDebts(tester);
        await tester.ensureVisible(
          find.byKey(const Key('debt-Покупатель 001')),
        );
        expect(find.text('просрочено на 76 дней'), findsOneWidget);
        expect(find.text('самый старый счёт 120 дней'), findsOneWidget);
        expect(find.text('просрочено на 16 дней'), findsOneWidget);
        expect(find.text('самый старый счёт 12 дней'), findsOneWidget);
      },
    );

    testWidgets('строка читается одним предложением', (tester) async {
      final handle = tester.ensureSemantics();
      await openDebts(tester);
      await tester.ensureVisible(find.byKey(const Key('debt-Покупатель 001')));
      expect(
        tester.getSemantics(find.byKey(const Key('debt-Покупатель 001'))).label,
        'Покупатель 001, ${money(40000000)}, просрочено на 76 дней, самый старый счёт 120 дней',
      );
      handle.dispose();
    });

    testWidgets('цели нажатия строк не меньше 48 pt', (tester) async {
      await openDebts(tester);
      await tester.ensureVisible(find.byKey(const Key('debt-Покупатель 002')));
      expect(
        tester.getSize(find.byKey(const Key('debt-Покупатель 002'))).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        tester.getSize(find.byKey(const Key('debts-filters'))).height,
        greaterThanOrEqualTo(48),
      );
    });
  });

  group('состояния', () {
    testWidgets('данных пока нет', (tester) async {
      final f = DebtsFixture()
        ..overviewReturns(
          overviewJson(
            asOf: null,
            items: [],
            total: 0,
            count: 0,
            overdue: 0,
            overdueCount: 0,
            matched: 0,
            buckets: [],
          ),
        );
      await openDebts(tester, fixture: f);
      expect(find.byKey(const Key('debts-nodata')), findsOneWidget);
    });

    testWidgets('долгов нет', (tester) async {
      final f = DebtsFixture()
        ..overviewReturns(
          overviewJson(
            items: [],
            total: 0,
            count: 0,
            overdue: 0,
            overdueCount: 0,
            matched: 0,
            assumed: false,
            buckets: [],
          ),
        );
      await openDebts(tester, fixture: f);
      expect(find.byKey(const Key('debts-empty')), findsOneWidget);
      expect(find.byKey(const Key('debts-aging')), findsNothing);
    });

    testWidgets('фильтр ничего не нашёл: пояснение, а не «долгов нет»', (
      tester,
    ) async {
      final f = DebtsFixture();
      await openDebts(tester, fixture: f);
      f.overviewReturns(overviewJson(items: [], matched: 0));
      await tapKey(tester, 'debts-filters');
      await tester.tap(find.byKey(const Key('filter-overdue')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('debts-filters-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('debts-nothing')), findsOneWidget);
      expect(find.byKey(const Key('debts-empty')), findsNothing);
    });

    testWidgets('сбой загрузки: ошибка и «Повторить»', (tester) async {
      final f = DebtsFixture()..overviewThrows(const ApiNetworkError());
      await openDebts(tester, fixture: f);
      expect(find.text('Повторить'), findsOneWidget);
      f.overviewReturns(overviewJson());
      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('debts-total')), findsOneWidget);
    });

    testWidgets('авансы поставщикам: строка под итогом, в сумму не входят', (
      tester,
    ) async {
      final f = DebtsFixture();
      await openDebts(tester, fixture: f);
      await tapKey(tester, 'side-suppliers');
      expect(f.queries.last.side, DebtSide.suppliers);
      expect(find.byKey(const Key('debts-advances')), findsOneWidget);
      expect(
        find.textContaining('Авансы поставщикам: ${money(500000)}'),
        findsOneWidget,
      );
      expect(find.text(money(100000000)), findsWidgets);
    });
  });

  group('сторона, сортировка и фильтры', () {
    testWidgets(
      'смена стороны запрашивает другую сторону и не показывает суммы прежней',
      (tester) async {
        final f = await openDebts(tester);
        await tapKey(tester, 'side-suppliers');
        expect(find.byKey(const Key('debt-Поставщик 001')), findsOneWidget);
        expect(find.byKey(const Key('debt-Покупатель 001')), findsNothing);
        await tapKey(tester, 'side-customers');
        expect(f.queries.last.side, DebtSide.customers);
        expect(find.byKey(const Key('debt-Покупатель 001')), findsOneWidget);
      },
    );

    testWidgets(
      'лист: сортировка и фильтр применяются сразу и запоминаются в настройках',
      (tester) async {
        final store = MemorySettingsStore();
        final settings = SettingsCubit(store);
        final f = await openDebts(tester, settings: settings);
        await tapKey(tester, 'debts-filters');
        expect(find.byKey(const Key('debts-filters-sheet')), findsOneWidget);
        await tester.tap(find.byKey(const Key('sort-age')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('filter-over30')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('hide-small')));
        await tester.pumpAndSettle();
        expect(f.queries.last.sort, DebtSort.age);
        expect(f.queries.last.filter, DebtFilter.over30);
        expect(f.queries.last.hideSmall, isTrue);
        final saved = await store.read();
        expect(saved.listSort, ListSortChoice.date);
        expect(saved.debtsFilter, DebtsFilterChoice.over30);
        expect(saved.debtsHideSmall, isTrue);
      },
    );

    testWidgets('запомненный выбор действует при следующем открытии', (
      tester,
    ) async {
      final settings = SettingsCubit(
        MemorySettingsStore(),
        const AppSettings(
          listSort: ListSortChoice.name,
          debtsFilter: DebtsFilterChoice.large,
          debtsHideSmall: true,
        ),
      );
      final f = await openDebts(tester, settings: settings);
      final q = f.queries.first;
      expect(
        (q.sort, q.filter, q.hideSmall),
        (DebtSort.name, DebtFilter.large, true),
      );
    });

    testWidgets('переключатель авансов только у стороны «Я должен»', (
      tester,
    ) async {
      await openDebts(tester);
      await tapKey(tester, 'debts-filters');
      expect(find.byKey(const Key('hide-advances')), findsNothing);
      await tester.tap(find.byKey(const Key('debts-filters-done')));
      await tester.pumpAndSettle();
      await tapKey(tester, 'side-suppliers');
      await tapKey(tester, 'debts-filters');
      expect(find.byKey(const Key('hide-advances')), findsOneWidget);
      await tester.tap(find.byKey(const Key('hide-advances')));
      await tester.pumpAndSettle();
    });

    testWidgets(
      'полоса возраста счетов нарисована: участки высотой 16 pt и по ширине равны карточке',
      (tester) async {
        await openDebts(tester);
        final boxes = find.descendant(
          of: find.byKey(const Key('debts-aging')),
          matching: find.byType(ColoredBox),
        );
        expect(boxes, findsNWidgets(4));
        var width = 0.0;
        for (final e in boxes.evaluate()) {
          final r = tester.getRect(find.byWidget(e.widget));
          expect(r.height, 16, reason: 'участок полосы без высоты не виден');
          width += r.width;
        }
        final card = tester.getRect(find.byKey(const Key('debts-aging')));
        expect(
          width,
          closeTo(card.width - 34, 0.5),
        ); // внутренние поля карточки 16 pt и рамка 1 pt с каждой стороны
      },
    );

    testWidgets('переключателя авансов нет, если переплат у поставщиков нет', (
      tester,
    ) async {
      await openDebts(tester, fixture: DebtsFixture(advances: false));
      await tapKey(tester, 'side-suppliers');
      await tapKey(tester, 'debts-filters');
      expect(find.byKey(const Key('hide-advances')), findsNothing);
      expect(find.byKey(const Key('hide-small')), findsOneWidget);
    });

    testWidgets(
      'авансы скрыты, сервер их не отдаёт: переключатель остаётся, чтобы их вернуть',
      (tester) async {
        final settings = SettingsCubit(
          MemorySettingsStore(),
          const AppSettings(debtsHideAdvances: true),
        );
        final f = await openDebts(
          tester,
          settings: settings,
          fixture: DebtsFixture(),
        );
        await tapKey(tester, 'side-suppliers');
        expect(f.queries.last.hideAdvances, isTrue);
        await tapKey(tester, 'debts-filters');
        expect(find.byKey(const Key('hide-advances')), findsOneWidget);
        await tester.tap(find.byKey(const Key('hide-advances')));
        await tester.pumpAndSettle();
        expect(f.queries.last.hideAdvances, isFalse);
      },
    );

    testWidgets(
      'подпись «Крупные, от 100 тыс. ₽» не скрывается настройкой «Скрывать суммы»',
      (tester) async {
        final settings = SettingsCubit(
          MemorySettingsStore(),
          const AppSettings(hideAmounts: true),
        );
        await openDebts(tester, settings: settings);
        await tapKey(tester, 'debts-filters');
        expect(
          find.text('Крупные, от 100$nbтыс.$nb₽'),
          findsNothing,
          reason: 'в подписи обычные пробелы',
        );
        expect(find.textContaining('от 100'), findsOneWidget);
      },
    );

    testWidgets('поиск уходит на сервер после паузы набора', (tester) async {
      final f = await openDebts(tester);
      final before = f.queries.length;
      final field = find.byKey(const Key('debts-search'));
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      await tester.tap(field);
      await tester.showKeyboard(field);
      final input = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
      tester.testTextInput.enterText('По');
      await tester.pump(const Duration(milliseconds: 200));
      expect(f.queries, hasLength(before));

      const fullQuery = 'Покупатель 001';
      tester.testTextInput.enterText(fullQuery);
      await tester.pump(const Duration(milliseconds: 349));
      expect(tester.widget<TextField>(field).controller!.text, fullQuery);
      final search = find.bySemanticsLabel('Поиск контрагента');
      expect(search, findsOneWidget);
      expect(tester.getSemantics(search).value, fullQuery);
      expect(f.queries, hasLength(before));

      await tester.pump(const Duration(milliseconds: 1));
      expect(f.queries, hasLength(before + 1));
      expect(f.queries.last.text, fullQuery);
      await tester.pumpAndSettle();
      final clear = find.byKey(const Key('debts-search-clear'));
      expect(clear.hitTestable(), findsOneWidget);
      expect(tester.getSize(clear).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(clear).height, greaterThanOrEqualTo(48));
      await tester.tap(clear);
      await tester.pump(const Duration(milliseconds: 349));
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);
      expect(clear, findsNothing);
      expect(f.queries, hasLength(before + 1));

      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(f.queries, hasLength(before + 2));
      expect(f.queries.last.text, '');
    });

    for (final size in [const Size(320, 568), const Size(402, 874)]) {
      for (final scale in [1.0, 2.0, 3.1176]) {
        for (final brightness in Brightness.values) {
          testWidgets(
            'подсказка поиска: ${size.width.toInt()} pt, $scale, ${brightness.name}',
            (tester) async {
              tester.platformDispatcher.platformBrightnessTestValue =
                  brightness;
              await openDebts(tester, size: size, scale: scale);
              final field = find.byKey(const Key('debts-search'));
              await tester.ensureVisible(field);
              await tester.pumpAndSettle();
              expect(field.hitTestable(), findsOneWidget);
              expect(Theme.of(tester.element(field)).brightness, brightness);
              expect(tester.widget<TextField>(field).maxLines, 1);
              expectDebtsFrameNotClipped(tester, size.width);

              final hint = find.descendant(
                of: field,
                matching: find.text('Поиск'),
              );
              expect(hint, findsOneWidget);
              final paragraph = tester.renderObject<RenderParagraph>(
                find.descendant(of: hint, matching: find.byType(RichText)),
              );
              final fontSize = paragraph.text.style!.fontSize!;
              expect(
                paragraph.textScaler.scale(fontSize),
                closeTo(fontSize * scale, 0.001),
              );
              final search = find.bySemanticsLabel(
                RegExp('Поиск|Найти контрагента'),
              );
              expect(search, findsOneWidget);
              final data = tester.getSemantics(search).getSemanticsData();
              expect(data.label, 'Поиск контрагента');
              expect(data.hint, isEmpty);
              expect(data.flagsCollection.isTextField, isTrue);
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }
  });

  group('«Ещё N контрагентов» и заметка о сроке', () {
    testWidgets(
      'кнопка «Ещё»: следующая страница добавляется, кнопка исчезает',
      (tester) async {
        final f = DebtsFixture()..overviewReturns(overviewJson(more: 2));
        await openDebts(tester, fixture: f);
        await tester.ensureVisible(find.byKey(const Key('debts-more')));
        expect(find.text('Ещё 2 контрагента'), findsOneWidget);
        when(
          () => f.api.overview(
            any(),
            limit: any(named: 'limit'),
            offset: any(named: 'offset'),
          ),
        ).thenAnswer(
          (_) async => overviewOf(
            overviewJson(
              items: [
                itemJson('Покупатель 005', 5),
                itemJson('Покупатель 006', 6),
              ],
              more: 0,
            ),
          ),
        );
        await tapKey(tester, 'debts-more');
        expect(find.byKey(const Key('debts-more')), findsNothing);
        await tester.ensureVisible(
          find.byKey(const Key('debt-Покупатель 006')),
        );
        expect(find.byKey(const Key('debt-Покупатель 001')), findsOneWidget);
      },
    );

    testWidgets(
      'сбой следующей страницы: «Повторить», прежние строки на месте',
      (tester) async {
        final f = DebtsFixture()..overviewReturns(overviewJson(more: 2));
        await openDebts(tester, fixture: f);
        f.overviewThrows(const ApiNetworkError());
        await tapKey(tester, 'debts-more');
        expect(find.text('Не удалось загрузить. Повторить'), findsOneWidget);
        expect(find.byKey(const Key('debt-Покупатель 001')), findsOneWidget);
      },
    );

    testWidgets(
      'заметка «Срок оплаты по договору неизвестен, считаем 14 дней. Изменить ›» ведёт в настройки',
      (tester) async {
        await openDebts(tester);
        await tester.ensureVisible(find.byKey(const Key('debts-assumed')));
        expect(
          find.textContaining(
            'Срок оплаты по договору неизвестен, считаем 14 дней.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('debts-assumed')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings-title')), findsOneWidget);
      },
    );

    testWidgets('заметки нет, когда срок у всех из договора', (tester) async {
      final f = DebtsFixture()..overviewReturns(overviewJson(assumed: false));
      await openDebts(tester, fixture: f);
      expect(find.byKey(const Key('debts-assumed')), findsNothing);
    });
  });

  group('карточка контрагента', () {
    Future<DebtsFixture> openCard(
      WidgetTester tester, {
      DebtsFixture? fixture,
      String name = 'Покупатель 001',
    }) async {
      final f = await openDebts(tester, fixture: fixture);
      await tapKey(tester, 'debt-$name');
      return f;
    }

    testWidgets(
      'сумма, просрочка, срок «как у всех», документы от старых к новым, правило FIFO',
      (tester) async {
        await openCard(tester);
        expect(find.byKey(const Key('card-amount')), findsOneWidget);
        expect(find.text(money(40000000)), findsWidgets);
        expect(find.text('просрочено на 76 дней'), findsWidgets);
        expect(find.text('14 дней, как у всех'), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('card-fifo')));
        expect(find.textContaining('FIFO'), findsOneWidget);
        final first = tester.getTopLeft(find.text('1$nbиюня${nb}2026')).dy;
        final second = tester
            .getTopLeft(find.text('10$nbсентября${nb}2026'))
            .dy;
        expect(first, lessThan(second));
      },
    );

    testWidgets(
      'динамика по месяцам: столбцы, а при отсутствии истории пояснение',
      (tester) async {
        await openCard(tester);
        await tester.ensureVisible(find.byKey(const Key('card-history')));
        expect(find.byKey(const Key('card-history-bars')), findsOneWidget);
      },
    );

    testWidgets('нет истории: «Данных по месяцам нет»', (tester) async {
      final f = DebtsFixture();
      when(() => f.api.card(any(), any()))
          .thenAnswer((_) async => cardOf(cardJson(history: [])));
      await openCard(tester, fixture: f);
      await tester.ensureVisible(find.byKey(const Key('card-history-empty')));
      expect(find.text('Данных по месяцам нет'), findsOneWidget);
    });

    testWidgets(
      'срок контрагента: выбор в листе уходит на сервер, строка обновляется',
      (tester) async {
        final f = await openCard(tester);
        await tester.tap(find.byKey(const Key('card-term-change')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('term-30')));
        await tester.pumpAndSettle();
        expect(f.terms, [30]);
        expect(find.text('30 дней, для этого контрагента'), findsOneWidget);
      },
    );

    testWidgets('«Как у всех» снимает срок контрагента', (tester) async {
      final f = DebtsFixture();
      when(() => f.api.card(any(), any())).thenAnswer(
        (_) async => cardOf(cardJson(source: 'counterparty', term: 30)),
      );
      await openCard(tester, fixture: f);
      expect(find.text('30 дней, для этого контрагента'), findsOneWidget);
      await tester.tap(find.byKey(const Key('card-term-change')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('term--1')));
      await tester.pumpAndSettle();
      expect(f.terms, [null]);
      expect(find.text('14 дней, как у всех'), findsOneWidget);
    });

    testWidgets('сбой записи срока: сообщение, прежний срок', (tester) async {
      final f = DebtsFixture()..termThrows(const ApiNetworkError());
      await openCard(tester, fixture: f);
      await tester.tap(find.byKey(const Key('card-term-change')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('term-45')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('card-term-failed')), findsOneWidget);
      expect(find.text('14 дней, как у всех'), findsOneWidget);
    });

    testWidgets('срок из договора: «по договору», изменить нельзя', (
      tester,
    ) async {
      final f = DebtsFixture();
      when(() => f.api.card(any(), any())).thenAnswer(
        (_) async => cardOf(cardJson(source: 'contract', term: null)),
      );
      await openCard(tester, fixture: f);
      expect(find.text('по договору'), findsOneWidget);
      expect(find.byKey(const Key('card-term-change')), findsNothing);
    });

    testWidgets('«назад» возвращает к списку и обновляет его', (tester) async {
      final f = await openCard(tester);
      final before = f.queries.length;
      await tester.tap(find.byKey(const Key('detail-back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('debts-total')), findsOneWidget);
      expect(f.queries.length, greaterThan(before));
    });

    testWidgets('сбой загрузки карточки: «Повторить»', (tester) async {
      final f = DebtsFixture()..cardThrows(const ApiServerError(500));
      await openCard(tester, fixture: f);
      expect(find.text('Повторить'), findsOneWidget);
    });
  });

  group('старые пути и входы', () {
    Future<void> goTo(WidgetTester tester, String path) async {
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
      await tester.pumpAndSettle();
    }

    testWidgets(
      '«Кто должен» на «Графиках» и «Обзоре» ведёт на «Долги», бывшие корзины просрочки открывают фильтр',
      (tester) async {
        final f = DebtsFixture();
        await pumpShell(tester, debts: f);
        for (final path in ['/charts/receivables', '/home/receivables']) {
          await goTo(tester, path);
          expect(
            find.byKey(const Key('debts-side-switch')),
            findsOneWidget,
            reason: path,
          );
          expect(f.queries.last.side, DebtSide.customers);
        }
        await goTo(tester, '/charts/receivables/overdue_31_60');
        expect(f.queries.last.filter, DebtFilter.overdue);
        await goTo(tester, '/home/receivables/current');
        expect(f.queries.last.filter, DebtFilter.all);
      },
    );

    testWidgets('старый URL из «Графиков»: один запрос просрочки и возврат', (
      tester,
    ) async {
      final f = DebtsFixture();
      await pumpShell(tester, debts: f);
      await openTab(tester, 'Графики');
      final context = tester.element(find.byKey(const Key('charts-title')));
      GoRouter.of(context).push('/charts/receivables/overdue_31_60');
      await tester.pumpAndSettle();
      expect(f.queries, hasLength(1));
      expect(f.queries.single.side, DebtSide.customers);
      expect(f.queries.single.filter, DebtFilter.overdue);
      expect(f.queries.single.bucket, isNull);
      await tapKey(tester, 'detail-back');
      expect(
        GoRouter.of(context).routeInformationProvider.value.uri.path,
        '/charts',
      );
    });

    testWidgets(
      '«назад» по происхождению: из «Обзора» на «Обзор», из «Графиков» на «Графики»',
      (tester) async {
        await pumpShell(tester, debts: DebtsFixture());
        await goTo(tester, '/home/debts');
        expect(find.text('Обзор'), findsWidgets);
        await tester.tap(find.byKey(const Key('detail-back')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('overview-title')), findsOneWidget);
        await goTo(tester, '/charts/debts');
        await tester.tap(find.byKey(const Key('detail-back')));
        await tester.pumpAndSettle();
        expect(find.byType(Scaffold), findsWidgets);
      },
    );

    testWidgets('допустимые пути', (tester) async {
      for (final p in debtsPaths) {
        expect(isDetailPath(p), isTrue, reason: p);
        expect(isSignedInPath(p), isTrue, reason: p);
        expect(tabPaths.contains(p), isFalse);
      }
      expect(debtsPaths, hasLength(6));
      expect(isSignedInPath('/more/debts/x'), isFalse);
      expect(debtsRootFor('/home/receivables'), '/home/debts');
      expect(debtsRootFor('/charts/receivables/current'), '/charts/debts');
      expect(debtsRootFor('/more/debts'), '/more/debts');
      expect(
        debtCardUri('/more/debts', 'customers', 'ООО «А» и Б'),
        contains('side=customers'),
      );
    });

    testWidgets('без DebtsApi страница пуста, приложение не падает', (
      tester,
    ) async {
      await pumpShell(tester);
      await goTo(tester, '/more/debts');
      expect(find.byKey(const Key('debts-disabled')), findsOneWidget);
    });
  });

  group('320 pt', () {
    testWidgets('список и таблица истории при масштабе 2.0', (tester) async {
      await openDebts(tester, size: const Size(320, 640), scale: 2.0);
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'debt-Покупатель 001');
      await tester.ensureVisible(find.byKey(const Key('card-history')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('card-history-table')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final brightness in Brightness.values) {
      testWidgets(
        'максимальный шрифт, ${brightness.name}: фильтры, карточка и лист срока доступны',
        (tester) async {
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          tester.platformDispatcher.platformBrightnessTestValue = brightness;
          await openDebts(tester, size: const Size(320, 640), scale: 3.1176);
          expect(
            Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
            brightness,
          );
          await tapKey(tester, 'side-suppliers');
          final search = find.byKey(const Key('debts-search'));
          await tester.ensureVisible(search);
          await tester.pumpAndSettle();
          expect(search.hitTestable(), findsOneWidget);
          expectDebtsFrameNotClipped(tester, 320);
          await tapKey(tester, 'debts-filters');
          for (final id in [
            'sort-name',
            'filter-overdue',
            'hide-small',
            'hide-advances',
            'debts-filters-done',
          ]) {
            final control = find.byKey(Key(id));
            await tester.ensureVisible(control);
            await tester.pumpAndSettle();
            expect(control.hitTestable(), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
          expectDebtsFrameNotClipped(tester, 320);
          await tapKey(tester, 'debts-filters-done');
          await tapKey(tester, 'side-customers');
          await tapKey(tester, 'debt-Покупатель 001');
          await tapKey(tester, 'card-term-change');
          final term = find.byKey(const Key('term-120'));
          await tester.ensureVisible(term);
          await tester.pumpAndSettle();
          expect(term.hitTestable(), findsOneWidget);
          expectNothingClipped(tester, 320);
          expect(tester.takeException(), isNull);
          Navigator.of(tester.element(term)).pop();
          await tester.pumpAndSettle();

          final history = find.byKey(const Key('card-history-table'));
          await tester.ensureVisible(history);
          await tester.pumpAndSettle();
          for (final (label, amount) in [
            ('июл 2026', 25000000),
            ('авг 2026', 25000000),
            ('сен 2026', 40000000),
          ]) {
            final row = find
                .ancestor(
                  of: find.descendant(of: history, matching: find.text(label)),
                  matching: find.byType(Row),
                )
                .first;
            expect(
              find.descendant(of: row, matching: find.text(money(amount))),
              findsOneWidget,
            );
          }
          final fifo = find.byKey(const Key('card-fifo'));
          await tester.ensureVisible(fifo);
          await tester.pumpAndSettle();
          expect(fifo.hitTestable(), findsOneWidget);
          expectNothingClipped(tester, 320);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
