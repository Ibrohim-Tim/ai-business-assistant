import 'package:app/core/network/api_error.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/charts_messages.dart'
    show axisNotZeroNote;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/charts_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/word_checks.dart';
import 'charts_screen_test.dart'
    show card, cardIds, cardTitles, pumpCharts, maxIosScale;

// Доступность раздела: у карточки одна подпись для чтения вслух (speech_text сервера), сам график и всё внутри карточки из
// дерева семантики исключено, заголовки — заголовки, кнопки читаются и не меньше 44 pt (iOS) и 48 dp (Android), слова не
// рвутся на 320/360/402 при 1,0 / 2,0 / 3,12.

Finder spoken(String id, String speech) => find.descendant(
  of: card(id),
  matching: find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == speech,
  ),
);

void main() {
  setUpAll(loadRoboto);

  group('подписи для чтения вслух', () {
    final speeches = <String, String>{
      // пометка «Шкала не с нуля» дописана в подпись: у образца остаток 1,5–2,4 млн ₽, ось усечена
      'balance': '${sampleBalance().speechText} $axisNotZeroNote.',
      'income-expenses': sampleCashflow().speechText,
      'profit': sampleCashflow().speechText,
      'expenses': sampleExpenses().speechText,
      'receivables': sampleAging().speechText,
      'payments': samplePayments().speechText,
    };

    for (final id in cardIds) {
      testWidgets(
        'карточка «$id»: одна подпись speech_text, внутри семантика исключена',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpCharts(tester, ChartsFixture());
          final node = spoken(id, speeches[id]!);
          expect(node, findsOneWidget);
          final widget = tester.widget<Semantics>(node);
          expect(widget.container, isTrue);
          expect(
            widget.excludeSemantics,
            isTrue,
            reason: 'всё внутри не читается второй раз',
          );
          handle.dispose();
        },
      );
    }

    testWidgets(
      'в дереве семантики есть озвучка каждой карточки, а видимые строки и подписи осей отдельно не читаются',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCharts(tester, ChartsFixture());
        for (final speech in speeches.values) {
          expect(find.bySemanticsLabel(speech), findsWidgets);
        }
        // видимые подписи под графиками не дублируют озвучку
        for (final summary in [
          sampleBalance().summaryText,
          sampleCashflow().summaryText,
          sampleExpenses().summaryText,
          sampleAging().summaryText,
          samplePayments().summaryText,
        ]) {
          expect(find.bySemanticsLabel(summary), findsNothing);
        }
        for (final axis in [
          'Апр',
          'Май',
          'Сен',
          'Доходы',
          'Расходы',
          'Зарплата',
        ]) {
          expect(find.bySemanticsLabel(axis), findsNothing, reason: axis);
        }
        handle.dispose();
      },
    );

    testWidgets(
      'озвучка берётся с сервера как есть: другой текст сервера — другая подпись',
      (tester) async {
        final handle = tester.ensureSemantics();
        final a = sampleAging();
        final f = ChartsFixture()
          ..returnsAging(
            AgingChart(
              asOf: a.asOf,
              totalKopecks: a.totalKopecks,
              buckets: a.buckets,
              overdueKopecks: a.overdueKopecks,
              summaryText: a.summaryText,
              speechText: 'Новый текст для чтения вслух.',
            ),
          );
        await pumpCharts(tester, f);
        expect(
          spoken('receivables', 'Новый текст для чтения вслух.'),
          findsOneWidget,
        );
        handle.dispose();
      },
    );

    testWidgets(
      'при списке вместо графика (3,12) озвучка та же, список из семантики исключён',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCharts(
          tester,
          ChartsFixture(),
          scale: maxIosScale,
          height: 20000,
        );
        // списком оси нет, поэтому пометка «Шкала не с нуля» в подпись не входит: только строка сервера
        expect(spoken('balance', sampleBalance().speechText), findsOneWidget);
        expect(find.bySemanticsLabel('апрель 2026'), findsNothing);
        handle.dispose();
      },
    );
  });

  group('заголовки и кнопки', () {
    testWidgets(
      'заголовок вкладки и заголовки карточек — заголовки для чтения с экрана',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCharts(tester, ChartsFixture());
        expect(
          tester.getSemantics(find.byKey(const Key('charts-title'))),
          isSemantics(isHeader: true, label: 'Графики'),
        );
        for (var i = 0; i < cardIds.length; i++) {
          final title = find.descendant(
            of: card(cardIds[i]),
            matching: find.text(cardTitles[i]),
          );
          expect(
            tester.getSemantics(title),
            isSemantics(isHeader: true, label: cardTitles[i]),
            reason: cardIds[i],
          );
        }
        handle.dispose();
      },
    );

    testWidgets(
      '«Повторить» на карточке с ошибкой читается как кнопка (вне исключённой подписи)',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCharts(
          tester,
          ChartsFixture()..agingThrows(const ApiNetworkError()),
        );
        final retry = find.descendant(
          of: card('receivables'),
          matching: find.byType(OutlinedButton),
        );
        expect(retry, findsOneWidget);
        expect(
          tester.getSemantics(retry),
          matchesSemantics(
            label: 'Повторить',
            isButton: true,
            isEnabled: true,
            hasEnabledState: true,
            hasTapAction: true,
            isFocusable: true,
            hasFocusAction: true,
          ),
        );
        handle.dispose();
      },
    );

    testWidgets('кнопки периода читаются как «3 мес», «6 мес», «12 мес»', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpCharts(tester, ChartsFixture());
      for (final label in ['3 мес', '6 мес', '12 мес']) {
        expect(find.bySemanticsLabel(label), findsOneWidget);
      }
      handle.dispose();
    });
  });

  group('области нажатия (iOS 44 pt, Android 48 dp) и подписи', () {
    for (final width in [320.0, 360.0, 402.0]) {
      for (final scale in [1.0, 2.0, maxIosScale]) {
        testWidgets(
          '${width.toInt()} pt, масштаб $scale: данные и кнопки периода',
          (tester) async {
            final handle = tester.ensureSemantics();
            await pumpCharts(
              tester,
              ChartsFixture(),
              width: width,
              scale: scale,
              height: 30000,
            );
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            handle.dispose();
          },
        );

        testWidgets(
          '${width.toInt()} pt, масштаб $scale: все карточки с ошибкой и «Повторить»',
          (tester) async {
            final handle = tester.ensureSemantics();
            await pumpCharts(
              tester,
              ChartsFixture()..allThrow(const ApiNetworkError()),
              width: width,
              scale: scale,
              height: 30000,
            );
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            handle.dispose();
          },
        );
      }
    }
  });

  group('слова не рвутся посреди слова', () {
    for (final width in [320.0, 360.0, 402.0]) {
      for (final scale in [1.0, 2.0, maxIosScale]) {
        for (final (name, fixture) in [
          ('данные', () => ChartsFixture()),
          ('ошибки', () => ChartsFixture()..allThrow(const ApiNetworkError())),
          (
            'пусто',
            () => ChartsFixture()
              ..returnsCashflow(sampleCashflow(empty: true))
              ..returnsExpenses(sampleExpenses(empty: true))
              ..returnsAging(sampleAging(empty: true))
              ..returnsPayments(samplePayments(empty: true)),
          ),
        ]) {
          testWidgets('$name, ${width.toInt()} pt, масштаб $scale', (
            tester,
          ) async {
            await pumpCharts(
              tester,
              fixture(),
              width: width,
              scale: scale,
              height: 30000,
            );
            expect(tester.takeException(), isNull);
            final id =
                'Графики: $name|${width.toInt()}|${scale == maxIosScale ? '3.12' : scale}';
            final tooWide = wordsThatDoNotFit(tester);
            final measured = {for (final f in tooWide) f.word};
            final broken = brokenWords(tester);
            expect(
              broken,
              measured,
              reason:
                  '$id: способы расходятся: разорвано $broken, шире абзаца $tooWide',
            );
            final known =
                chartsKnownBroken[id] ?? const <String, List<(int, int)>>{};
            expect(
              measured,
              known.keys.toSet(),
              reason: '$id: слова шире колонки: $tooWide',
            );
            for (final f in tooWide) {
              expect(
                known[f.word]!.any(
                  (k) =>
                      (f.width - k.$1).abs() <= 1 &&
                      (f.available - k.$2).abs() <= 1,
                ),
                isTrue,
                reason:
                    '$id: «${f.word}» ${f.width.round()} при колонке ${f.available.round()} нет в реестре ${known[f.word]}',
              );
              expect(
                f.width,
                greaterThan(f.available),
                reason: '${f.word} должно быть шире колонки',
              );
            }
          });
        }
      }
    }
  });
}

/// Слова, которые шире колонки карточки и потому разорваны (основной текст растёт вместе с настройкой пользователя, предела
/// нет, как на остальных экранах). Это тексты сервера, где дата и сумма склеены неразрывными пробелами («29 сентября 2026
/// года:», «1 080 000 ₽,»: слово из 12–21 знака), слова легенды на 320 pt при 3,12 и текст ошибки на 320 pt при 3,12. Ключ
/// `экран|ширина|масштаб`, значение: слово -> список (ширина слова, ширина колонки), измерено на Roboto.
const Map<String, Map<String, List<(int, int)>>> chartsKnownBroken = {
  'Графики: данные|320|2.0': {
    '29 октября 2026 года:': [(312, 254)],
    '29 сентября 2026 года:': [(328, 254)],
  },
  'Графики: данные|320|3.12': {
    '1 080 000 ₽,': [(262, 254)],
    '1 149 000 ₽.': [(265, 254)],
    '1 529 482 ₽.': [(265, 254)],
    '1 800 000 ₽,': [(262, 254)],
    '2 241 586 ₽,': [(262, 254)],
    '2 241 586 ₽.': [(265, 254)],
    '2 500 000 ₽,': [(262, 254)],
    '29 октября 2026 года:': [(484, 254)],
    '29 сентября:': [(280, 254)],
    '29 сентября': [(269, 254)],
    '29 сентября 2026 года:': [(509, 254)],
    '«Зарплата»:': [(264, 254)],
    'Материалы': [(256, 234)],
    'Остальные': [(247, 234)],
    'просрочено': [(264, 234), (264, 254)],
    'Просрочка': [(242, 234)],
  },
  'Графики: данные|360|2.0': {
    '29 октября 2026 года:': [(312, 294)],
    '29 сентября 2026 года:': [(328, 294)],
  },
  'Графики: данные|360|3.12': {
    '29 октября 2026 года:': [(484, 294)],
    '29 сентября 2026 года:': [(509, 294)],
  },
  'Графики: данные|402|3.12': {
    '29 октября 2026 года:': [(484, 336)],
    '29 сентября 2026 года:': [(509, 336)],
  },
  'Графики: ошибки|320|3.12': {
    'повторите.': [(242, 228)],
    'Проверьте': [(235, 228)],
    'сервером.': [(229, 228)],
  },
  'Графики: пусто|320|2.0': {
    '29 октября 2026 года': [(305, 254)],
    '29 сентября 2026 года:': [(328, 254)],
  },
  'Графики: пусто|320|3.12': {
    '1 529 482 ₽.': [(265, 254)],
    '29 октября 2026 года': [(473, 254)],
    '29 сентября': [(269, 254)],
    '29 сентября 2026 года:': [(509, 254)],
  },
  'Графики: пусто|360|2.0': {
    '29 октября 2026 года': [(305, 294)],
    '29 сентября 2026 года:': [(328, 294)],
  },
  'Графики: пусто|360|3.12': {
    '29 октября 2026 года': [(473, 294)],
    '29 сентября 2026 года:': [(509, 294)],
  },
  'Графики: пусто|402|3.12': {
    '29 октября 2026 года': [(473, 336)],
    '29 сентября 2026 года:': [(509, 336)],
  },
};
