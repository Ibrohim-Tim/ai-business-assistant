import 'package:app/app/button_label.dart';
import 'package:app/app/stale_data_notice.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/chat/bloc/chat_state.dart';
import 'package:app/features/chat/data/chat_models.dart';
import 'package:app/features/chat/ui/chat_bubbles.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';

// Пузыри чата (вариант V1): раскладка, цвета только из темы, подписи для чтения, масштабы 1,0, 2,0 и максимум, обе темы.

const double maxScale = 3.1176;
const List<double> scales = [1.0, 2.0, maxScale];
const List<double> widths = [320, 360, 402];

String nb(String s) => s.replaceAll(' ', ' ');

ChatAnswer receivables() => ChatAnswer(
  status: ChatStatus.ok,
  intent: 'receivables_total',
  title: 'Показываю: кто нам должен',
  headline: ChatHeadline(label: 'Нам должны', value: nb('150 000 ₽')),
  notes: ['Должников: 2.', 'Из них просрочено: ${nb('120 000 ₽')}.'],
  items: [
    ChatItem(
      name: 'Альфа',
      detail: 'просрочено на ${nb('71 день')}',
      amount: nb('120 000 ₽'),
    ),
    ChatItem(
      name: 'Гамма',
      detail: 'срок ${nb('10 октября')}',
      amount: nb('30 000 ₽'),
    ),
  ],
  asOf: '2026-09-29',
  dataLine: 'Данные на ${nb('29 сентября 2026 года')}',
  suggestions: const [
    ChatChip(label: 'Кто просрочил платёж?', intent: 'receivables_overdue'),
  ],
);

Future<void> pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  double scale = 1.0,
  double width = 402,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(brightness),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(screenPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [child],
          ),
        ),
      ),
    ),
  );
}

TextStyle styleOf(WidgetTester tester, Finder f) =>
    tester.widget<Text>(f).style!;

AppPalette paletteOf(Brightness b) => AppPalette.of(b);

void main() {
  setUpAll(loadRoboto);
  longTextTests();

  for (final brightness in Brightness.values) {
    group('тема ${brightness.name}', () {
      final p = paletteOf(brightness);

      testWidgets('пузырь вопроса справа: заливка акцента и текст на ней', (
        tester,
      ) async {
        await pump(
          tester,
          const ChatQuestionBubble(text: 'Кто мне должен?'),
          brightness: brightness,
        );
        final box = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(ChatQuestionBubble),
            matching: find.byType(DecoratedBox),
          ),
        );
        expect((box.decoration as BoxDecoration).color, p.accentFill);
        expect(styleOf(tester, find.text('Кто мне должен?')).color, p.onAccent);
        final bubble = tester.getRect(find.byType(DecoratedBox).last);
        expect(
          bubble.right,
          closeTo(402 - screenPadding, 0.5),
          reason: 'прижат вправо',
        );
        expect(bubble.left, greaterThan(screenPadding));
      });

      testWidgets(
        'пузырь ответа слева: карточка темы с рамкой, порядок сверху вниз',
        (tester) async {
          await pump(
            tester,
            ChatAnswerBubble(answer: receivables()),
            brightness: brightness,
          );
          final box = tester.widget<DecoratedBox>(
            find
                .descendant(
                  of: find.byType(ChatAnswerBubble),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          );
          final deco = box.decoration as BoxDecoration;
          expect(deco.color, p.card);
          expect((deco.border! as Border).top.color, p.cardBorder);
          final bubble = tester.getRect(find.byType(DecoratedBox).first);
          expect(
            bubble.left,
            closeTo(screenPadding, 0.5),
            reason: 'прижат влево',
          );

          double top(Finder f) => tester.getTopLeft(f).dy;
          final order = [
            top(find.text('Показываю: кто нам должен')),
            top(find.text('Нам должны')),
            top(find.byKey(const Key('chat-headline-value'))),
            top(find.text('Должников: 2.')),
            top(find.text('Альфа')),
            top(find.text('Гамма')),
            top(find.byKey(const Key('chat-data-line'))),
          ];
          for (var i = 0; i < order.length - 1; i++) {
            expect(
              order[i],
              lessThan(order[i + 1]),
              reason: 'элемент $i выше элемента ${i + 1}',
            );
          }
        },
      );

      testWidgets(
        'цвета текста: заголовок и подписи приглушены, значение и имена основным, просрочка цветом ошибки',
        (tester) async {
          await pump(
            tester,
            ChatAnswerBubble(answer: receivables()),
            brightness: brightness,
          );
          expect(
            styleOf(tester, find.text('Показываю: кто нам должен')).color,
            p.textSecondary,
          );
          expect(
            styleOf(tester, find.text('Нам должны')).color,
            p.textSecondary,
          );
          expect(
            styleOf(tester, find.byKey(const Key('chat-headline-value'))).color,
            p.text,
          );
          expect(styleOf(tester, find.text('Альфа')).color, p.text);
          expect(
            styleOf(tester, find.text('просрочено на ${nb('71 день')}')).color,
            p.error,
          );
          expect(
            styleOf(tester, find.text('срок ${nb('10 октября')}')).color,
            p.textSecondary,
          );
          expect(
            styleOf(tester, find.text(nb('120 000 ₽')).last).color,
            p.text,
          );
          expect(
            styleOf(tester, find.byKey(const Key('chat-data-line'))).color,
            p.textSecondary,
          );
        },
      );

      testWidgets(
        'ошибка: текст цветом ошибки; «Повторить» только когда повтор есть',
        (tester) async {
          var taps = 0;
          await pump(
            tester,
            ChatErrorBubble(
              failure: ChatFailure.network,
              onRetry: () => taps++,
            ),
            brightness: brightness,
          );
          expect(
            styleOf(tester, find.textContaining('Нет связи')).color,
            p.error,
          );
          await tester.tap(find.byKey(const Key('chat-retry')));
          expect(taps, 1);
          await pump(
            tester,
            const ChatErrorBubble(failure: ChatFailure.rateLimited),
            brightness: brightness,
          );
          expect(find.byKey(const Key('chat-retry')), findsNothing);
          expect(
            find.text('Слишком много вопросов, попробуйте позже.'),
            findsOneWidget,
          );
        },
      );
    });
  }

  group('строки списка', () {
    testWidgets('при обычном шрифте сумма справа от имени на одном уровне', (
      tester,
    ) async {
      await pump(tester, ChatAnswerBubble(answer: receivables()));
      final name = tester.getTopLeft(find.text('Альфа'));
      final amount = tester.getTopLeft(find.text(nb('120 000 ₽')).last);
      expect(amount.dx, greaterThan(name.dx + 100));
      expect(amount.dy, closeTo(name.dy, 2));
    });

    testWidgets('при крупном шрифте сумма уходит под имя и подробность', (
      tester,
    ) async {
      await pump(tester, ChatAnswerBubble(answer: receivables()), scale: 2.0);
      final name = tester.getTopLeft(find.text('Альфа'));
      final amount = tester.getTopLeft(find.text(nb('120 000 ₽')).last);
      expect(amount.dy, greaterThan(name.dy));
      expect(amount.dx, closeTo(name.dx, 1));
    });

    testWidgets('строка без подробности и без суммы не ломается', (
      tester,
    ) async {
      final a = ChatAnswer(
        status: ChatStatus.ok,
        items: const [ChatItem(name: 'Только имя', detail: '', amount: '')],
      );
      await pump(tester, ChatAnswerBubble(answer: a));
      expect(find.text('Только имя'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('ответы без цифры', () {
    testWidgets('отказ и «не понял»: только сообщение', (tester) async {
      await pump(
        tester,
        ChatAnswerBubble(
          answer: const ChatAnswer(
            status: ChatStatus.unclear,
            message: 'Не понял вопрос. Выберите из списка',
          ),
        ),
      );
      expect(find.text('Не понял вопрос. Выберите из списка'), findsOneWidget);
      expect(find.byKey(const Key('chat-headline-value')), findsNothing);
      expect(find.byKey(const Key('chat-data-line')), findsNothing);
    });

    testWidgets(
      'нет данных и пустой список с датой: сообщение и «Данные на …»',
      (tester) async {
        await pump(
          tester,
          ChatAnswerBubble(
            answer: ChatAnswer(
              status: ChatStatus.ok,
              message: 'Просроченных долгов нет.',
              dataLine: 'Данные на ${nb('29 сентября 2026 года')}',
            ),
          ),
        );
        expect(find.text('Просроченных долгов нет.'), findsOneWidget);
        expect(find.byKey(const Key('chat-data-line')), findsOneWidget);
      },
    );
  });

  group('чтение вслух', () {
    testWidgets(
      'ответ — один узел «Ответ: …» в порядке пузыря, внутренних текстов отдельными узлами нет',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pump(tester, ChatAnswerBubble(answer: receivables()));
        final found = find.bySemanticsLabel(
          RegExp(r'^Ответ: Показываю: кто нам должен\.'),
        );
        expect(found, findsOneWidget);
        final node = tester.getSemantics(found).getSemanticsData();
        expect(node.label, startsWith('Ответ: Показываю: кто нам должен.'));
        expect(node.label, contains('Нам должны ${nb('150 000 ₽')}.'));
        expect(
          node.label,
          contains(
            'Альфа, просрочено на ${nb('71 день')}, ${nb('120 000 ₽')}.',
          ),
        );
        expect(
          node.label,
          endsWith('Данные на ${nb('29 сентября 2026 года')}.'),
        );
        expect(node.label, contains('Должников: 2.'));
        expect(
          node.label.indexOf('Должников'),
          lessThan(node.label.indexOf('Альфа')),
        );
        expect(
          find.bySemanticsLabel('Альфа'),
          findsNothing,
          reason: 'строки внутри одного узла',
        );
        expect(
          node.flagsCollection.isLiveRegion,
          isFalse,
          reason: 'объявляет экран, один раз, а не live-region',
        );
        handle.dispose();
      },
    );

    testWidgets('вопрос: «Вы спросили: …»', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, const ChatQuestionBubble(text: 'Сколько на счетах?'));
      expect(
        find.bySemanticsLabel('Вы спросили: Сколько на счетах?'),
        findsOneWidget,
      );
      handle.dispose();
    });

    test('readout и объявление', () {
      expect(
        answerReadout(
          const ChatAnswer(
            status: ChatStatus.unclear,
            message: 'Не понял вопрос. Выберите из списка',
          ),
        ),
        'Не понял вопрос. Выберите из списка.',
      );
      expect(
        answerAnnouncement(receivables()),
        'Ответ: Показываю: кто нам должен. Нам должны ${nb('150 000 ₽')}.',
      );
      expect(
        answerAnnouncement(
          const ChatAnswer(
            status: ChatStatus.noData,
            message: 'Данных пока нет.',
          ),
        ),
        'Ответ: Данных пока нет.',
      );
      expect(
        answerAnnouncement(
          ChatAnswer(
            status: ChatStatus.ok,
            dataLine: 'Данные на ${nb('29 сентября 2026 года')}',
          ),
        ),
        'Ответ: Данные на ${nb('29 сентября 2026 года')}.',
      );
    });
  });

  group('загрузка', () {
    testWidgets('«Ищу ответ»: не live-region, без анимации', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, const ChatLoadingBubble());
      expect(find.text('Ищу ответ'), findsOneWidget);
      final found = find.bySemanticsLabel('Ищу ответ');
      expect(found, findsOneWidget);
      expect(
        tester
            .getSemantics(found)
            .getSemanticsData()
            .flagsCollection
            .isLiveRegion,
        isFalse,
      );
      expect(
        tester.hasRunningAnimations,
        isFalse,
        reason: 'ни тикера, ни анимации: «без движения» ничего не меняет',
      );
      await tester.pumpAndSettle();
      handle.dispose();
    });
  });

  group('ошибка', () {
    testWidgets(
      'читается «Ответ: текст», кнопка «Повторить» отдельным узлом, цель не меньше 44',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pump(
          tester,
          ChatErrorBubble(failure: ChatFailure.server, onRetry: () {}),
        );
        expect(
          find.bySemanticsLabel(
            'Ответ: Сервер временно недоступен. Повторите чуть позже.',
          ),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Повторить'), findsOneWidget);
        final size = tester.getSize(find.byKey(const Key('chat-retry')));
        expect(size.height, greaterThanOrEqualTo(44));
        expect(
          find.descendant(
            of: find.byKey(const Key('chat-retry')),
            matching: find.byType(ButtonLabel),
          ),
          findsOneWidget,
        );
        handle.dispose();
      },
    );

    testWidgets('429 с Retry-After: срок в минутах, повтора нет', (
      tester,
    ) async {
      await pump(
        tester,
        const ChatErrorBubble(
          failure: ChatFailure.rateLimited,
          retryAfterSeconds: 720,
        ),
      );
      expect(
        find.text('Слишком много вопросов. Попробуйте через 12 мин.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('chat-retry')), findsNothing);
    });
  });

  group('чипы', () {
    const chips = [
      ChatChip(label: 'Кто просрочил платёж?', intent: 'receivables_overdue'),
      ChatChip(label: 'Что я должен?', intent: 'payables_total'),
      ChatChip(
        label: 'Расходы за прошлый месяц',
        intent: 'expenses_total',
        period: 'last_month',
      ),
      ChatChip(
        label: 'Какие платежи на этой неделе?',
        intent: 'payables_due_week',
      ),
    ];

    testWidgets('переносятся по строкам и нажимаются; цель не меньше 44', (
      tester,
    ) async {
      final tapped = <String>[];
      await pump(
        tester,
        ChatChips(chips: chips, onTap: (c) => tapped.add(c.label)),
        width: 320,
      );
      final rows = {
        for (final c in chips) tester.getTopLeft(find.text(c.label)).dy.round(),
      };
      expect(
        rows.length,
        greaterThan(1),
        reason: 'на 320 pt чипы не помещаются в одну строку',
      );
      // между строками чипов зазор 6, а не слипшиеся строки
      final tops = <double>{
        for (final c in chips)
          tester
              .getRect(
                find.byKey(Key('chat-chip-${c.intent}-${c.period ?? ''}')),
              )
              .top,
      }.toList()..sort();
      final firstRowBottom = chips
          .map(
            (c) => tester.getRect(
              find.byKey(Key('chat-chip-${c.intent}-${c.period ?? ''}')),
            ),
          )
          .where((r) => r.top == tops.first)
          .map((r) => r.bottom)
          .reduce((a, b) => a > b ? a : b);
      expect(tops[1] - firstRowBottom, closeTo(6, 0.5));
      for (final c in chips) {
        final inkWell = find.byKey(
          Key('chat-chip-${c.intent}-${c.period ?? ''}'),
        );
        expect(
          tester.getSize(inkWell).height,
          greaterThanOrEqualTo(44),
          reason: c.label,
        );
        expect(
          tester.getSize(inkWell).width,
          greaterThanOrEqualTo(44),
          reason: c.label,
        );
      }
      await tester.tap(find.text('Что я должен?'));
      expect(tapped, ['Что я должен?']);
    });

    testWidgets('чтение: кнопки «Спросить: …» по порядку', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, ChatChips(chips: chips, onTap: (_) {}));
      for (final c in chips) {
        final node = tester.getSemantics(
          find.bySemanticsLabel('Спросить: ${c.label}'),
        );
        expect(node.flagsCollection.isButton, isTrue, reason: c.label);
        expect(
          node.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
          reason: c.label,
        );
      }
      handle.dispose();
    });

    for (final brightness in Brightness.values) {
      testWidgets(
        'первый чип выделен рамкой акцента темы (${brightness.name})',
        (tester) async {
          final p = paletteOf(brightness);
          await pump(
            tester,
            ChatChips(chips: chips, onTap: (_) {}, highlightFirst: true),
            brightness: brightness,
          );
          Color border(String intent, String period) {
            final material = tester.widget<Material>(
              find
                  .ancestor(
                    of: find.byKey(Key('chat-chip-$intent-$period')),
                    matching: find.byType(Material),
                  )
                  .first,
            );
            return ((material.shape! as RoundedRectangleBorder).side).color;
          }

          expect(border('receivables_overdue', ''), p.accent);
          expect(border('payables_total', ''), p.cardBorder);
        },
      );
    }

    testWidgets('без чипов ничего не рисуется', (tester) async {
      await pump(tester, ChatChips(chips: const [], onTap: (_) {}));
      expect(find.byType(InkWell), findsNothing);
    });
  });

  group('плашка устаревших данных', () {
    testWidgets('показывает текст чата в тех же красках, что плашка «Обзора»', (
      tester,
    ) async {
      await pump(
        tester,
        StaleDataBanner(
          text:
              'Данные на ${nb('24 сентября 2026 года')}: они старше трёх дней.',
        ),
      );
      expect(find.byKey(const Key('stale-notice')), findsOneWidget);
      expect(find.textContaining('они старше трёх дней'), findsOneWidget);
    });
  });

  group(
    'масштабы 1,0, 2,0 и максимум на 320, 360, 402: ничего не переполняется',
    () {
      for (final brightness in Brightness.values) {
        for (final scale in scales) {
          for (final width in widths) {
            testWidgets(
              '${brightness.name}, масштаб $scale, ширина ${width.toInt()}',
              (tester) async {
                await pump(
                  tester,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const ChatQuestionBubble(
                        text: 'Кто мне должен деньги по просроченным счетам за прошлый квартал?',
                      ),
                      ChatAnswerBubble(answer: receivables()),
                      ChatErrorBubble(
                        failure: ChatFailure.network,
                        onRetry: () {},
                      ),
                      const ChatLoadingBubble(),
                      ChatChips(chips: chatBubblesChips, onTap: (_) {}),
                    ],
                  ),
                  brightness: brightness,
                  scale: scale,
                  width: width,
                );
                expect(tester.takeException(), isNull);
                final answer = tester.getRect(find.byType(DecoratedBox).at(1));
                expect(
                  answer.width,
                  lessThanOrEqualTo(
                    width * chatBubbleWidthFactor + 0.5 + screenPadding * 0,
                  ),
                );
                // крупное значение целиком внутри пузыря
                final value = tester.getRect(
                  find.byKey(const Key('chat-headline-value')),
                );
                expect(
                  value.right,
                  lessThanOrEqualTo(answer.right + 0.5),
                  reason: 'значение выходит за пузырь',
                );
                expect(value.left, greaterThanOrEqualTo(answer.left - 0.5));
              },
            );
          }
        }
      }
    },
  );

  test('значение главной цифры ограничено по масштабу', () {
    expect(chatValueMaxTextScale, 1.6);
    expect(chatBubbleWidthFactor, 0.92);
    expect(chatMinTarget, 44);
  });

  testWidgets('счётчики строк текста в пузыре не обрезаны многоточием', (
    tester,
  ) async {
    await pump(
      tester,
      ChatAnswerBubble(answer: receivables()),
      scale: maxScale,
      width: 320,
    );
    for (final e in find.byType(RichText).evaluate()) {
      final paragraph = e.renderObject! as RenderParagraph;
      expect(paragraph.didExceedMaxLines, isFalse);
    }
  });
}

const List<ChatChip> chatBubblesChips = [
  ChatChip(label: 'Кто просрочил платёж?', intent: 'receivables_overdue'),
  ChatChip(label: 'Какие платежи на этой неделе?', intent: 'payables_due_week'),
];

// Мелкие замечания по ответам с длинным текстом (масштаб 1,0).
void longTextTests() {
  const longTitle =
      'РСВ и 6-НДФЛ за 9 месяцев (25.10 — воскресенье), уведомление об исчисленных суммах';

  ChatAnswer deadlines(String amount) => ChatAnswer(
    status: ChatStatus.ok,
    intent: 'deadlines_next',
    title: 'Показываю: ближайшие сроки',
    items: [
      ChatItem(
        name: longTitle,
        detail: 'через ${nb('27 дней')}',
        amount: amount,
      ),
    ],
    asOf: '2026-09-29',
    dataLine: 'Данные на ${nb('29 сентября 2026 года')}',
  );

  for (final width in [320.0, 360.0, 402.0]) {
    testWidgets(
      'срок без суммы: подпись «сумма пока неизвестна» под названием, оно не сжато (ширина $width)',
      (tester) async {
        await pump(
          tester,
          ChatAnswerBubble(answer: deadlines('сумма пока неизвестна')),
          width: width,
        );
        final name = tester.getRect(find.text(longTitle));
        final amount = tester.getRect(find.text('сумма пока неизвестна'));
        expect(
          amount.top,
          greaterThanOrEqualTo(name.bottom - 0.5),
          reason: 'подпись под названием, а не рядом',
        );
        final bubble = tester.getRect(find.byType(ChatAnswerBubble));
        // название занимает почти всю ширину пузыря за вычетом полей, а не узкий столбец рядом с подписью
        expect(name.width, greaterThan(bubble.width - 60));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('срок с суммой: сумма справа от названия (ширина $width)', (
      tester,
    ) async {
      await pump(
        tester,
        ChatAnswerBubble(answer: deadlines(nb('75 000 ₽'))),
        width: width,
      );
      final name = tester.getRect(find.text(longTitle));
      final amount = tester.getRect(find.text(nb('75 000 ₽')));
      expect(amount.left, greaterThanOrEqualTo(name.right - 0.5));
      expect(amount.top, lessThan(name.bottom));
    });

    testWidgets(
      'длинный текст ответа: всё внутри пузыря, переполнения нет (ширина $width)',
      (tester) async {
        final answer = ChatAnswer(
          status: ChatStatus.ok,
          intent: 'overview',
          title: 'Показываю: общая картина по компании за последние три завершённых месяца работы',
          headline: ChatHeadline(
            label: 'Прибыль за три последних завершённых месяца',
            value: nb('-1 234 567 890,12 ₽'),
          ),
          message:
              'Сообщение подлиннее, чтобы переносилось на несколько строк и не обрезалось ни справа, ни снизу в пузыре ответа. ' *
              3,
          notes: ['Заметка ${'очень длинная ' * 12}.'],
          items: const [],
          asOf: '2026-09-29',
          dataLine: 'Данные на ${nb('29 сентября 2026 года')}',
        );
        await pump(tester, ChatAnswerBubble(answer: answer), width: width);
        expect(tester.takeException(), isNull);
        final bubble = tester.getRect(find.byType(ChatAnswerBubble));
        for (final t in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(ChatAnswerBubble),
            matching: find.byType(Text),
          ),
        )) {
          final r = tester.getRect(find.byWidget(t));
          expect(r.left, greaterThanOrEqualTo(bubble.left - 0.5));
          expect(
            r.right,
            lessThanOrEqualTo(bubble.right + 0.5),
            reason: '«${t.data}» выходит вправо',
          );
          expect(
            r.bottom,
            lessThanOrEqualTo(bubble.bottom + 0.5),
            reason: '«${t.data}» выходит вниз',
          );
        }
      },
    );
  }
}
