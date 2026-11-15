import 'dart:async';

import 'package:app/app/router.dart' show DetailOrigin;
import 'package:app/app/money_loader.dart';
import 'package:app/app/skeleton_layouts.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/money.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/charts/bloc/chart_cubit.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_cards.dart' show ChartBigNumber;
import 'package:app/features/charts/ui/chart_widgets.dart' show ChartSemantics;
import 'package:app/features/charts/ui/chart_details.dart'
    show DetailOriginScope;
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:app/features/charts/ui/debtors_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../support/charts_fixture.dart';
import '../../../support/layout_checks.dart' show expectNothingClipped;
import '../../../support/roboto.dart';
import '../../../support/scroll_checks.dart';
import '../../../support/word_checks.dart';

// Экран списка должников корзины отдельно от роутера: состояния (загрузка, ошибка, пусто, данные), строка должника (имя до двух
// строк с многоточием, на крупном шрифте целиком; сумма, срок, просрочка), одна фраза для чтения с экрана, «ещё».

const double maxIosScale = 3.1176;
final String nb = String.fromCharCode(0xA0);

DebtorsChart chart({
  String bucket = 'overdue_1_30',
  List<Debtor>? items,
  DebtorsMore? more,
  int? debtors,
  int? debts,
  int? total,
  CalendarDate? asOf,
}) {
  final list = items ?? sampleDebtors(bucket).items;
  final shown = list.fold<int>(0, (s, d) => s + d.amountKopecks);
  return DebtorsChart(
    asOf: asOf ?? chartsAsOf,
    bucket: bucket,
    totalKopecks: total ?? shown + (more?.amountKopecks ?? 0),
    debtsCount: debts ?? list.length + (more?.count ?? 0),
    debtorsCount: debtors ?? list.length + (more?.count ?? 0),
    items: list,
    more: more,
    summaryText: 'Строка сервера про корзину.',
    speechText: 'Подпись сервера про корзину.',
  );
}

Debtor debtor(
  String name,
  int kopecks, {
  String? due = '2026-09-10',
  int? days = 19,
}) => Debtor(
  name: name,
  amountKopecks: kopecks,
  dueDate: due == null ? null : CalendarDate.tryParse(due),
  daysOverdue: days,
);

Future<ChartCubit<DebtorsChart>> pumpScreen(
  WidgetTester tester,
  Future<DebtorsChart> Function() load, {
  String bucket = 'overdue_1_30',
  double width = 402,
  double scale = 1.0,
  double height = 30000,
  bool settle = true,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  late ChartCubit<DebtorsChart> cubit;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: BlocProvider(
        create: (_) =>
            cubit = ChartCubit<DebtorsChart>(loader: (_) => load())..load(),
        child: DebtorsScreen(bucket: bucket),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return cubit;
}

Finder row(int i) => find.byKey(Key('detail-row-$i'));

/// Сколько строк абзаца видно на экране (по рамкам знаков).
int visibleLines(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)).first,
  );
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(
      baseOffset: 0,
      extentOffset: paragraph.text.toPlainText().length,
    ),
  );
  return {for (final b in boxes) b.top.round()}.length;
}

void main() {
  setUpAll(loadRoboto);

  group('шапка и состояния', () {
    testWidgets(
      'заголовок — название корзины, «Данные на …», кнопка «‹ Кто должен»',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(
          tester,
          () async => chart(bucket: 'overdue_31_60'),
          bucket: 'overdue_31_60',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('detail-title'))).data,
          agingBucketLabel('overdue_31_60'),
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('detail-subtitle'))).data,
          chartsAsOfText(chartsAsOf),
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('detail-back')),
            matching: find.text(receivablesCardTitle),
          ),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel(backToReceivablesLabel), findsOneWidget);
        expect(find.bySemanticsLabel(backToChartsLabel), findsNothing);
        expect(
          tester.getSize(find.byKey(const Key('detail-back'))).height,
          greaterThanOrEqualTo(48),
        );
        handle.dispose();
      },
    );

    testWidgets(
      'iOS (с отскоком): список загружен, листаем вниз до конца и назад — ни заглушки, ни индикатора, ни новых запросов',
      (tester) async {
        await onIos(() async {
          var calls = 0;
          await pumpScreen(tester, () async {
            calls++;
            return chart(
              items: [
                for (var i = 0; i < 12; i++) debtor('Должник $i', 10000000 + i),
              ],
            );
          }, height: 500);
          expect(calls, 1);
          await scrollDownAndBackWithoutLoading(tester, apis: []);
          expect(calls, 1, reason: 'запросов при прокрутке не прибавилось');
        });
      },
    );

    testWidgets('загрузка: заглушка вместо списка, ни строк, ни ошибки', (
      tester,
    ) async {
      final done = Completer<DebtorsChart>();
      await pumpScreen(tester, () => done.future, settle: false);
      expect(find.byKey(const Key('detail-title')), findsOneWidget);
      expect(row(0), findsNothing);
      expect(find.text('Повторить'), findsNothing);
      // заглушка по форме списка: число, строка и строки «имя и сумма», без индикатора
      expect(find.byType(DebtorsSkeleton), findsOneWidget);
      expect(find.byType(MoneyLoader), findsNothing);
      done.complete(chart());
      await tester.pumpAndSettle();
      expect(row(0), findsOneWidget);
    });

    testWidgets(
      'высота заглушки близка к высоте списка из нескольких должников (страница не прыгает)',
      (tester) async {
        double contentHeight() => tester
            .getSize(
              find.byWidgetPredicate(
                (w) => w.runtimeType.toString().startsWith('DetailData'),
              ),
            )
            .height;
        await pumpScreen(
          tester,
          () async => chart(
            items: [
              debtor('Первый', 120000000),
              debtor('Второй', 90000000),
              debtor('Третий', 70000000),
              debtor('Четвёртый', 50000000),
            ],
          ),
        );
        final real = contentHeight();
        await tester.pumpWidget(const SizedBox());
        final done = Completer<DebtorsChart>();
        await pumpScreen(tester, () => done.future, settle: false);
        final skeleton = contentHeight();
        expect(
          (skeleton - real).abs(),
          lessThanOrEqualTo(real * 0.08),
          reason: 'заглушка $skeleton, список $real',
        );
        done.complete(chart());
        await tester.pumpAndSettle();
      },
    );

    testWidgets('ошибка: «Повторить», после повтора список', (tester) async {
      var calls = 0;
      await pumpScreen(tester, () async {
        calls++;
        if (calls == 1) throw const ApiNetworkError();
        return chart();
      });
      expect(find.text('Повторить'), findsOneWidget);
      expect(row(0), findsNothing);
      expect(find.byKey(const Key('detail-title')), findsOneWidget);
      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();
      expect(find.text('Повторить'), findsNothing);
      expect(row(0), findsOneWidget);
      expect(calls, 2);
    });

    testWidgets('пусто: текст сервера, без строк и без «Должники»', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        () async => chart(items: const []),
        bucket: 'no_due_date',
      );
      expect(find.text('Строка сервера про корзину.'), findsOneWidget);
      expect(row(0), findsNothing);
      expect(find.text(debtorsListTitle), findsNothing);
      expect(find.byType(ChartBigNumber), findsNothing);
      expect(find.byType(ChartSemantics), findsOneWidget);
      handle.dispose();
    });
  });

  group('итог и строки', () {
    testWidgets(
      'крупное число — итог корзины, подпись сервера, два числа подписаны',
      (tester) async {
        await pumpScreen(
          tester,
          () async => chart(
            items: [debtor('Альфа', 50000000), debtor('Бета', 25000000)],
          ),
        );
        expect(
          tester.widget<ChartBigNumber>(find.byType(ChartBigNumber)).text,
          formatKopecks(75000000),
        );
        expect(find.text('Строка сервера про корзину.'), findsOneWidget);
        expect(
          find.text('$debtorsCountLabel: 2. $debtsCountLabel: 2.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('должников меньше, чем долгов: оба числа названы отдельно', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        () async =>
            chart(items: [debtor('Альфа', 50000000)], debts: 4, debtors: 1),
      );
      expect(
        find.text('$debtorsCountLabel: 1. $debtsCountLabel: 4.'),
        findsOneWidget,
      );
    });

    testWidgets('строка: имя, сумма, срок и просрочка; порядок как у сервера', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        () async => chart(
          items: [
            debtor('ООО «Крупный»', 90000000, due: '2026-09-10', days: 19),
            debtor('ИП Мелкий', 123456, due: '2026-09-28', days: 1),
          ],
        ),
      );
      expect(
        find.descendant(of: row(0), matching: find.text('ООО «Крупный»')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row(0),
          matching: find.text(formatKopecks(90000000)),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row(0),
          matching: find.text('Срок: 10$nbсентября 2026'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row(0),
          matching: find.text('Просрочено: 19$nbдней'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row(1),
          matching: find.text('Просрочено: 1$nbдень'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(row(0)).dy,
        lessThan(tester.getTopLeft(row(1)).dy),
      );
    });

    testWidgets('срок не указан: ни срока, ни просрочки', (tester) async {
      await pumpScreen(
        tester,
        () async => chart(
          bucket: 'no_due_date',
          items: [debtor('Без срока', 70000, due: null, days: null)],
        ),
        bucket: 'no_due_date',
      );
      expect(
        find.descendant(
          of: row(0),
          matching: find.text('Срок оплаты не указан'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Просрочено'), findsNothing);
    });

    testWidgets('не просрочено: срок есть, просрочки нет', (tester) async {
      await pumpScreen(
        tester,
        () async => chart(
          bucket: 'current',
          items: [debtor('Будущий', 70000, due: '2026-10-10', days: 0)],
        ),
        bucket: 'current',
      );
      expect(
        find.descendant(
          of: row(0),
          matching: find.text('Срок: 10$nbоктября 2026'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Просрочено'), findsNothing);
    });

    testWidgets(
      'возраст не определён: срок есть, просрочка null — не «0 дней»',
      (tester) async {
        await pumpScreen(
          tester,
          () async => chart(
            bucket: 'unknown',
            items: [debtor('Неизвестно', 70000, due: '2026-09-01', days: null)],
          ),
          bucket: 'unknown',
        );
        expect(
          find.descendant(
            of: row(0),
            matching: find.text('Срок: 1$nbсентября 2026'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Просрочено'), findsNothing);
      },
    );

    testWidgets('«ещё»: строка после списка с числом должников и суммой', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        () async => chart(
          items: [for (var i = 0; i < 20; i++) debtor('Д$i', 1000 - i)],
          more: const DebtorsMore(count: 4, amountKopecks: 120000000),
        ),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('detail-more'))).data,
        'Ещё 4$nbдолжника на сумму ${formatKopecks(120000000)}',
      );
      expect(row(19), findsOneWidget);
      expect(row(20), findsNothing);
    });

    testWidgets('«ещё» нет, когда все должники в списке', (tester) async {
      await pumpScreen(tester, () async => chart());
      expect(find.byKey(const Key('detail-more')), findsNothing);
    });

    testWidgets('строки списка не нажимаются и без шеврона', (tester) async {
      await pumpScreen(tester, () async => chart());
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
      expect(
        find.descendant(of: row(0), matching: find.byType(InkWell)),
        findsNothing,
      );
    });
  });

  group('обновление и «назад» без страницы под экраном', () {
    testWidgets('потянуть вниз перезапрашивает список', (tester) async {
      var calls = 0;
      final cubit = await pumpScreen(tester, () async {
        calls++;
        return chart();
      }, height: 800);
      expect(calls, 1);
      await tester.fling(
        find.byType(Scrollable).first,
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(cubit.state.data, isNotNull);
    });

    Future<void> pumpSolo(WidgetTester tester, DetailOrigin origin) async {
      final router = GoRouter(
        initialLocation: '/solo',
        routes: [
          GoRoute(
            path: '/solo',
            builder: (_, _) => DetailOriginScope(
              origin: origin,
              child: BlocProvider(
                create: (_) =>
                    ChartCubit<DebtorsChart>(loader: (_) async => chart())
                      ..load(),
                child: const DebtorsScreen(bucket: 'overdue_1_30'),
              ),
            ),
          ),
          GoRoute(
            path: '/home/receivables',
            builder: (_, _) => const Text('ОБЗОР-ДЕБИТОРКА'),
          ),
          GoRoute(
            path: '/charts/receivables',
            builder: (_, _) => const Text('ГРАФИКИ-ДЕБИТОРКА'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(theme: buildAppTheme(), routerConfig: router),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('открыто с «Обзора»: «назад» ведёт на /home/receivables', (
      tester,
    ) async {
      await pumpSolo(tester, DetailOrigin.overview);
      await tester.tap(find.byKey(const Key('detail-back')));
      await tester.pumpAndSettle();
      expect(find.text('ОБЗОР-ДЕБИТОРКА'), findsOneWidget);
    });

    testWidgets('открыто с «Графиков»: «назад» ведёт на /charts/receivables', (
      tester,
    ) async {
      await pumpSolo(tester, DetailOrigin.charts);
      await tester.tap(find.byKey(const Key('detail-back')));
      await tester.pumpAndSettle();
      expect(find.text('ГРАФИКИ-ДЕБИТОРКА'), findsOneWidget);
    });
  });

  group('склонение дней и должников', () {
    test('просрочка: 1, 2, 4, 5, 11, 12, 21, 22, 25, 111', () {
      final want = {
        1: 'день',
        2: 'дня',
        4: 'дня',
        5: 'дней',
        11: 'дней',
        12: 'дней',
        21: 'день',
        22: 'дня',
        25: 'дней',
        111: 'дней',
        101: 'день',
      };
      for (final e in want.entries) {
        expect(debtorDaysText(e.key), '${e.key}$nb${e.value}');
      }
    });

    test('должники: 1, 2, 5, 11, 21', () {
      final want = {
        1: 'должник',
        2: 'должника',
        5: 'должников',
        11: 'должников',
        21: 'должник',
      };
      for (final e in want.entries) {
        expect(debtorsCountText(e.key), '${e.key}$nb${e.value}');
      }
    });

    test('строка просрочки: нет у null, нуля и отрицательного', () {
      expect(debtorOverdueText(null), isNull);
      expect(debtorOverdueText(0), isNull);
      expect(debtorOverdueText(-3), isNull);
      expect(debtorOverdueText(3), 'Просрочено: 3$nbдня');
    });
  });

  group('имя должника переносится целиком на любом масштабе, ничего не обрезается', () {
    const long =
        'Общество с ограниченной ответственностью «Строительная монтажная корпорация Северо-Западного округа города Санкт-Петербурга»';

    Finder nameFinder() =>
        find.descendant(of: row(0), matching: find.text(long));

    for (final scale in [1.0, 2.0, maxIosScale]) {
      testWidgets(
        'масштаб $scale: без ограничения строк и многоточия, видно всё имя',
        (tester) async {
          await pumpScreen(
            tester,
            () async => chart(items: [debtor(long, 12345678)]),
            scale: scale,
          );
          final t = tester.widget<Text>(nameFinder());
          expect(t.maxLines, isNull);
          expect(t.overflow, isNot(TextOverflow.ellipsis));
          final paragraph = tester.renderObject<RenderParagraph>(
            find
                .descendant(of: nameFinder(), matching: find.byType(RichText))
                .first,
          );
          expect(paragraph.didExceedMaxLines, isFalse);
          // длинное имя занимает больше двух строк: прежнее «две строки с многоточием» здесь обрезало бы его
          expect(visibleLines(tester, nameFinder()), greaterThan(2));
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('короткое имя — одна строка', (tester) async {
      await pumpScreen(
        tester,
        () async => chart(items: [debtor('ИП Мелкий', 1)]),
      );
      expect(
        visibleLines(
          tester,
          find.descendant(of: row(0), matching: find.text('ИП Мелкий')),
        ),
        1,
      );
    });

    for (final scale in [1.0, 2.0, maxIosScale]) {
      testWidgets(
        'масштаб $scale: ничего не обрезается (правило проекта, проверка раскладки слоёв)',
        (tester) async {
          await pumpScreen(
            tester,
            () async => chart(items: [debtor(long, 12345678)]),
            scale: scale,
          );
          expectNothingClipped(tester, 402);
        },
      );
    }
  });

  group('для чтения с экрана — одна фраза на строку с полным именем', () {
    const long =
        'Общество с ограниченной ответственностью «Строительная монтажная корпорация Северо-Западного округа города Санкт-Петербурга»';

    testWidgets(
      'имя, сумма, срок, просрочка в одной подписи; тексты внутри строки не читаются отдельно',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(
          tester,
          () async => chart(
            items: [
              debtor(long, 12345678, due: '2026-09-10', days: 19),
              debtor('Короткий', 500, due: null, days: null),
            ],
          ),
        );
        final first = tester.getSemantics(row(0)).getSemanticsData().label;
        expect(
          first,
          '$long, ${formatKopecks(12345678)}, срок 10$nbсентября 2026, просрочено 19$nbдней',
        );
        final second = tester.getSemantics(row(1)).getSemanticsData().label;
        expect(
          second,
          'Короткий, ${formatKopecks(500)}, срок оплаты не указан',
        );
        // отдельных узлов с текстом сумм и сроков внутри строки нет
        expect(find.bySemanticsLabel(formatKopecks(12345678)), findsNothing);
        expect(find.bySemanticsLabel('Просрочено: 19$nbдней'), findsNothing);
        handle.dispose();
      },
    );

    testWidgets('не просрочено — без слова «просрочено» в фразе', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(
        tester,
        () async => chart(
          bucket: 'current',
          items: [debtor('Будущий', 1000, due: '2026-10-10', days: 0)],
        ),
        bucket: 'current',
      );
      expect(
        tester.getSemantics(row(0)).getSemanticsData().label,
        isNot(contains('просрочено')),
      );
      handle.dispose();
    });

    testWidgets('подпись карточки итога — speech_text сервера, одна на экран', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(tester, () async => chart());
      expect(find.byType(ChartSemantics), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == 'Подпись сервера про корзину.',
        ),
        findsOneWidget,
      );
      handle.dispose();
    });
  });

  group('раскладка: слова не рвутся, ничего не вылезает', () {
    for (final width in [320.0, 360.0, 402.0]) {
      for (final scale in [1.0, 2.0, maxIosScale]) {
        testWidgets('${width.toInt()} pt, масштаб $scale', (tester) async {
          await pumpScreen(
            tester,
            () async => chart(
              items: [
                debtor('ООО «Меридиан»', 123456789, due: '2026-10-10', days: 0),
                debtor('ИП Крылов А.В.', 98765432, due: '2026-08-25', days: 35),
              ],
              more: const DebtorsMore(count: 3, amountKopecks: 4567800),
            ),
            width: width,
            scale: scale,
          );
          expect(tester.takeException(), isNull);
          final key =
              '${width.toInt()}|${scale == maxIosScale ? '3.12' : scale}';
          final measured = {for (final f in wordsThatDoNotFit(tester)) f.word};
          expect(
            brokenWords(tester),
            measured,
            reason: '$key: способы расходятся',
          );
          expect(
            measured,
            debtorsKnownBroken[key] ?? const <String>{},
            reason: '$key: слова шире колонки',
          );
        });
      }
    }
  });
}

/// Слова, шире колонки на самой узкой ширине при максимуме шрифта. Новые записи без причины не добавляются.
/// Единственная запись: 320 pt при 3,12, колонка 254 pt, слова «Просрочено:» (11 знаков) и «3 должника» (число и слово склеены
/// неразрывным пробелом) шире неё. На 360 и 402 pt слов шире колонки нет. Та же ситуация, что в `detailsKnownBroken`.
const Map<String, Set<String>> debtorsKnownBroken = {
  '320|3.12': {'Просрочено:', '3\u00A0должника'},
};
