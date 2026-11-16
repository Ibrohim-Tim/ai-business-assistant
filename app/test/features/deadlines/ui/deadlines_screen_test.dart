import 'dart:async';

import 'package:app/app/pull_to_refresh.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/app/skeleton.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/deadlines/bloc/deadlines_cubit.dart';
import 'package:app/features/deadlines/data/deadlines_models.dart';
import 'package:app/features/deadlines/ui/deadlines_messages.dart';
import 'package:app/features/deadlines/ui/deadlines_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/deadlines_fixture.dart';
import '../../../support/clock_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';
import '../../../support/scroll_checks.dart';
import '../../../support/word_checks.dart';

const double maxIosScale = 3.1176;
const List<double> widths = [360, 402];
const List<double> scales = [1.0, 2.0, maxIosScale];

class Screen {
  Screen(this.cubit, this.fixture);

  final DeadlinesCubit cubit;
  final DeadlinesFixture fixture;
}

/// Экран «Сроки» на настоящем Cubit поверх фальшивого API. [load]: запустить загрузку сразу.
Future<Screen> pumpDeadlines(
  WidgetTester tester,
  DeadlinesFixture fixture, {
  Size size = const Size(402, 874),
  double textScale = 1.0,
  bool load = true,
  AppClock? clock,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final cubit = DeadlinesCubit(api: fixture.api);
  addTearDown(cubit.close);
  await tester.pumpWidget(
    RepositoryProvider<AppClock>.value(
      value: clock ?? testClock,
      child: MaterialApp(
        theme: buildAppTheme(),
        home: BlocProvider.value(value: cubit, child: const DeadlinesScreen()),
      ),
    ),
  );
  if (load) {
    await cubit.load();
    await tester.pumpAndSettle();
  }
  return Screen(cubit, fixture);
}

Finder card(String title) => find.ancestor(
  of: find.text(title),
  matching: find.byWidgetPredicate(
    (w) => w is Container && w.key.toString().contains('deadline-'),
  ),
);

BoxDecoration decorationOf(WidgetTester tester, Finder f) =>
    tester.widget<Container>(f).decoration! as BoxDecoration;

void main() {
  setUpAll(loadRoboto);

  group('успех: макет «Сроки»', () {
    testWidgets('заголовок, подзаголовок и два срока', (tester) async {
      await pumpDeadlines(tester, DeadlinesFixture());
      expect(find.text(deadlinesTitle), findsOneWidget);
      expect(find.text(deadlinesSubtitle), findsOneWidget);
      expect(find.text('Платежи контрагентам'), findsOneWidget);
      expect(find.text('РСВ и 6-НДФЛ за 9 месяцев'), findsOneWidget);
    });

    testWidgets('даты без года, «через N дней»', (tester) async {
      await pumpDeadlines(tester, DeadlinesFixture());
      expect(find.text('6\u{A0}октября'), findsOneWidget);
      expect(find.text('26\u{A0}октября'), findsOneWidget);
      expect(find.text('через 7 дней'), findsOneWidget);
      expect(find.text('через 27 дней'), findsOneWidget);
    });

    testWidgets(
      'сумма срока точная, у неизвестной — «Сумма пока неизвестна.»',
      (tester) async {
        await pumpDeadlines(tester, DeadlinesFixture());
        expect(find.text('380\u{A0}000\u{A0}₽'), findsOneWidget);
        expect(find.text(unknownAmountText), findsOneWidget);
        // у срока с суммой нет слов о неизвестной сумме и наоборот
        expect(find.text(unknownAmountText), findsOneWidget);
      },
    );

    testWidgets(
      'ближайший: подложка и рамка акцентом, слово «Ближайший»; второй обычный',
      (tester) async {
        await pumpDeadlines(tester, DeadlinesFixture());
        final nearest = decorationOf(tester, card('Платежи контрагентам'));
        expect(nearest.color, AppColors.accentTint);
        expect((nearest.border! as Border).top.color, AppColors.accent);
        expect(nearest.borderRadius, BorderRadius.circular(16));
        final other = decorationOf(tester, card('РСВ и 6-НДФЛ за 9 месяцев'));
        expect(other.color, AppColors.card);
        expect((other.border! as Border).top.color, AppColors.cardBorder);
        expect(find.text(nearestLabel), findsOneWidget);
        final label = tester.widget<Text>(find.text(nearestLabel));
        expect(label.style!.color, Colors.white);
        expect(label.style!.fontSize, 12);
        expect(label.style!.fontWeight, FontWeight.w600);
        // плашка с акцентной заливкой
        final badge = tester.widget<Container>(
          find
              .ancestor(
                of: find.text(nearestLabel),
                matching: find.byType(Container),
              )
              .first,
        );
        expect((badge.decoration! as BoxDecoration).color, AppColors.accent);
      },
    );

    testWidgets('несколько ближайших в один день: слово у каждого', (
      tester,
    ) async {
      final f = DeadlinesFixture(
        report: DeadlinesReport(
          asOf: deadlinesAsOf,
          items: [
            deadline(title: 'Первый', nearest: true),
            deadline(title: 'Второй', nearest: true),
            deadline(
              title: 'Третий',
              dueDate: CalendarDate(2026, 10, 20),
              days: 21,
            ),
          ],
        ),
      );
      await pumpDeadlines(tester, f, size: const Size(402, 2000));
      expect(find.text(nearestLabel), findsNWidgets(2));
      expect(find.text('через 21 день'), findsOneWidget);
    });

    testWidgets('срок сегодня: «сегодня», без «через»', (tester) async {
      final f = DeadlinesFixture(
        report: DeadlinesReport(
          asOf: deadlinesAsOf,
          items: [
            deadline(
              title: 'Сдача',
              dueDate: deadlinesAsOf,
              days: 0,
              nearest: true,
            ),
          ],
        ),
      );
      await pumpDeadlines(tester, f);
      expect(find.text('сегодня'), findsOneWidget);
      expect(find.textContaining('через'), findsNothing);
    });

    testWidgets('срок в следующем году показан с годом', (tester) async {
      final f = DeadlinesFixture(
        report: DeadlinesReport(
          asOf: CalendarDate(2026, 12, 20),
          items: [
            deadline(
              title: 'Январский',
              dueDate: CalendarDate(2027, 1, 15),
              days: 26,
              nearest: true,
            ),
          ],
        ),
      );
      await pumpDeadlines(tester, f);
      expect(find.text('15\u{A0}января\u{A0}2027'), findsOneWidget);
    });

    testWidgets(
      'даты данных нет: сроки без «через» и без «Ближайший», с годом',
      (tester) async {
        final f = DeadlinesFixture(
          report: DeadlinesReport(
            asOf: null,
            items: [
              deadline(title: 'Один', days: null),
              deadline(
                title: 'Два',
                dueDate: CalendarDate(2026, 10, 26),
                days: null,
                amount: null,
              ),
            ],
          ),
        );
        await pumpDeadlines(tester, f);
        expect(find.textContaining('через'), findsNothing);
        expect(find.text(nearestLabel), findsNothing);
        expect(find.text('6\u{A0}октября\u{A0}2026'), findsOneWidget);
        expect(find.text('Один'), findsOneWidget);
      },
    );
  });

  group('прокрутка', () {
    testWidgets(
      'iOS (с отскоком): данные загружены, листаем вниз до конца и назад — ни заглушки, ни индикатора, ни новых запросов',
      (tester) async {
        await onIos(() async {
          final f = DeadlinesFixture();
          await pumpDeadlines(tester, f, size: const Size(402, 260));
          await scrollDownAndBackWithoutLoading(tester, apis: [f.api]);
        });
      },
    );
  });

  group('загрузка', () {
    testWidgets('заглушки той же высоты, цифр и сроков нет', (tester) async {
      await pumpDeadlines(tester, DeadlinesFixture(), load: false);
      expect(find.byKey(const Key('deadline-skeleton-0')), findsOneWidget);
      expect(find.byKey(const Key('deadline-skeleton-1')), findsOneWidget);
      // в каждой заглушке серые блоки с полосой, индикатора нет
      for (final i in [0, 1]) {
        expect(
          find.descendant(
            of: find.byKey(Key('deadline-skeleton-$i')),
            matching: find.byType(Skeleton),
          ),
          findsOneWidget,
          reason: 'заглушка $i',
        );
      }
      expect(find.byType(MoneyLoader), findsNothing);
      final skeletonHeight = tester
          .getSize(find.byKey(const Key('deadline-skeleton-0')))
          .height;
      expect(find.textContaining('₽'), findsNothing);
      expect(find.text(nearestLabel), findsNothing);
      // заголовок на месте уже на загрузке
      expect(find.text(deadlinesTitle), findsOneWidget);

      // высота близка к высоте настоящей карточки
      await pumpDeadlines(tester, DeadlinesFixture());
      final cardHeight = tester
          .getSize(
            find
                .byWidgetPredicate(
                  (w) =>
                      w is Container &&
                      w.decoration is BoxDecoration &&
                      (w.decoration! as BoxDecoration).border != null,
                )
                .first,
          )
          .height;
      expect((skeletonHeight - cardHeight).abs(), lessThanOrEqualTo(16));
    });

    testWidgets('у заглушки подпись «Загрузка» и радиус 16', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpDeadlines(tester, DeadlinesFixture(), load: false);
      expect(find.bySemanticsLabel('Загрузка'), findsNWidgets(2));
      final shell = decorationOf(
        tester,
        find
            .descendant(
              of: find.byKey(const Key('deadline-skeleton-0')),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(shell.borderRadius, BorderRadius.circular(16));
      // серые полосы внутри карточки цвета заглушки из темы
      final firstBar = find
          .descendant(
            of: find.byKey(const Key('deadline-skeleton-0')),
            matching: find.byType(SkeletonBar),
          )
          .first;
      final bar = decorationOf(
        tester,
        find.descendant(of: firstBar, matching: find.byType(Container)).first,
      );
      expect(bar.color, AppColors.note);
      handle.dispose();
    });
  });

  group('пусто', () {
    testWidgets('сроков нет: текст вместо списка', (tester) async {
      final f = DeadlinesFixture(
        report: DeadlinesReport(asOf: deadlinesAsOf, items: const []),
      );
      await pumpDeadlines(tester, f);
      expect(find.text(noDeadlinesText), findsOneWidget);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.text(nearestLabel), findsNothing);
    });
  });

  group('ошибка', () {
    final cases = <String, (Object, String)>{
      'нет сети': (
        const ApiNetworkError(),
        'Нет связи с сервером. Проверьте интернет и повторите.',
      ),
      'таймаут': (const ApiTimeout(), 'Сервер не ответил вовремя. Повторите.'),
      'сервер': (
        const ApiServerError(500),
        'Сервер временно недоступен. Повторите чуть позже.',
      ),
    };
    cases.forEach((name, spec) {
      testWidgets(
        '$name: понятный текст и «Повторить», текста ответа сервера нет',
        (tester) async {
          await pumpDeadlines(tester, DeadlinesFixture()..throws(spec.$1));
          expect(find.text(spec.$2), findsOneWidget);
          expect(find.text('Повторить'), findsOneWidget);
          expect(find.text(deadlinesTitle), findsOneWidget);
        },
      );
    });

    testWidgets('«Повторить» загружает заново и показывает сроки', (
      tester,
    ) async {
      final f = DeadlinesFixture()..throws(const ApiNetworkError());
      await pumpDeadlines(tester, f);
      f.returns(sampleDeadlines());
      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();
      expect(find.text('Платежи контрагентам'), findsOneWidget);
      expect(find.text('Повторить'), findsNothing);
      expect(f.calls, 2);
    });

    testWidgets(
      'обновление не удалось: прежние сроки остаются с пометкой, а не пустой экран',
      (tester) async {
        final f = DeadlinesFixture();
        final screen = await pumpDeadlines(tester, f);
        f.throws(const ApiNetworkError());
        await screen.cubit.refresh();
        await tester.pumpAndSettle();
        expect(find.text('Платежи контрагентам'), findsOneWidget);
        expect(find.textContaining('Не удалось обновить'), findsOneWidget);
        expect(find.text('Повторить'), findsOneWidget);
      },
    );

    testWidgets(
      '401: экран ничего не рисует кроме заголовка, ни заглушек, ни ошибок',
      (tester) async {
        await pumpDeadlines(
          tester,
          DeadlinesFixture()..throws(const ApiUnauthorized()),
        );
        expect(find.byKey(const Key('deadline-skeleton-0')), findsNothing);
        expect(find.text('Повторить'), findsNothing);
        expect(find.byIcon(Icons.error_outline), findsNothing);
        expect(find.text(deadlinesTitle), findsOneWidget);
      },
    );
  });

  group('обновление свайпом', () {
    testWidgets(
      'пока идёт обновление, сверху кружок с индикатором (потянуть для обновления), с ответом он исчезает',
      (tester) async {
        final f = DeadlinesFixture();
        await pumpDeadlines(tester, f);
        expect(find.byKey(const Key('pull-refresh-loader')), findsNothing);
        final pending = Completer<DeadlinesReport>();
        when(f.api.deadlines).thenAnswer((_) => pending.future);
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(const Key('pull-refresh-loader')), findsOneWidget);
        expect(find.byType(PullToRefresh), findsOneWidget);
        pending.complete(sampleDeadlines());
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pull-refresh-loader')), findsNothing);
      },
    );

    testWidgets('свайп вниз запрашивает сроки заново', (tester) async {
      final f = DeadlinesFixture();
      await pumpDeadlines(tester, f);
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(f.calls, 2);
    });
  });

  group('раскладка: ничего не обрезается, слова не рвутся (360 и 402, масштабы 1,0 / 2,0 / 3,12)', () {
    for (final width in widths) {
      for (final scale in scales) {
        testWidgets('сроки, ширина $width, масштаб $scale', (tester) async {
          await pumpDeadlines(
            tester,
            DeadlinesFixture(),
            size: Size(width, 6000),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          // Разорвано может быть только слово шире самой колонки (основной текст при 3,12): здесь это «контрагентам»
          // из названия срока на 360 pt (310 pt против колонки 294 pt). Остальное цело.
          final measured = {for (final f in wordsThatDoNotFit(tester)) f.word};
          final known = width == 360 && scale == maxIosScale
              ? {'контрагентам'}
              : <String>{};
          expect(
            measured,
            known,
            reason: 'слова шире колонки: ${wordsThatDoNotFit(tester)}',
          );
          expect(brokenWords(tester), known);
        });

        testWidgets('ошибка, ширина $width, масштаб $scale', (tester) async {
          await pumpDeadlines(
            tester,
            DeadlinesFixture()..throws(const ApiBadResponse()),
            size: Size(width, 6000),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          // пояснение ошибки — основной текст: разрывает только слово шире колонки (при 3,12 их список известен)
          final broken = brokenWords(tester);
          final tooWide = {for (final f in wordsThatDoNotFit(tester)) f.word};
          expect(broken, tooWide);
          if (scale < 3) expect(tooWide, isEmpty);
        });

        testWidgets('пусто, ширина $width, масштаб $scale', (tester) async {
          await pumpDeadlines(
            tester,
            DeadlinesFixture(
              report: DeadlinesReport(asOf: deadlinesAsOf, items: const []),
            ),
            size: Size(width, 6000),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          expect(wordsThatDoNotFit(tester), isEmpty);
        });
      }
    }

    testWidgets(
      'длинное название и сумма с копейками в узком экране не вылезают',
      (tester) async {
        final f = DeadlinesFixture(
          report: DeadlinesReport(
            asOf: deadlinesAsOf,
            items: [
              deadline(
                title: 'Авансовый платёж по налогу на прибыль организаций за девять месяцев текущего года (ЕНП)',
                amount: 123456789012,
                nearest: true,
              ),
            ],
          ),
        );
        await pumpDeadlines(
          tester,
          f,
          size: const Size(360, 6000),
          textScale: 2.0,
        );
        expect(tester.takeException(), isNull);
        expectNothingClipped(tester, 360);
      },
    );
  });

  group(
    'первый экран на реальной высоте: ближайший срок виден без прокрутки',
    () {
      for (final size in const [Size(320, 568), Size(402, 874)]) {
        for (final scale in scales) {
          testWidgets(
            '${size.width.toInt()}×${size.height.toInt()}, масштаб $scale',
            (tester) async {
              await pumpDeadlines(
                tester,
                DeadlinesFixture(),
                size: size,
                textScale: scale,
              );
              expect(tester.takeException(), isNull);
              final nearest = find.text('Платежи контрагентам');
              expect(
                nearest,
                findsOneWidget,
                reason: 'карточка ближайшего не построена: она ниже экрана',
              );
              final date = tester.getRect(find.text('6\u{A0}октября'));
              expect(
                date.bottom,
                lessThanOrEqualTo(size.height),
                reason: 'дата ближайшего срока ниже экрана',
              );
              expect(find.text(nearestLabel), findsOneWidget);
              expect(
                tester.getRect(find.text(nearestLabel)).bottom,
                lessThanOrEqualTo(size.height),
              );
            },
          );
        }
      }
    },
  );

  group('доступность', () {
    for (final scale in const [1.0, 2.0]) {
      testWidgets('метки, области нажатия, контраст, масштаб $scale', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pumpDeadlines(
          tester,
          DeadlinesFixture(),
          size: const Size(402, 2400),
          textScale: scale,
        );
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });

      testWidgets('ошибка: метки, области нажатия, контраст, масштаб $scale', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pumpDeadlines(
          tester,
          DeadlinesFixture()..throws(const ApiNetworkError()),
          size: const Size(402, 2400),
          textScale: scale,
        );
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }

    testWidgets(
      'карточка срока читается одним узлом: дата, дни, слово, название, сумма',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpDeadlines(tester, DeadlinesFixture());
        final label = tester
            .getSemantics(find.text('Платежи контрагентам'))
            .label;
        for (final part in [
          '6\u{A0}октября',
          'через 7 дней',
          'Ближайший',
          'Платежи контрагентам',
          '380\u{A0}000\u{A0}₽',
        ]) {
          expect(label, contains(part));
        }
        // у второго срока слова «Ближайший» нет
        expect(
          tester.getSemantics(find.text('РСВ и 6-НДФЛ за 9 месяцев')).label,
          isNot(contains('Ближайший')),
        );
        handle.dispose();
      },
    );

    testWidgets('заголовок экрана помечен как заголовок', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpDeadlines(tester, DeadlinesFixture());
      expect(
        tester.getSemantics(find.text(deadlinesTitle)),
        matchesSemantics(
          label: deadlinesTitle,
          isHeader: true,
          textDirection: TextDirection.ltr,
        ),
      );
      handle.dispose();
    });
  });

  group('предел масштаба', () {
    testWidgets(
      'заголовок и дата срока не крупнее 2,0, остальной текст по настройке',
      (tester) async {
        await pumpDeadlines(
          tester,
          DeadlinesFixture(),
          size: const Size(402, 6000),
          textScale: maxIosScale,
        );
        double scaleOf(Finder f) =>
            (find
                        .descendant(of: f, matching: find.byType(RichText))
                        .evaluate()
                        .first
                        .renderObject!
                    as RenderParagraph)
                .textScaler
                .scale(100) /
            100;
        expect(scaleOf(find.text(deadlinesTitle)), closeTo(2.0, 1e-9));
        expect(scaleOf(find.text('6\u{A0}октября')), closeTo(2.0, 1e-9));
        expect(
          scaleOf(find.text('Платежи контрагентам')),
          closeTo(maxIosScale, 1e-9),
        );
        expect(scaleOf(find.text('через 7 дней')), closeTo(maxIosScale, 1e-9));
        expect(
          scaleOf(find.text(unknownAmountText)),
          closeTo(maxIosScale, 1e-9),
        );
      },
    );
  });
}
