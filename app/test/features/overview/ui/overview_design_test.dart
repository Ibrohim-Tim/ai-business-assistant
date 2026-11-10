import 'dart:async';

import 'package:app/app/theme.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/overview/ui/insight_view.dart';
import 'package:app/features/overview/ui/overview_messages.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/overview_fixture.dart';
import '../../../support/roboto.dart';
import 'overview_screen_test.dart' show pumpScreen;

// «Обзор» в теме макета: раскладка на ширинах 320/375/402 и масштабах 1.0/2.0/3.0/максимум в каждом состоянии, цвета
// карточки и остатка, заголовок блока, доступность. Тексты те же, что в приложении.

const List<double> widths = [320, 375, 402];
const double maxIosScale = 3.1176;
const List<double> scales = [1.0, 2.0, 3.0, maxIosScale];

InsightCard flag({
  List<String> notes = const [],
  List<String> others = const [],
  bool unreadable = false,
  InsightStatus status = InsightStatus.flag,
  InsightVariant variant = InsightVariant.alert,
}) => card(
  status: status,
  variant: variant,
  main: 'ООО «СтройАльянс» не платит уже 62 дня. Долг 640 тыс. ₽: больше половины всей дебиторки.',
  notes: notes,
  others: others,
  othersUnreadable: unreadable,
);

/// Абзац получил всю высоту, которая ему нужна (допуск 1 pt по ширине на округление размера абзаца).
void expectTextHeightFits(Element element) {
  // Название и сфера в шапке обрезаются двумя строками намеренно (полный текст в семантике): здесь они не проверяются.
  if (headerClampedKeys.contains(element.widget.key)) return;
  final paragraph =
      find
              .descendant(
                of: find.byWidget(element.widget),
                matching: find.byType(RichText),
              )
              .evaluate()
              .first
              .renderObject!
          as RenderParagraph;
  final text = (element.widget as Text).data!;
  expect(paragraph.didExceedMaxLines, isFalse, reason: 'обрезан «$text»');
  expect(
    paragraph.getMaxIntrinsicHeight(paragraph.size.width + 1),
    lessThanOrEqualTo(paragraph.size.height + 0.5),
    reason: 'не хватило высоты «$text»',
  );
}

BoxDecoration decorationOf(WidgetTester tester, Finder f) =>
    tester.widget<Container>(f).decoration! as BoxDecoration;

void main() {
  // Настоящий шрифт (Roboto из кэша SDK), а не Ahem с одинаковой шириной знаков: раскладка первого экрана зависит от переносов.
  setUpAll(loadRoboto);

  group('состояния «Обзора»: ничего не обрезается и не вылезает за край', () {
    final states = <String, OverviewFixture Function()>{
      'тревога с оговоркой и остальными флагами': () => OverviewFixture(
        insight: flag(
          notes: const ['Учтены только известные платежи.'],
          others: const [
            'Аренда выросла на 33% к прошлому месяцу.',
            'Прибыль за август 343 тыс. ₽, в марте было 449 тыс. ₽.',
          ],
          unreadable: true,
        ),
        balanceValue: balance(kopecks: 152340000, change: -1230000),
      ),
      'всё в порядке': () => OverviewFixture(
        balanceValue: balance(kopecks: 158490000, change: 4870000),
      ),
      'данных ещё нет': () => OverviewFixture(
        insight: card(
          status: InsightStatus.noData,
          variant: InsightVariant.info,
          main: 'Данных пока нет.',
        ),
        balanceValue: const BalanceSummary.noData(),
      ),
      'проверено не всё': () => OverviewFixture(
        insight: flag(
          status: InsightStatus.inconclusive,
          variant: InsightVariant.info,
        ),
      ),
      'ошибка обеих секций': () => OverviewFixture()
        ..insightThrows(const ApiNetworkError())
        ..balanceThrows(const ApiServerError(500)),
    };
    for (final width in widths) {
      for (final scale in scales) {
        states.forEach((name, make) {
          testWidgets('$name, ширина $width, масштаб $scale', (tester) async {
            await pumpScreen(
              tester,
              make(),
              // Высокий экран: ListView строит все блоки сразу, и проверяется весь текст.
              size: Size(width, 12000),
              textScale: scale,
            );
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, width);
            for (final element in find.byType(Text).evaluate()) {
              final data = (element.widget as Text).data;
              if (data != null && data.isNotEmpty) {
                expectTextHeightFits(element);
              }
            }
            // Кнопки не меньше 44 pt.
            for (final button in [
              ...find.byType(OutlinedButton).evaluate(),
              ...find.byType(FilledButton).evaluate(),
            ]) {
              final size = (button.renderObject! as RenderBox).size;
              expect(size.height, greaterThanOrEqualTo(44));
            }
          });
        });
      }
    }

    testWidgets('загрузка: заглушки не вылезают за край и не пустые', (
      tester,
    ) async {
      for (final width in widths) {
        for (final scale in scales) {
          await pumpScreen(
            tester,
            OverviewFixture(),
            size: Size(width, 2000),
            textScale: scale,
            load: false,
          );
          expect(tester.takeException(), isNull);
          for (final key in [
            const Key('insight-skeleton'),
            const Key('balance-skeleton'),
          ]) {
            final rect = tester.getRect(find.byKey(key));
            expect(rect.left, greaterThanOrEqualTo(16 - 0.5));
            expect(rect.right, lessThanOrEqualTo(width - 16 + 0.5));
            expect(rect.height, greaterThan(0));
            final shape =
                tester.widget<Container>(find.byKey(key)).decoration!
                    as BoxDecoration;
            expect(shape.borderRadius, BorderRadius.circular(16));
          }
        }
      }
    });
  });

  // Регресс этапа A: на максимальном шрифте шапка (название в 4 строки, сфера в 3, кнопка «Выйти») занимала весь первый экран,
  // карточка «Главное сегодня» оказывалась ниже видимой части и ListView её не строил. Виджет-тесты этапа A держали высокий экран
  // (10000 pt), чтобы проверить весь текст, и поэтому первого экрана на реальной высоте не видели. Здесь экран настоящий.
  group('первый экран: карточка видна без прокрутки при любом масштабе шрифта', () {
    const screens = [Size(320, 568), Size(402, 874)];
    const minVisibleCard = 64.0;
    const allScales = [1.0, 1.3, 2.0, 3.0, maxIosScale];
    final longName =
        'Общество с ограниченной ответственностью «Очень длинное название компании» ${'У' * 40}';
    const longIndustry =
        'Оптовая и розничная торговля строительными материалами и инструментами';

    Future<void> pumpFirstScreen(
      WidgetTester tester,
      Size size,
      double scale, {
      String? name,
      String? industry,
      InsightCard? insight,
    }) async {
      final auth = AuthFixture();
      when(() => auth.api.me()).thenAnswer(
        (_) async => ClientProfile(
          name: name ?? 'ООО Ромашка',
          industry: industry ?? 'Розница',
        ),
      );
      await pumpScreen(
        tester,
        OverviewFixture(insight: insight ?? flag()),
        authFixture: auth,
        size: size, // настоящая высота экрана, не «высокий» экран
        textScale: scale,
      );
    }

    for (final size in screens) {
      for (final scale in allScales) {
        for (final long in [false, true]) {
          testWidgets(
            '${size.width.toInt()}×${size.height.toInt()}, масштаб $scale, ${long ? 'длинное название и сфера' : 'обычное название'}',
            (tester) async {
              await pumpFirstScreen(
                tester,
                size,
                scale,
                name: long ? longName : null,
                industry: long ? longIndustry : null,
              );
              expect(tester.takeException(), isNull);
              final card = find.byKey(const Key('insight-card'));
              expect(
                card,
                findsOneWidget,
                reason: 'карточка не построена: она ниже видимой части',
              );
              final rect = tester.getRect(card);
              expect(
                rect.top,
                lessThan(size.height),
                reason: 'верх карточки ниже экрана: ${rect.top}',
              );
              // видна не только кромка: не меньше 64 pt карточки (отступ 16 и первая строка ярлыка «Требует внимания»)
              expect(
                size.height - rect.top,
                greaterThanOrEqualTo(minVisibleCard),
                reason:
                    'на первом экране видно ${size.height - rect.top} pt карточки',
              );
              // первая строка ярлыка начинается на экране
              expect(
                tester.getRect(find.text(attentionLabel)).top,
                lessThan(size.height),
                reason: 'ярлык карточки ниже экрана',
              );
              // и заголовок блока над ней
              expect(
                tester.getRect(find.text(insightTitle)).top,
                lessThan(rect.top),
              );
            },
          );
        }
      }
    }

    for (final size in screens) {
      testWidgets(
        '«Выйти» после всех карточек, находится прокруткой, ${size.width.toInt()}×${size.height.toInt()}, масштаб $maxIosScale',
        (tester) async {
          final auth = AuthFixture();
          await pumpScreen(
            tester,
            OverviewFixture(
              insight: flag(
                others: const ['Аренда выросла на 33% к прошлому месяцу.'],
              ),
            ),
            authFixture: auth,
            size: size,
            textScale: maxIosScale,
          );
          await tester.scrollUntilVisible(
            find.text('Выйти'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(find.text('Выйти'));
          await tester.pumpAndSettle();
          final button = tester.getRect(
            find.widgetWithText(OutlinedButton, 'Выйти'),
          );
          expect(button.bottom, lessThanOrEqualTo(size.height + 0.5));
          // после баланса и блока «Также отмечено», не над ними
          expect(
            button.top,
            greaterThan(
              tester.getRect(find.byKey(const Key('balance-card'))).bottom,
            ),
          );
          await tester.tap(find.text('Выйти'));
          await tester.pumpAndSettle();
          verify(() => auth.api.logout()).called(1);
        },
      );
    }

    testWidgets(
      '«Выйти» во время выхода неактивна (второй тап не уходит на сервер)',
      (tester) async {
        final auth = AuthFixture();
        final release = Completer<void>();
        when(() => auth.api.logout()).thenAnswer((_) => release.future);
        await pumpScreen(
          tester,
          OverviewFixture(),
          authFixture: auth,
          size: const Size(402, 2000),
        );
        final button = find.byKey(const Key('logout'));
        expect(tester.widget<OutlinedButton>(button).onPressed, isNotNull);
        await tester.tap(button);
        await tester.pump();
        expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
        release.complete();
        await tester.pumpAndSettle();
        verify(() => auth.api.logout()).called(1);
      },
    );

    testWidgets(
      'значок ярлыка карточки растёт вместе с текстом до масштаба 2,0 и дальше не растёт',
      (tester) async {
        for (final (scale, want) in const [
          (1.0, 20.0),
          (1.5, 30.0),
          (2.0, 40.0),
          (3.0, 40.0),
          (maxIosScale, 40.0),
        ]) {
          await pumpScreen(
            tester,
            OverviewFixture(insight: flag()),
            size: const Size(402, 2000),
            textScale: scale,
          );
          final icon = tester.widget<Icon>(
            find.descendant(
              of: find.byKey(const Key('insight-card')),
              matching: find.byIcon(Icons.warning_amber_rounded),
            ),
          );
          expect(icon.size, closeTo(want, 1e-9), reason: 'масштаб $scale');
        }
      },
    );

    testWidgets(
      '«Выйти» не в шапке: над карточкой «Главное сегодня» кнопок нет',
      (tester) async {
        await pumpFirstScreen(tester, const Size(402, 874), 1.0);
        final cardTop = tester
            .getRect(find.byKey(const Key('insight-card')))
            .top;
        for (final b in find.byType(OutlinedButton).evaluate()) {
          expect(
            tester.getRect(find.byWidget(b.widget)).top,
            greaterThan(cardTop),
          );
        }
      },
    );

    testWidgets(
      'название и сфера не больше двух строк с многоточием, полный текст остаётся для VoiceOver',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpFirstScreen(
          tester,
          const Size(320, 568),
          maxIosScale,
          name: longName,
          industry: longIndustry,
        );
        final name = tester.widget<Text>(find.byKey(const Key('company-name')));
        final industry = tester.widget<Text>(
          find.byKey(const Key('company-industry')),
        );
        for (final t in [name, industry]) {
          expect(t.maxLines, 2);
          expect(t.overflow, TextOverflow.ellipsis);
        }
        // обрезанный текст на экране, полный в дереве семантики
        // название и сфера читаются одним узлом: в метке оба текста целиком
        final label = tester
            .getSemantics(find.byKey(const Key('company-name')))
            .label;
        expect(label, contains(longName));
        expect(label, contains(longIndustry));
        for (final key in [
          const Key('company-name'),
          const Key('company-industry'),
        ]) {
          final paragraph =
              find
                      .descendant(
                        of: find.byKey(key),
                        matching: find.byType(RichText),
                      )
                      .evaluate()
                      .first
                      .renderObject!
                  as RenderParagraph;
          expect(
            paragraph.didExceedMaxLines,
            isTrue,
            reason: 'длинный текст должен быть обрезан двумя строками',
          );
        }
        handle.dispose();
      },
    );

    testWidgets(
      'шапка не растёт выше масштаба 2: на 3,12 название того же размера, что на 2,0',
      (tester) async {
        await pumpFirstScreen(tester, const Size(402, 874), 2.0);
        final at2 = tester.getSize(find.byKey(const Key('company-name')));
        final atIndustry2 = tester.getSize(
          find.byKey(const Key('company-industry')),
        );
        await pumpFirstScreen(tester, const Size(402, 874), maxIosScale);
        expect(
          tester.getSize(find.byKey(const Key('company-name'))).height,
          closeTo(at2.height, 0.5),
        );
        expect(
          tester.getSize(find.byKey(const Key('company-industry'))).height,
          closeTo(atIndustry2.height, 0.5),
        );
        // до масштаба 1,3 шапка растёт как обычный текст
        await pumpFirstScreen(tester, const Size(402, 874), 1.0);
        final at1 = tester
            .getSize(find.byKey(const Key('company-name')))
            .height;
        await pumpFirstScreen(tester, const Size(402, 874), 1.3);
        expect(
          tester.getSize(find.byKey(const Key('company-name'))).height,
          greaterThan(at1),
        );
      },
    );
  });

  group('вид по макету', () {
    testWidgets(
      'тревога: жёлтая карточка, рамка и ярлык из палитры, радиус 16',
      (tester) async {
        await pumpScreen(tester, OverviewFixture(insight: flag()));
        final d = decorationOf(tester, find.byKey(const Key('insight-card')));
        expect(d.color, AppColors.alertBackground);
        expect((d.border! as Border).top.color, AppColors.alertBorder);
        expect(d.borderRadius, BorderRadius.circular(16));
        final label = tester.widget<Text>(find.text(attentionLabel));
        expect(label.style!.color, AppColors.alertText);
        expect(label.style!.fontSize, 13);
        expect(label.style!.fontWeight, FontWeight.w600);
        final body = tester.widget<Text>(find.textContaining('СтройАльянс'));
        expect(body.style!.fontSize, 16);
      },
    );

    testWidgets('«Всё в порядке»: зелёная карточка', (tester) async {
      await pumpScreen(tester, OverviewFixture());
      final d = decorationOf(tester, find.byKey(const Key('insight-card')));
      expect(d.color, AppColors.calmBackground);
      expect((d.border! as Border).top.color, AppColors.calmBorder);
      expect(
        tester.widget<Text>(find.text(calmLabel)).style!.color,
        AppColors.calmText,
      );
    });

    testWidgets('справка и «не проверено всё»: нейтральная белая карточка', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        OverviewFixture(
          insight: flag(
            status: InsightStatus.inconclusive,
            variant: InsightVariant.info,
          ),
        ),
      );
      final d = decorationOf(tester, find.byKey(const Key('insight-card')));
      expect(d.color, AppColors.card);
      expect((d.border! as Border).top.color, AppColors.cardBorder);
      expect(
        tester.widget<Text>(find.text(partialLabel)).style!.color,
        AppColors.noteText,
      );
    });

    testWidgets('остаток: карточка белая, сумма 32 жирным, заголовок серый', (
      tester,
    ) async {
      await pumpScreen(tester, OverviewFixture());
      final d = decorationOf(tester, find.byKey(const Key('balance-card')));
      expect(d.color, AppColors.card);
      expect(d.borderRadius, BorderRadius.circular(16));
      final amount = tester.widget<Text>(find.textContaining('₽').first);
      expect(amount.style!.fontSize, 32);
      expect(amount.style!.fontWeight, FontWeight.w700);
      expect(
        tester.widget<Text>(find.text(balanceTitle)).style!.color,
        AppColors.textSecondary,
      );
    });

    final changes = <String, (int, Color, IconData)>{
      'рост': (2500000, AppColors.calmText, Icons.arrow_upward),
      'снижение': (-1230000, AppColors.warnText, Icons.arrow_downward),
      'без изменений': (0, AppColors.textSecondary, Icons.remove),
    };
    changes.forEach((name, spec) {
      testWidgets('изменение за 30 дней, $name: цвет и стрелка', (
        tester,
      ) async {
        await pumpScreen(
          tester,
          OverviewFixture(balanceValue: balance(change: spec.$1)),
        );
        final icon = tester.widget<Icon>(
          find.descendant(
            of: find.byKey(const Key('balance-card')),
            matching: find.byIcon(spec.$3),
          ),
        );
        expect(icon.color, spec.$2);
        // Знак и стрелка различают направление и без цвета: слово остаётся в подписи значка.
        expect(icon.semanticLabel, name);
      });
    });

    testWidgets(
      '«Также отмечено»: одна карточка, строки с линиями, значок и текст',
      (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(insight: flag(others: const ['Первая.', 'Вторая.'])),
        );
        final d = decorationOf(tester, find.byKey(const Key('others-card')));
        expect(d.color, AppColors.card);
        expect(d.borderRadius, BorderRadius.circular(16));
        final heading = tester.widget<Text>(find.text(othersHeading));
        expect(heading.style!.fontSize, 15);
        expect(heading.style!.fontWeight, FontWeight.w600);
        expect(tester.widget<Text>(find.text('Первая.')).style!.fontSize, 14);
      },
    );

    testWidgets(
      'шапка: название клиента 28 жирным, подзаголовок 14, «Выйти» с рамкой 44+',
      (tester) async {
        await pumpScreen(tester, OverviewFixture());
        final name = tester.widget<Text>(find.text('ООО Ромашка'));
        expect(name.style!.fontSize, 28);
        expect(name.style!.fontWeight, FontWeight.w700);
        expect(tester.widget<Text>(find.text('Розница')).style!.fontSize, 14);
        expect(
          tester.getSize(find.widgetWithText(OutlinedButton, 'Выйти')).height,
          greaterThanOrEqualTo(44),
        );
      },
    );

    testWidgets('поля экрана 16, расстояние между карточками 12', (
      tester,
    ) async {
      await pumpScreen(tester, OverviewFixture());
      final insight = tester.getRect(find.byKey(const Key('insight-card')));
      final balanceRect = tester.getRect(find.byKey(const Key('balance-card')));
      expect(insight.left, 16);
      expect(balanceRect.left, 16);
      expect(balanceRect.right, 390 - 16);
      final freshness = tester
          .getBottomLeft(find.byKey(const Key('freshness')))
          .dy;
      expect(insight.top, greaterThan(freshness));
      expect(balanceRect.top - insight.bottom, 12);
    });

    testWidgets('фон экрана из палитры', (tester) async {
      await pumpScreen(tester, OverviewFixture());
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        isNull,
      );
      expect(
        Theme.of(tester.element(find.byType(Scaffold))).scaffoldBackgroundColor,
        AppColors.background,
      );
    });
  });

  group('заголовок «Главное сегодня»', () {
    testWidgets('над карточкой в каждом состоянии секции', (tester) async {
      await pumpScreen(tester, OverviewFixture());
      expect(find.text(insightTitle), findsOneWidget);
      final heading = tester.getBottomLeft(find.text(insightTitle)).dy;
      expect(
        tester.getTopLeft(find.byKey(const Key('insight-card'))).dy,
        greaterThan(heading),
      );

      // пусто
      await pumpScreen(
        tester,
        OverviewFixture(
          insight: card(
            status: InsightStatus.noData,
            variant: InsightVariant.info,
            main: 'Данных пока нет.',
          ),
          balanceValue: const BalanceSummary.noData(),
        ),
      );
      expect(find.text(insightTitle), findsOneWidget);
      expect(find.text(noDataText), findsNWidgets(2));

      // ошибка
      await pumpScreen(
        tester,
        OverviewFixture()
          ..insightThrows(const ApiNetworkError())
          ..balanceThrows(const ApiNetworkError()),
      );
      expect(find.text(insightTitle), findsOneWidget);
      expect(find.text(retryLabel), findsNWidgets(2));

      // загрузка
      await pumpScreen(tester, OverviewFixture(), load: false);
      expect(find.text(insightTitle), findsOneWidget);
      expect(find.byKey(const Key('insight-skeleton')), findsOneWidget);
    });

    testWidgets('после 401 секция ничего не рисует, заголовка тоже нет', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        OverviewFixture()
          ..insightThrows(const ApiUnauthorized())
          ..balanceThrows(const ApiUnauthorized()),
      );
      expect(find.text(insightTitle), findsNothing);
      expect(find.text(balanceTitle), findsNothing);
    });

    testWidgets('помечен как заголовок для чтения с экрана', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpScreen(tester, OverviewFixture());
      expect(
        tester.getSemantics(find.text(insightTitle)),
        matchesSemantics(
          label: insightTitle,
          isHeader: true,
          textDirection: TextDirection.ltr,
        ),
      );
      handle.dispose();
    });
  });

  group('доступность', () {
    final states = <String, OverviewFixture Function()>{
      'тревога': () => OverviewFixture(
        insight: flag(
          notes: const ['Оговорка.'],
          others: const ['Аренда выросла на 33% к прошлому месяцу.'],
        ),
        balanceValue: balance(change: -1230000),
      ),
      'всё в порядке': () => OverviewFixture(),
      'данных ещё нет': () => OverviewFixture(
        insight: card(
          status: InsightStatus.noData,
          variant: InsightVariant.info,
          main: 'Данных пока нет.',
        ),
        balanceValue: const BalanceSummary.noData(),
      ),
      'ошибка': () => OverviewFixture()
        ..insightThrows(const ApiNetworkError())
        ..balanceThrows(const ApiNetworkError()),
    };
    for (final scale in const [1.0, 2.0]) {
      states.forEach((name, make) {
        testWidgets('$name, масштаб $scale: метки, области нажатия, контраст', (
          tester,
        ) async {
          final handle = tester.ensureSemantics();
          await pumpScreen(
            tester,
            make(),
            size: const Size(390, 2400),
            textScale: scale,
          );
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          handle.dispose();
        });
      });
    }

    testWidgets(
      'значок изменения остатка называет направление, заглушка — «Загрузка»',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(
          tester,
          OverviewFixture(balanceValue: balance(change: -5)),
        );
        expect(find.bySemanticsLabel(RegExp('снижение')), findsOneWidget);
        await pumpScreen(tester, OverviewFixture(), load: false);
        expect(find.bySemanticsLabel('Загрузка'), findsNWidgets(2));
        handle.dispose();
      },
    );
  });
}
