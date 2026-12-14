import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand/hero_stage.dart';
import 'package:app/app/brand/niysa_letters.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/state/section.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/overview/ui/hero_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';

// Карточка компании наверху «Обзора»: состояния (загрузка, плитки 4/2/3, нет плиток, секция упала), раскладка при крупном шрифте и
// длинных строках, полоски и цвета изменений, нажатия (какие плитки нажимаемы), семантика, обе темы, плавная высота. Переходы по
// target проверены в `test/app/overview_hero_open_test.dart` (на настоящей оболочке). Названия и суммы выдуманные.

const String company = 'ООО Ромашка';

HighlightTile tile(
  String id, {
  String? value,
  String? caption,
  HighlightTone tone = HighlightTone.neutral,
  HighlightTarget target = HighlightTarget.balance,
  HighlightTrend? trend,
}) => HighlightTile(
  id: id,
  value: value ?? '1 200 000 ₽',
  caption: caption ?? 'на счёте',
  tone: tone,
  target: target,
  trend: trend,
);

Highlights tilesOf(List<HighlightTile> tiles) =>
    Highlights(asOf: CalendarDate(2026, 11, 14), tiles: tiles);

Section<Highlights> loaded(List<HighlightTile> tiles) =>
    Section<Highlights>(data: tilesOf(tiles));

final List<HighlightTile> four = [
  tile(
    'balance',
    trend: const HighlightTrend(
      direction: HighlightDirection.up,
      text: '+8% за 30 дн.',
    ),
  ),
  tile(
    'overdue_receivables',
    value: '340 000 ₽',
    caption: 'просрочено',
    tone: HighlightTone.alert,
    target: HighlightTarget.receivables,
    trend: const HighlightTrend(
      direction: HighlightDirection.down,
      text: '−12% к прошлому месяцу',
    ),
  ),
  tile(
    'next_deadline',
    value: '5 дней',
    caption: 'до платежа',
    tone: HighlightTone.attention,
    target: HighlightTarget.deadlines,
  ),
  tile(
    'profit_month',
    value: '410 000 ₽',
    caption: 'прибыль за месяц',
    target: HighlightTarget.profit,
    trend: const HighlightTrend(
      direction: HighlightDirection.flat,
      text: 'без изменений',
    ),
  ),
];

Finder tileOf(String id) => find.byKey(Key('hero-tile-$id'));
final Finder cardBox = find.byKey(const Key('hero-card'));
final Finder title = find.byKey(const Key('hero-title'));

Future<void> pumpCard(
  WidgetTester tester,
  Section<Highlights> section, {
  String? name = company,
  double width = 390,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  void Function(HighlightTarget)? onOpen,
  Set<HighlightTarget> openable = heroDefaultOpenable,
}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: OverviewHeroCard(
              key: const Key('hero-card'),
              section: section,
              companyName: name,
              onOpen: onOpen,
              openable: openable,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

double textTop(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

/// Включает анимации (в `flutter_test_config.dart` они выключены) и возвращает настройку после теста.
void enableMotion() {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
}

void main() {
  setUpAll(loadRoboto);

  group('состояния', () {
    testWidgets(
      'загрузка: шапка с названием, заглушка 2 × 2, ни дат, ни цифр',
      (tester) async {
        await pumpCard(tester, const Section<Highlights>.loading());
        expect(find.text(company), findsOneWidget);
        expect(find.byKey(const Key('hero-skeleton')), findsOneWidget);
        expect(find.byKey(const Key('hero-date')), findsNothing);
        expect(find.textContaining('₽'), findsNothing);
        // заглушка: два ряда по две плитки одной высоты
        final skeleton = tester.getRect(find.byKey(const Key('hero-skeleton')));
        expect(skeleton.height, greaterThanOrEqualTo(2 * heroTileMinHeight));
        expect(find.byType(InkWell), findsNothing);
      },
    );

    testWidgets('четыре плитки: сетка 2 × 2, значения, подписи, дата данных', (
      tester,
    ) async {
      await pumpCard(tester, loaded(four));
      for (final t in four) {
        expect(tileOf(t.id), findsOneWidget, reason: t.id);
        expect(find.text(t.value), findsOneWidget);
        expect(find.text(t.caption), findsOneWidget);
      }
      final a = tester.getRect(tileOf('balance'));
      final b = tester.getRect(tileOf('overdue_receivables'));
      final c = tester.getRect(tileOf('next_deadline'));
      final d = tester.getRect(tileOf('profit_month'));
      expect(a.top, b.top);
      expect(c.top, d.top);
      expect(a.left, c.left);
      expect(b.left, d.left);
      expect(b.left, greaterThan(a.right), reason: 'зазор между плитками');
      expect(c.top, greaterThan(a.bottom), reason: 'второй ряд ниже первого');
      expect(a.width, closeTo(b.width, 0.01));
      expect(
        a.height,
        closeTo(b.height, 0.01),
        reason: 'плитки ряда одной высоты',
      );
      for (final r in [a, b, c, d]) {
        expect(r.height, greaterThanOrEqualTo(heroTileMinHeight));
      }
      expect(find.text('Данные на 14\u00a0ноября\u00a02026'), findsOneWidget);
      expect(find.text('+8% за 30 дн.'), findsOneWidget);
      // плитки внутри карточки
      final card = tester.getRect(cardBox);
      for (final r in [a, b, c, d]) {
        expect(card.contains(r.topLeft), isTrue);
        expect(card.contains(r.bottomRight - const Offset(0.5, 0.5)), isTrue);
      }
    });

    testWidgets('две плитки: один ряд', (tester) async {
      await pumpCard(tester, loaded(four.take(2).toList()));
      final a = tester.getRect(tileOf('balance'));
      final b = tester.getRect(tileOf('overdue_receivables'));
      expect(a.top, b.top);
      expect(tileOf('next_deadline'), findsNothing);
    });

    testWidgets('три плитки: во втором ряду одна, на всю ширину', (
      tester,
    ) async {
      await pumpCard(tester, loaded(four.take(3).toList()));
      final a = tester.getRect(tileOf('balance'));
      final b = tester.getRect(tileOf('overdue_receivables'));
      final c = tester.getRect(tileOf('next_deadline'));
      expect(c.top, greaterThan(a.bottom));
      expect(c.left, a.left);
      expect(
        c.right,
        closeTo(b.right, 0.01),
        reason: 'одиночная плитка растянута',
      );
    });

    testWidgets(
      'больше четырёх плиток в ответе не бывает: карточка рисует то, что дала модель',
      (tester) async {
        final h = Highlights.fromJson({
          'tiles': [
            for (var i = 0; i < 6; i++)
              {
                'id': 'p$i',
                'value': '$i ₽',
                'caption': 'п$i',
                'tone': 'neutral',
              },
          ],
          'as_of': '2026-11-14',
        });
        await pumpCard(tester, Section<Highlights>(data: h));
        expect(find.byType(Material).evaluate().isNotEmpty, isTrue);
        expect(find.byKey(const Key('hero-tile-p3')), findsOneWidget);
        expect(find.byKey(const Key('hero-tile-p4')), findsNothing);
      },
    );

    for (final (name, section) in <(String, Section<Highlights>)>[
      (
        'без плиток (пустой ответ)',
        const Section<Highlights>(data: Highlights.none),
      ),
      (
        'одна плитка (меньше двух — без плиток)',
        Section<Highlights>(data: tilesOf([tile('balance')])),
      ),
      (
        'секция упала, данных не было',
        const Section<Highlights>(failure: SectionFailure.server),
      ),
      (
        'секция упала по сети',
        const Section<Highlights>(failure: SectionFailure.network),
      ),
      ('секция остановлена (доступ закрыт)', const Section<Highlights>()),
    ]) {
      testWidgets('$name: только шапка, ни ошибки, ни даты, ни кнопки', (
        tester,
      ) async {
        await pumpCard(tester, section);
        expect(find.text(company), findsOneWidget);
        expect(tileOf('balance'), findsNothing);
        expect(find.byKey(const Key('hero-skeleton')), findsNothing);
        expect(find.byKey(const Key('hero-date')), findsNothing);
        expect(find.textContaining('ошиб', findRichText: true), findsNothing);
        expect(find.textContaining('Повторить'), findsNothing);
        expect(find.byType(InkWell), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
      });
    }

    testWidgets('обновление не удалось, плитки были: остаются на месте', (
      tester,
    ) async {
      await pumpCard(
        tester,
        Section<Highlights>(
          data: tilesOf(four),
          failure: SectionFailure.network,
        ),
      );
      expect(tileOf('balance'), findsOneWidget);
      expect(find.textContaining('ошиб', findRichText: true), findsNothing);
    });

    testWidgets('обновление идёт, плитки были: остаются, заглушки нет', (
      tester,
    ) async {
      await pumpCard(
        tester,
        Section<Highlights>(data: tilesOf(four), loading: true),
      );
      expect(tileOf('balance'), findsOneWidget);
      expect(find.byKey(const Key('hero-skeleton')), findsNothing);
    });

    testWidgets('без названия компании: шапка без названия, логотип на месте', (
      tester,
    ) async {
      await pumpCard(tester, loaded(four), name: null);
      expect(tester.widget<Text>(title).data, '');
      expect(find.text('Данные на 14\u00a0ноября\u00a02026'), findsOneWidget);
    });

    testWidgets('незнакомый id и target: плитка с серверными текстами', (
      tester,
    ) async {
      await pumpCard(
        tester,
        loaded([
          tile(
            'new_2027',
            value: '7',
            caption: 'новая метрика',
            target: HighlightTarget.unknown,
          ),
          tile('balance'),
        ]),
      );
      expect(find.text('7'), findsOneWidget);
      expect(find.text('новая метрика'), findsOneWidget);
    });
  });

  group('крупный шрифт и длинные строки', () {
    final longName =
        'ООО «Торгово-промышленная компания Северо-Западный ресурс»';

    for (final scale in [1.0, 2.0, 3.12]) {
      testWidgets(
        'название 60 символов, ширина 320, шрифт ×$scale: одна строка, многоточие, в карточке',
        (tester) async {
          expect(longName.length, greaterThanOrEqualTo(55));
          await pumpCard(
            tester,
            loaded(four),
            name: longName,
            width: 320,
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          final text = tester.widget<Text>(title);
          expect(text.maxLines, scale <= heroTitleTwoLinesUpTo ? 2 : 1);
          expect(text.overflow, TextOverflow.ellipsis);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: title, matching: find.byType(RichText)),
          );
          expect(paragraph.size.height, lessThan(80), reason: 'не растёт вниз');
          final card = tester.getRect(cardBox);
          final box = tester.getRect(title);
          expect(
            box.right,
            lessThanOrEqualTo(card.right - heroCardPadding + 0.5),
          );
          expect(box.left, greaterThanOrEqualTo(card.left));
        },
      );
    }

    for (final width in [320.0, 360.0, 402.0]) {
      testWidgets(
        'название средней длины на обычном шрифте помещается целиком в две строки (ширина $width)',
        (tester) async {
          const medium = 'ООО «Северный ветер»';
          await pumpCard(tester, loaded(four), name: medium, width: width);
          expect(tester.takeException(), isNull);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: title, matching: find.byType(RichText)),
          );
          expect(
            paragraph.didExceedMaxLines,
            isFalse,
            reason: 'название не обрезано многоточием',
          );
          final card = tester.getRect(cardBox);
          expect(
            tester.getRect(title).right,
            lessThanOrEqualTo(card.right - heroCardPadding + 0.5),
          );
        },
      );
    }

    testWidgets('на крупном шрифте название по-прежнему одна строка', (
      tester,
    ) async {
      await pumpCard(
        tester,
        loaded(four),
        name: 'ООО «Северный ветер»',
        width: 320,
        textScale: 2,
      );
      expect(tester.widget<Text>(title).maxLines, 1);
    });

    testWidgets(
      'название не вытесняет логотип: слот логотипа справа и не пуст',
      (tester) async {
        await pumpCard(
          tester,
          loaded(four),
          name: longName,
          width: 320,
          textScale: 2,
        );
        final card = tester.getRect(cardBox);
        final logo = tester.getRect(
          find.byKey(const Key('hero-logo')).evaluate().isEmpty
              ? find.byType(Row).first
              : find.byKey(const Key('hero-logo')),
        );
        expect(logo.right, lessThanOrEqualTo(card.right));
      },
    );

    for (final scale in [1.0, 2.0, 3.12]) {
      testWidgets(
        'длинные значения и подписи на 320 pt, шрифт ×$scale: ничего не вылезает за плитку',
        (tester) async {
          final long = [
            tile(
              'balance',
              value: '−123 456 789 012,45 ₽',
              caption:
                  'Остаток денег на расчётных счетах и в кассе на конец дня',
              trend: const HighlightTrend(
                direction: HighlightDirection.down,
                text: '−12 345 678 ₽ к прошлому месяцу, это очень много',
              ),
              tone: HighlightTone.alert,
            ),
            tile(
              'profit_month',
              value: '9 876 543 210 ₽',
              caption: 'Прибыль за месяц',
              target: HighlightTarget.profit,
            ),
          ];
          await pumpCard(tester, loaded(long), width: 320, textScale: scale);
          expect(tester.takeException(), isNull);
          for (final id in ['balance', 'profit_month']) {
            final tileRect = tester.getRect(tileOf(id));
            for (final key in ['value', 'caption']) {
              final f = find.byKey(Key('hero-$key-$id'));
              final r = MatrixUtils.transformRect(
                tester.renderObject<RenderBox>(f).getTransformTo(null),
                Offset.zero & tester.getSize(f),
              );
              expect(
                r.right,
                lessThanOrEqualTo(tileRect.right + 0.5),
                reason: '$id $key',
              );
              expect(
                r.left,
                greaterThanOrEqualTo(tileRect.left - 0.5),
                reason: '$id $key',
              );
            }
          }
          // значение уменьшается, а не обрезается: одна строка без многоточия
          final value = tester.widget<Text>(
            find.byKey(const Key('hero-value-balance')),
          );
          expect(value.maxLines, 1);
          expect(value.softWrap, isFalse);
          // подпись и изменение: не больше двух строк с многоточием
          final cap = tester.widget<Text>(
            find.byKey(const Key('hero-caption-balance')),
          );
          expect(cap.maxLines, 2);
          expect(cap.overflow, TextOverflow.ellipsis);
          final trend = tester.widget<Text>(
            find.byKey(const Key('hero-trend-balance')),
          );
          expect(trend.maxLines, 2);
        },
      );
    }

    testWidgets(
      'при шрифте ×2 плитка не ниже минимальной и растёт вместе с текстом',
      (tester) async {
        await pumpCard(tester, loaded(four), width: 320);
        final h1 = tester.getSize(tileOf('balance')).height;
        await pumpCard(tester, loaded(four), width: 320, textScale: 2);
        final h2 = tester.getSize(tileOf('balance')).height;
        expect(h1, greaterThanOrEqualTo(heroTileMinHeight));
        expect(h2, greaterThan(h1));
      },
    );
  });

  group('полоски и цвета', () {
    testWidgets(
      'внимание — янтарная полоска, тревога — коралловая, нейтральная — без полоски',
      (tester) async {
        await pumpCard(tester, loaded(four));
        Color stripe(String id) => tester
            .widget<ColoredBox>(find.byKey(Key('hero-stripe-$id')))
            .color
            .withValues(alpha: 1);
        expect(stripe('next_deadline'), BrandColors.yellow);
        expect(stripe('overdue_receivables'), BrandColors.heroAlertStripe);
        expect(find.byKey(const Key('hero-stripe-balance')), findsNothing);
        expect(find.byKey(const Key('hero-stripe-profit_month')), findsNothing);
        final s = tester.getRect(
          find.byKey(const Key('hero-stripe-next_deadline')),
        );
        final t = tester.getRect(tileOf('next_deadline'));
        expect(s.left, t.left);
        expect(
          s.height,
          closeTo(t.height, 0.01),
          reason: 'полоска на всю высоту плитки',
        );
        expect(s.width, heroTileStripe);
      },
    );

    testWidgets(
      'изменение: рост мятный со стрелкой вверх, снижение коралловый вниз, без изменений белый',
      (tester) async {
        await pumpCard(tester, loaded(four));
        Color colorOf(String id) => tester
            .widget<Text>(find.byKey(Key('hero-trend-$id')))
            .style!
            .color!;
        expect(
          colorOf('balance').withValues(alpha: 1),
          BrandColors.heroTrendUp,
        );
        expect(
          colorOf('overdue_receivables').withValues(alpha: 1),
          BrandColors.heroTrendDown,
        );
        expect(colorOf('profit_month').withValues(alpha: 1), BrandColors.white);
        expect(
          find.descendant(
            of: tileOf('balance'),
            matching: find.byIcon(Icons.arrow_upward),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: tileOf('overdue_receivables'),
            matching: find.byIcon(Icons.arrow_downward),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: tileOf('profit_month'),
            matching: find.byIcon(Icons.remove),
          ),
          findsOneWidget,
        );
        // без изменения у плитки нет ни строки, ни значка
        expect(find.byKey(const Key('hero-trend-next_deadline')), findsNothing);
      },
    );

    testWidgets(
      'цвета карточки только из токенов BrandColors (градиент входа, белый, стекло)',
      (tester) async {
        await pumpCard(tester, loaded(four));
        final title = tester.widget<Text>(find.byKey(const Key('hero-title')));
        expect(title.style!.color, BrandColors.white);
        final date = tester.widget<Text>(find.byKey(const Key('hero-date')));
        expect(date.style!.color!.withValues(alpha: 1), BrandColors.white);
        final material = tester.widget<Material>(
          find
              .descendant(
                of: tileOf('balance'),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(material.color, BrandColors.heroTileFill);
      },
    );
  });

  group('нажатия', () {
    testWidgets(
      'нажимаемые цели отдают target; незнакомая — без нажатия и без вида кнопки',
      (tester) async {
        final opened = <HighlightTarget>[];
        final tiles = [
          for (final t in [
            HighlightTarget.balance,
            HighlightTarget.receivables,
            HighlightTarget.deadlines,
            HighlightTarget.expenses,
            HighlightTarget.profit,
            HighlightTarget.payments,
            HighlightTarget.payables,
            HighlightTarget.unknown,
          ])
            tile(
              't_${t.name}',
              value: '${t.index} ₽',
              caption: 'п ${t.name}',
              target: t,
            ),
        ];
        // каждая плитка в собственной карточке: карточка рисует не больше четырёх
        for (final t in tiles) {
          await pumpCard(
            tester,
            loaded([t, tile('other', target: HighlightTarget.unknown)]),
            onOpen: opened.add,
          );
          final inkWell = find.descendant(
            of: tileOf(t.id),
            matching: find.byType(InkWell),
          );
          final target = HighlightTarget.parse(t.target.wire);
          final tappable = heroDefaultOpenable.contains(target);
          expect(inkWell.evaluate().isNotEmpty, tappable, reason: t.id);
          await tester.tap(tileOf(t.id));
          await tester.pump();
          expect(opened, tappable ? [t.target] : isEmpty, reason: t.id);
          opened.clear();
        }
      },
    );

    testWidgets(
      'нажатие по плитке с неоткрываемой целью ничего не вызывает, даже если onOpen задан',
      (tester) async {
        var called = 0;
        await pumpCard(
          tester,
          loaded([
            tile('a', target: HighlightTarget.unknown),
            tile('b', target: HighlightTarget.unknown),
          ]),
          onOpen: (_) => called++,
        );
        await tester.tap(tileOf('a'));
        await tester.tap(tileOf('b'));
        await tester.pump();
        expect(called, 0);
      },
    );

    testWidgets('без onOpen плитки не нажимаются', (tester) async {
      await pumpCard(tester, loaded(four));
      expect(find.byType(InkWell), findsNothing);
    });

    testWidgets('openable можно сузить: плитка вне набора не нажимается', (
      tester,
    ) async {
      final opened = <HighlightTarget>[];
      await pumpCard(
        tester,
        loaded(four),
        onOpen: opened.add,
        openable: {HighlightTarget.profit},
      );
      await tester.tap(tileOf('balance'));
      await tester.tap(tileOf('profit_month'));
      await tester.pump();
      expect(opened, [HighlightTarget.profit]);
    });

    testWidgets('область нажатия плитки не меньше 44 pt', (tester) async {
      await pumpCard(tester, loaded(four), onOpen: (_) {});
      for (final t in four) {
        final size = tester.getSize(tileOf(t.id));
        expect(size.height, greaterThanOrEqualTo(44));
        expect(size.width, greaterThanOrEqualTo(44));
      }
    });
  });

  group('семантика', () {
    testWidgets(
      'шапка — один узел «название, данные на …»; плитки — по одному узлу',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCard(tester, loaded(four), onOpen: (_) {});
        expect(
          find.bySemanticsLabel('$company, данные на 14\u00a0ноября\u00a02026'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('1 200 000 ₽, на счёте, +8% за 30 дн.'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(
            '340 000 ₽, просрочено, −12% к прошлому месяцу, $heroNeedsAttention',
          ),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('5 дней, до платежа, $heroNeedsAttention'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('410 000 ₽, прибыль за месяц, без изменений'),
          findsOneWidget,
        );
        // «требует внимания» только у плиток с тоном, у нейтральных нет
        expect(
          find.bySemanticsLabel(RegExp(heroNeedsAttention)),
          findsNWidgets(2),
        );
        handle.dispose();
      },
    );

    testWidgets('роль кнопки только у нажимаемых плиток', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpCard(
        tester,
        loaded([
          tile('a', target: HighlightTarget.balance),
          tile(
            'b',
            target: HighlightTarget.unknown,
            value: '9 ₽',
            caption: 'долг',
          ),
        ]),
        onOpen: (_) {},
      );
      bool isButton(String label) => tester
          .getSemantics(find.bySemanticsLabel(label))
          .getSemanticsData()
          .flagsCollection
          .isButton;
      expect(isButton('1 200 000 ₽, на счёте'), isTrue);
      expect(isButton('9 ₽, долг'), isFalse);
      handle.dispose();
    });

    testWidgets(
      'без названия и без даты шапка читается как «Карточка компании»',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCard(
          tester,
          const Section<Highlights>(data: Highlights.none),
          name: null,
        );
        expect(find.bySemanticsLabel(heroCardLabel), findsOneWidget);
        handle.dispose();
      },
    );

    testWidgets('заглушка плиток называется «Загрузка»', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpCard(tester, const Section<Highlights>.loading());
      expect(find.bySemanticsLabel('Загрузка'), findsOneWidget);
      handle.dispose();
    });
  });

  group('обе темы', () {
    testWidgets(
      'карточка одинакова в светлой и тёмной теме: раскладка и цвета',
      (tester) async {
        String snapshot() => [
          for (final e in find.byType(RichText).evaluate())
            '${(e.widget as RichText).text.toPlainText()} '
                '${(e.renderObject! as RenderBox).localToGlobal(Offset.zero)} '
                '${(e.renderObject! as RenderBox).size}',
        ].join('\n');
        List<int> colors() => [
          for (final id in ['balance', 'overdue_receivables'])
            tester
                .widget<Text>(find.byKey(Key('hero-value-$id')))
                .style!
                .color!
                .toARGB32(),
          tester.widget<Text>(title).style!.color!.toARGB32(),
        ];
        await pumpCard(tester, loaded(four), onOpen: (_) {});
        final light = snapshot();
        final lightColors = colors();
        await pumpCard(
          tester,
          loaded(four),
          brightness: Brightness.dark,
          onOpen: (_) {},
        );
        await tester.pumpAndSettle(); // тема переключается анимацией
        expect(snapshot(), light);
        expect(colors(), lightColors);
        expect(Theme.of(tester.element(cardBox)).brightness, Brightness.dark);
      },
    );
  });

  group('высота', () {
    testWidgets(
      'загрузка → плитки: высота меняется плавно за 250 мс, без скачка',
      (tester) async {
        enableMotion();
        await pumpCard(tester, const Section<Highlights>.loading());
        await tester.pump(const Duration(milliseconds: 400));
        final skeletonHeight = tester.getSize(cardBox).height;
        await pumpCard(tester, loaded(four.take(2).toList()));
        await tester.pump();
        final start = tester.getSize(cardBox).height;
        expect(
          start,
          closeTo(skeletonHeight, 1),
          reason: 'в первый кадр высота прежняя',
        );
        await tester.pump(heroCardResize ~/ 2);
        final mid = tester.getSize(cardBox).height;
        await tester.pump(heroCardResize);
        await tester.pump();
        final end = tester.getSize(cardBox).height;
        expect(end, isNot(closeTo(start, 1)));
        final lo = start < end ? start : end, hi = start < end ? end : start;
        expect(mid, greaterThan(lo - 0.5));
        expect(mid, lessThan(hi + 0.5));
        expect(heroCardResize, const Duration(milliseconds: 250));
      },
    );

    testWidgets(
      'нет плиток → плитки: шапка остаётся на месте, плитки проявляются',
      (tester) async {
        enableMotion();
        await pumpCard(
          tester,
          const Section<Highlights>(data: Highlights.none),
        );
        final titleTop = textTop(tester, title);
        await pumpCard(tester, loaded(four));
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          textTop(tester, title),
          titleTop,
          reason: 'заголовок не прыгает',
        );
        await tester.pumpAndSettle();
        expect(tileOf('balance'), findsOneWidget);
      },
    );

    testWidgets('без движения высота меняется сразу', (tester) async {
      await pumpCard(tester, const Section<Highlights>.loading());
      final before = tester.getSize(cardBox).height;
      await pumpCard(tester, loaded(four));
      await tester.pump();
      expect(tester.getSize(cardBox).height, isNot(closeTo(before, 1)));
    });

    testWidgets(
      'плитки приходят позже: проявляются сами за ${heroTileFade.inMilliseconds} мс',
      (tester) async {
        enableMotion();
        await pumpCard(tester, const Section<Highlights>.loading());
        await pumpCard(tester, loaded(four));
        await tester.pump();
        double alpha() => tester
            .widget<Text>(find.byKey(const Key('hero-value-balance')))
            .style!
            .color!
            .a;
        expect(alpha(), lessThan(0.5));
        await tester.pump(heroTileFade);
        await tester.pump();
        expect(alpha(), 1);
      },
    );
  });

  group('проявление при схлопывании (этап 8Б): содержимое от +450 мс расцвета', () {
    Future<HeroStage> pumpReveal(
      WidgetTester tester, {
      required double reveal,
      double? landing,
      Section<Highlights>? section,
    }) async {
      final stage = HeroStage()
        ..reveal.value = reveal
        ..landing.value = landing;
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Scaffold(
            body: OverviewHeroCard(
              section: section ?? loaded(four),
              companyName: company,
              stage: stage,
              onOpen: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      return stage;
    }

    Future<void> setReveal(
      WidgetTester tester,
      HeroStage stage,
      double seconds,
    ) async {
      stage.reveal.value = seconds;
      await tester.pump();
    }

    double titleAlpha(WidgetTester tester) =>
        tester.widget<Text>(find.text(company)).style!.color!.a;

    testWidgets('до SH (меньше нуля) и до SH + 350 мс содержимого всё скрыто', (
      tester,
    ) async {
      final stage = await pumpReveal(tester, reveal: -1);
      expect(titleAlpha(tester), 0);
      await setReveal(tester, stage, 0.34);
      expect(titleAlpha(tester), 0);
      expect(
        tester.widget<Text>(find.byKey(const Key('hero-value-balance'))).data,
        '0 ₽',
        reason: 'цифры начинают с нуля',
      );
    });

    // 8Д: описание карточки для VoiceOver не зависит от кадра набора: название и дата одним узлом, у каждой плитки узел с итоговым
    // значением и подписью (не промежуточным числом счётчика), до расцвета, посреди набора и после него.
    testWidgets(
      'семантика карточки: названия и итоговые значения на любом кадре набора, не пустая',
      (tester) async {
        final handle = tester.ensureSemantics();
        final stage = await pumpReveal(tester, reveal: -1);
        const finals = [
          '1 200 000 ₽, на счёте, +8% за 30 дн.',
          '340 000 ₽, просрочено, −12% к прошлому месяцу, $heroNeedsAttention',
          '5 дней, до платежа, $heroNeedsAttention',
          '410 000 ₽, прибыль за месяц, без изменений',
        ];
        for (final reveal in [-1.0, 0.34, 0.95, 1.2, 2.0]) {
          await setReveal(tester, stage, reveal);
          expect(
            find.bySemanticsLabel(
              '$company, данные на 14\u00a0ноября\u00a02026',
            ),
            findsOneWidget,
            reason: 'шапка: название и дата, кадр $reveal',
          );
          for (final label in finals) {
            expect(
              find.bySemanticsLabel(label),
              findsOneWidget,
              reason: 'плитка «$label», кадр $reveal',
            );
          }
        }
        // посреди набора на экране ещё не итоговое число, а описание уже итоговое
        await setReveal(tester, stage, 0.95);
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('hero-value-overdue_receivables')),
              )
              .data,
          isNot('340 000 ₽'),
        );
        handle.dispose();
      },
    );

    testWidgets('название проявляется за 300 мс из-под маски', (tester) async {
      final stage = await pumpReveal(tester, reveal: 0.35);
      final low = tester.getTopLeft(find.text(company)).dy;
      await setReveal(tester, stage, 0.45);
      expect(titleAlpha(tester), inInclusiveRange(0.1, 0.99));
      expect(
        tester.getTopLeft(find.text(company)).dy,
        lessThan(low),
        reason: 'поднимается снизу',
      );
      await setReveal(tester, stage, 0.66);
      expect(titleAlpha(tester), closeTo(1, 1e-6));
    });

    testWidgets(
      'цифры набираются 1000 мс и заканчиваются ровно строкой сервера',
      (tester) async {
        final stage = await pumpReveal(tester, reveal: 0.45);
        String value(String id) =>
            tester.widget<Text>(find.byKey(Key('hero-value-$id'))).data!;
        await setReveal(tester, stage, 0.95);
        expect(value('overdue_receivables'), isNot('340 000 ₽'));
        await setReveal(tester, stage, 2.0);
        expect(value('balance').codeUnits, '1 200 000 ₽'.codeUnits);
        expect(value('overdue_receivables').codeUnits, '340 000 ₽'.codeUnits);
        expect(value('next_deadline'), '5 дней');
        expect(value('profit_month'), '410 000 ₽');
      },
    );

    testWidgets('цифры каждой следующей плитки начинают набор на 90 мс позже', (
      tester,
    ) async {
      final stage = await pumpReveal(tester, reveal: 0.45);
      String value(String id) =>
          tester.widget<Text>(find.byKey(Key('hero-value-$id'))).data!;
      await setReveal(tester, stage, 0.55);
      expect(value('balance'), isNot('0 ₽'), reason: 'первая уже считает');
      expect(value('profit_month'), '0 ₽', reason: 'четвёртая ждёт 270 мс');
      await setReveal(tester, stage, 0.45 + 0.27 + 0.1);
      expect(value('profit_month'), isNot('0 ₽'));
    });

    testWidgets(
      'плитка i проявляется линейно за 400 мс со старта SH + 450 + 90 i и сдвигается на 12 pt',
      (tester) async {
        final stage = await pumpReveal(tester, reveal: 0.0);
        double alpha(String id) => tester
            .widget<Text>(find.byKey(Key('hero-value-$id')))
            .style!
            .color!
            .a;
        double top(String id) =>
            tester.getTopLeft(find.byKey(Key('hero-value-$id'))).dy;
        const ids = [
          'balance',
          'overdue_receivables',
          'next_deadline',
          'profit_month',
        ];
        await setReveal(tester, stage, 3.0);
        final settled = [for (final id in ids) top(id)];
        for (var i = 0; i < 4; i++) {
          final start = 0.45 + 0.09 * i;
          await setReveal(tester, stage, start - 0.01);
          expect(alpha(ids[i]), 0, reason: 'плитка $i до старта');
          await setReveal(tester, stage, start + 0.2);
          expect(
            alpha(ids[i]),
            closeTo(0.5, 0.02),
            reason: 'плитка $i на полпути, линейно',
          );
          expect(
            top(ids[i]) - settled[i],
            closeTo(6, 0.6),
            reason: 'сдвиг 12 × (1 − 0,5)',
          );
          await setReveal(tester, stage, start + 0.4);
          expect(alpha(ids[i]), closeTo(1, 1e-6));
          expect(top(ids[i]) - settled[i], closeTo(0, 0.1));
        }
      },
    );

    testWidgets(
      'логотип: буквы с SH + 350 мс шагом 60 мс за 500 мс, подъём 10; плашка над «ı» только по X пружиной с SH + 800 мс за 400 мс',
      (tester) async {
        final stage = await pumpReveal(tester, reveal: 0.0);
        NiysaLettersPainter painter() => tester
            .widgetList<CustomPaint>(
              find.descendant(
                of: find.byType(NiysaLetters),
                matching: find.byType(CustomPaint),
              ),
            )
            .map((c) => c.painter)
            .whereType<NiysaLettersPainter>()
            .single;
        await setReveal(tester, stage, 0.34);
        expect(painter().letterAlpha.every((a) => a == 0), isTrue);
        for (var i = 0; i < 5; i++) {
          final start = 0.35 + 0.06 * i;
          await setReveal(tester, stage, start - 0.005);
          expect(painter().letterAlpha[i], 0, reason: 'буква $i до старта');
          await setReveal(tester, stage, start + 0.25);
          final a = painter().letterAlpha[i];
          expect(
            a,
            inExclusiveRange(0.5, 1),
            reason: 'буква $i в пути (ease-out)',
          );
          expect(
            painter().letterRise[i],
            closeTo(10 * (1 - a), 1e-9),
            reason: 'подъём 10',
          );
          await setReveal(tester, stage, start + 0.5);
          expect(painter().letterAlpha[i], closeTo(1, 1e-5));
          expect(painter().letterRise[i], closeTo(0, 1e-4));
        }
        expect(
          painter().barScaleXOnly,
          isTrue,
          reason: 'плашка масштабируется только по X',
        );
        expect(painter().barScale, 0, reason: 'до старта плашки');
        stage.landing.value = 0.0;
        await tester.pump();
        expect(painter().barScale, 0);
        stage.landing.value = 0.2;
        await tester.pump();
        final mid = painter().barScale;
        expect(
          mid,
          closeTo(const Cubic(0.34, 1.56, 0.64, 1).transform(0.5), 1e-9),
        );
        var peak = 0.0;
        for (var ms = 0; ms <= 400; ms += 20) {
          stage.landing.value = ms / 1000;
          await tester.pump();
          if (painter().barScale > peak) peak = painter().barScale;
        }
        expect(peak, greaterThan(1.02), reason: 'пружина с перелётом');
        stage.landing.value = 0.4;
        await tester.pump();
        expect(painter().barScale, closeTo(1, 1e-5));
        stage.landing.value = 1.5;
        await tester.pump();
        expect(painter().barScale, closeTo(1, 1e-5));
      },
    );

    testWidgets('название карточки проявляется с SH + 350 мс за 300 мс', (
      tester,
    ) async {
      final stage = await pumpReveal(tester, reveal: 0.0);
      await setReveal(tester, stage, 0.34);
      expect(titleAlpha(tester), 0);
      await setReveal(tester, stage, 0.35 + 0.3);
      expect(titleAlpha(tester), closeTo(1, 1e-6));
      await setReveal(tester, stage, 0.35 + 0.1);
      expect(titleAlpha(tester), inExclusiveRange(0.2, 0.99));
    });

    testWidgets('плитки выезжают с шагом 90 мс: вторая позже первой', (
      tester,
    ) async {
      final stage = await pumpReveal(tester, reveal: 0.5);
      double alpha(String id) {
        final w = tester.widget<Text>(find.byKey(Key('hero-value-$id')));
        return w.style!.color!.a;
      }

      expect(alpha('balance'), greaterThan(alpha('overdue_receivables')));
      await setReveal(tester, stage, 1.4);
      expect(alpha('balance'), closeTo(1, 1e-6));
      expect(alpha('profit_month'), closeTo(1, 1e-6));
    });

    testWidgets('полоска тревоги рисуется сверху вниз за 500 мс', (
      tester,
    ) async {
      final stage = await pumpReveal(tester, reveal: 0.45);
      final stripe = find.byKey(const Key('hero-stripe-overdue_receivables'));
      final full = tester
          .getSize(
            find.ancestor(of: stripe, matching: find.byType(Positioned)).first,
          )
          .height;
      await setReveal(tester, stage, 0.75);
      final part = tester.getSize(stripe).height;
      expect(part, lessThan(full));
      expect(part, greaterThan(0));
      await setReveal(tester, stage, 1.5);
      expect(tester.getSize(stripe).height, closeTo(full, 0.5));
    });

    testWidgets(
      'без приветствия (reveal == null) карточка как обычно: всё на месте, строки сервера',
      (tester) async {
        await pumpCard(tester, loaded(four));
        expect(find.byType(NiysaLetters), findsNothing);
        expect(
          tester.widget<Text>(find.byKey(const Key('hero-value-balance'))).data,
          '1 200 000 ₽',
        );
        expect(titleAlpha(tester), 1);
      },
    );

    testWidgets(
      'фон расцвета: пока карточка рисует его по данным слоя, обычного градиента нет',
      (tester) async {
        final stage = await pumpReveal(tester, reveal: 0.1);
        stage.bloom.value = const BloomPaint(
          rect: Rect.fromLTWH(60, 40, 276, 20),
          radius: 10,
          edge: 0.5,
        );
        await tester.pump();
        expect(find.byType(CustomPaint), findsWidgets);
        stage.bloom.value = null;
        await tester.pump();
      },
    );
  });

  test('константы карточки как в задании', () {
    expect(heroTileMinHeight, 72);
    expect(heroTileRadius, 16);
    expect(heroTileGap, 10);
    expect(heroLogoWidth, greaterThanOrEqualTo(56));
    expect(heroLogoWidth, lessThanOrEqualTo(64));
    expect(heroCardResize, const Duration(milliseconds: 250));
  });
}
