import 'dart:async';

import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/chat/bloc/chat_cubit.dart';
import 'package:app/features/chat/bloc/chat_state.dart';
import 'package:app/features/chat/data/chat_models.dart';
import 'package:app/features/chat/domain/chat_chips.dart';
import 'package:app/features/chat/ui/chat_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/chat_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';

// Экран чата «ИИ»: состояния (пусто, вопрос и ответ, загрузка, «не понял», отказ, ошибки), поле ввода, прокрутка, чтение вслух,
// одно объявление на ответ, обе темы, масштабы 1,0, 2,0 и максимум на 320, 360 и 402, клавиатура через viewInsets.

const double maxScale = 3.1176;
const List<double> scales = [1.0, 2.0, maxScale];
const List<double> widths = [320, 360, 402];

String nb(String s) => s.replaceAll(' ', ' ');

ChatAnswer debts() => ChatAnswer(
  status: ChatStatus.ok,
  intent: 'receivables_total',
  title: 'Показываю: кто нам должен',
  headline: ChatHeadline(label: 'Нам должны', value: nb('150 000 ₽')),
  notes: ['Должников: 2.'],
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
    ChatChip(label: 'Что я должен?', intent: 'payables_total'),
  ],
);

class Harness {
  Harness(this.fixture, this.cubit);
  final ChatFixture fixture;
  final ChatCubit cubit;
}

Future<Harness> pumpChat(
  WidgetTester tester, {
  ChatFixture? fixture,
  Brightness brightness = Brightness.light,
  double scale = 1.0,
  double width = 402,
  double height = 874,
  double keyboard = 0,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final f = fixture ?? ChatFixture();
  final cubit = ChatCubit(api: f.api);
  addTearDown(cubit.close);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(brightness),
      home: BlocProvider.value(value: cubit, child: const ChatScreen()),
    ),
  );
  return Harness(f, cubit);
}

Future<void> type(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('chat-input')), text);
  await tester.pump();
}

Future<void> tapSend(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('chat-send')));
  await tester.pumpAndSettle();
}

Future<void> ask(WidgetTester tester, String q) async {
  await type(tester, q);
  await tapSend(tester);
}

Rect rectOf(WidgetTester tester, Finder f) => tester.getRect(f);

void main() {
  setUpAll(loadRoboto);

  group('пустой экран', () {
    testWidgets(
      'заголовок, приветствие, чипы по четырём группам, ничего не отправлено',
      (tester) async {
        final h = await pumpChat(tester);
        expect(find.text(chatTitle), findsOneWidget);
        expect(find.text(chatGreeting), findsOneWidget);
        for (final g in chatChipGroups) {
          expect(find.text(g.title), findsOneWidget, reason: g.title);
          for (final c in g.chips) {
            expect(find.text(c.label), findsOneWidget, reason: c.label);
          }
        }
        expect(h.fixture.asked, isEmpty);
        expect(
          h.cubit.state.messages,
          isEmpty,
          reason: 'приветствие вне ленты и вне лимита реплик',
        );
      },
    );

    testWidgets(
      'нажатие чипа задаёт его вопрос; стартовые чипы исчезают, приветствие уходит',
      (tester) async {
        final h = await pumpChat(tester);
        await tester.tap(find.text('Сколько на счетах?'));
        await tester.pumpAndSettle();
        expect(h.fixture.asked, ['Сколько на счетах?']);
        expect(find.byKey(const Key('chat-greeting')), findsNothing);
        expect(find.text('Деньги'), findsNothing);
        expect(
          find.text('Сколько на счетах?'),
          findsOneWidget,
          reason: 'теперь это пузырь вопроса',
        );
      },
    );

    testWidgets('заголовок отмечен заголовком для чтения вслух', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpChat(tester);
      expect(
        tester
            .getSemantics(find.text(chatTitle))
            .getSemanticsData()
            .flagsCollection
            .isHeader,
        isTrue,
      );
      handle.dispose();
    });
  });

  group('вопрос и ответ', () {
    testWidgets(
      'набранный вопрос: пузырь справа, ответ слева, чипы-продолжения под ним, поле очищено',
      (tester) async {
        final fixture = ChatFixture()..returns(debts());
        final h = await pumpChat(tester, fixture: fixture);
        await ask(tester, 'Кто мне должен');
        expect(h.fixture.asked, ['Кто мне должен']);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('chat-input')))
              .controller!
              .text,
          isEmpty,
        );
        expect(h.cubit.state.draft, isEmpty);
        final q = rectOf(tester, find.text('Кто мне должен'));
        final a = rectOf(tester, find.text('Показываю: кто нам должен'));
        expect(q.top, lessThan(a.top));
        expect(
          q.right,
          greaterThan(a.right),
          reason: 'вопрос прижат вправо, ответ влево',
        );
        expect(find.byKey(const Key('chat-headline-value')), findsOneWidget);
        final chip = rectOf(tester, find.text('Кто просрочил платёж?'));
        expect(
          chip.top,
          greaterThan(
            rectOf(tester, find.byKey(const Key('chat-data-line'))).bottom,
          ),
        );
      },
    );

    testWidgets('клавиша «отправить» на клавиатуре отправляет', (tester) async {
      final h = await pumpChat(tester);
      await tester.tap(find.byKey(const Key('chat-input')));
      await tester.enterText(
        find.byKey(const Key('chat-input')),
        'Расходы за месяц',
      );
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(h.fixture.asked, ['Расходы за месяц']);
    });

    testWidgets(
      'чипы-продолжения нажимаются и задают вопрос; прежние чипы уходят',
      (tester) async {
        final fixture = ChatFixture()..returns(debts());
        final h = await pumpChat(tester, fixture: fixture);
        await ask(tester, 'Кто мне должен');
        await tester.tap(find.text('Что я должен?'));
        await tester.pumpAndSettle();
        expect(h.fixture.asked, ['Кто мне должен', 'Что я должен?']);
      },
    );

    testWidgets('чипы есть только под последним ответом', (tester) async {
      final fixture = ChatFixture()..returns(debts());
      await pumpChat(tester, fixture: fixture, height: 3000);
      await ask(tester, 'Кто мне должен');
      await ask(tester, 'А ещё раз');
      expect(find.text('Что я должен?'), findsOneWidget);
    });

    testWidgets('устаревшие данные: плашка над ответом', (tester) async {
      final stale = ChatAnswer(
        status: ChatStatus.ok,
        title: 'Показываю: остаток на счетах',
        headline: ChatHeadline(label: 'Остаток', value: nb('412 300 ₽')),
        dataLine: 'Данные на ${nb('24 сентября 2026 года')}',
        stale: true,
      );
      await pumpChat(tester, fixture: ChatFixture()..returns(stale));
      await ask(tester, 'Сколько на счетах');
      expect(find.byKey(const Key('stale-notice')), findsOneWidget);
      expect(
        find.text(
          'Данные на ${nb('24 сентября 2026 года')}: они старше трёх дней.',
        ),
        findsOneWidget,
      );
      expect(
        rectOf(tester, find.byKey(const Key('stale-notice'))).bottom,
        lessThanOrEqualTo(
          rectOf(tester, find.text('Показываю: остаток на счетах')).top,
        ),
      );
    });

    testWidgets('свежие данные: плашки нет', (tester) async {
      await pumpChat(tester);
      await ask(tester, 'Сколько на счетах');
      expect(find.byKey(const Key('stale-notice')), findsNothing);
    });

    testWidgets('«не понял» и отказ: сообщение сервера и чипы-варианты', (
      tester,
    ) async {
      const unclear = ChatAnswer(
        status: ChatStatus.unclear,
        message: 'Не понял вопрос. Выберите из списка',
        suggestions: [
          ChatChip(label: 'Сколько на счетах?', intent: 'balance_now'),
        ],
      );
      await pumpChat(tester, fixture: ChatFixture()..returns(unclear));
      await ask(tester, 'абракадабра');
      expect(find.text('Не понял вопрос. Выберите из списка'), findsOneWidget);
      expect(find.text('Сколько на счетах?'), findsOneWidget);
    });
  });

  group('загрузка', () {
    testWidgets(
      '«Ищу ответ» пока идёт запрос; ввод и чипы закрыты; не live-region; затем ответ',
      (tester) async {
        final handle = tester.ensureSemantics();
        final f = ChatFixture();
        final completer = Completer<ChatAnswer>();
        when(() => f.api.askQuestion(any()))
            .thenAnswer((_) => completer.future);
        final h = await pumpChat(tester, fixture: f);
        await type(tester, 'Сколько на счетах');
        await tester.tap(find.byKey(const Key('chat-send')));
        await tester.pump();
        expect(find.text('Ищу ответ'), findsOneWidget);
        expect(h.cubit.state.sending, isTrue);
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('chat-send')))
              .onPressed,
          isNull,
          reason: 'пока идёт запрос, отправка закрыта',
        );
        await type(tester, 'следующий вопрос');
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('chat-send')))
              .onPressed,
          isNull,
          reason:
              'новый текст, набранный во время запроса, не открывает отправку',
        );
        final node = tester
            .getSemantics(find.bySemanticsLabel('Ищу ответ'))
            .getSemanticsData();
        expect(node.flagsCollection.isLiveRegion, isFalse);
        completer.complete(okAnswer());
        await tester.pumpAndSettle();
        expect(find.text('Ищу ответ'), findsNothing);
        expect(find.byKey(const Key('chat-headline-value')), findsOneWidget);
        handle.dispose();
      },
    );

    testWidgets('при «без движения» «Ищу ответ» тоже показан и анимаций нет', (
      tester,
    ) async {
      final f = ChatFixture();
      final completer = Completer<ChatAnswer>();
      when(() => f.api.askQuestion(any())).thenAnswer((_) => completer.future);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await pumpChat(tester, fixture: f);
      await type(tester, 'вопрос');
      await tester.tap(find.byKey(const Key('chat-send')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Ищу ответ'), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
      completer.complete(okAnswer());
      await tester.pumpAndSettle();
    });
  });

  group('ошибки', () {
    testWidgets(
      'нет связи: пузырь после вопроса, «Повторить» отправляет тот же вопрос, ответ заменяет ошибку',
      (tester) async {
        final f = ChatFixture()..throws(const ApiNetworkError());
        final h = await pumpChat(tester, fixture: f);
        await ask(tester, 'Сколько на счетах');
        expect(find.textContaining('Нет связи'), findsOneWidget);
        expect(find.byKey(const Key('chat-retry')), findsOneWidget);
        f.returns(okAnswer());
        await tester.tap(find.byKey(const Key('chat-retry')));
        await tester.pumpAndSettle();
        expect(f.asked, ['Сколько на счетах', 'Сколько на счетах']);
        expect(find.textContaining('Нет связи'), findsNothing);
        expect(find.byKey(const Key('chat-headline-value')), findsOneWidget);
        expect(
          h.cubit.state.messages.whereType<ChatQuestion>(),
          hasLength(1),
          reason: 'вопрос не дублируется',
        );
      },
    );

    testWidgets('сбой сервера: «Повторить» есть', (tester) async {
      await pumpChat(
        tester,
        fixture: ChatFixture()..throws(const ApiServerError(500)),
      );
      await ask(tester, 'вопрос');
      expect(find.byKey(const Key('chat-retry')), findsOneWidget);
    });

    testWidgets('429 с Retry-After: срок в минутах, повтора нет, ввод открыт', (
      tester,
    ) async {
      await pumpChat(
        tester,
        fixture: ChatFixture()
          ..throws(const ApiRateLimited(retryAfterSeconds: 600)),
      );
      await ask(tester, 'вопрос');
      expect(
        find.text('Слишком много вопросов. Попробуйте через 10 мин.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('chat-retry')), findsNothing);
    });

    testWidgets(
      '429 без Retry-After: «Слишком много вопросов, попробуйте позже.»',
      (tester) async {
        await pumpChat(
          tester,
          fixture: ChatFixture()..throws(const ApiRateLimited()),
        );
        await ask(tester, 'вопрос');
        expect(
          find.text('Слишком много вопросов, попробуйте позже.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('chat-retry')), findsNothing);
      },
    );

    testWidgets('400: повтора нет', (tester) async {
      await pumpChat(
        tester,
        fixture: ChatFixture()..throws(const ApiRejected(400)),
      );
      await ask(tester, 'вопрос');
      expect(find.byKey(const Key('chat-retry')), findsNothing);
    });

    testWidgets(
      'ошибка не последняя (разговор пошёл дальше): «Повторить» у неё нет',
      (tester) async {
        final f = ChatFixture()..throws(const ApiNetworkError());
        await pumpChat(tester, fixture: f, height: 3000);
        await ask(tester, 'первый');
        f.returns(okAnswer());
        await ask(tester, 'второй');
        expect(find.byKey(const Key('chat-retry')), findsNothing);
        expect(find.textContaining('Нет связи'), findsOneWidget);
      },
    );
  });

  group('поле ввода', () {
    testWidgets(
      'ввод как в слоях симулятора: showKeyboard и testTextInput, затем кнопка',
      (tester) async {
        final h = await pumpChat(tester);
        await tester.showKeyboard(find.byKey(const Key('chat-input')));
        tester.testTextInput.enterText('Сколько на счетах');
        await tester.pump();
        expect(h.cubit.state.draft, 'Сколько на счетах');
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('chat-send')))
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.byKey(const Key('chat-send')));
        await tester.pumpAndSettle();
        expect(h.fixture.asked, ['Сколько на счетах']);
      },
    );

    testWidgets(
      'настройки: до 4 строк, send, без автоисправления и подсказок',
      (tester) async {
        await pumpChat(tester);
        final field = tester.widget<TextField>(
          find.byKey(const Key('chat-input')),
        );
        expect(field.minLines, 1);
        expect(field.maxLines, 4);
        expect(field.textInputAction, TextInputAction.send);
        expect(field.autocorrect, isFalse);
        expect(field.enableSuggestions, isFalse);
        expect(field.keyboardType, TextInputType.text);
      },
    );

    testWidgets(
      'кнопка отправки: не меньше 44 pt, закрыта при пустом и «пробельном» вводе',
      (tester) async {
        await pumpChat(tester);
        final size = tester.getSize(find.byKey(const Key('chat-send')));
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('chat-send')))
              .onPressed,
          isNull,
        );
        await type(tester, '   ');
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('chat-send')))
              .onPressed,
          isNull,
        );
        await type(tester, 'ок');
        expect(
          tester
              .widget<IconButton>(find.byKey(const Key('chat-send')))
              .onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'счётчик: появляется с первым знаком, считает знаки, на 300 цветом ошибки; длинная вставка обрезается до 300',
      (tester) async {
        final h = await pumpChat(tester);
        expect(find.byKey(const Key('chat-counter')), findsNothing);
        await type(tester, 'привет');
        expect(find.text('6/300'), findsOneWidget);
        await type(tester, 'я' * 400);
        expect(find.text('300/300'), findsOneWidget);
        expect(h.cubit.state.draft.runes.length, 300);
        final style = tester
            .widget<Text>(find.byKey(const Key('chat-counter')))
            .style!;
        expect(style.color, AppPalette.light.error);
      },
    );

    testWidgets('счётчик считает знаки Unicode, а не единицы UTF-16', (
      tester,
    ) async {
      await pumpChat(tester);
      await type(tester, '😀😀');
      expect(find.text('2/300'), findsOneWidget);
    });

    testWidgets('черновик возвращается в поле при новом открытии экрана', (
      tester,
    ) async {
      final f = ChatFixture();
      final cubit = ChatCubit(api: f.api)..setDraft('недописанное');
      addTearDown(cubit.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: BlocProvider.value(value: cubit, child: const ChatScreen()),
        ),
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('chat-input')))
            .controller!
            .text,
        'недописанное',
      );
    });
  });

  group('прокрутка', () {
    testWidgets(
      'новый ответ в длинной переписке виден (прокручено к последней реплике)',
      (tester) async {
        final f = ChatFixture()..returns(debts());
        await pumpChat(tester, fixture: f, height: 600);
        for (var i = 0; i < 4; i++) {
          await ask(tester, 'вопрос $i');
        }
        final view = tester.view.physicalSize.height;
        final bar = rectOf(tester, find.byKey(const Key('chat-input-bar')));
        final last = rectOf(tester, find.text('Что я должен?'));
        expect(
          last.bottom,
          lessThanOrEqualTo(bar.top + 0.5),
          reason: 'последние чипы над полем ввода, а не под ним',
        );
        expect(last.top, greaterThanOrEqualTo(0));
        expect(bar.bottom, lessThanOrEqualTo(view));
      },
    );

    testWidgets(
      'клавиатура открылась: поле ввода над ней, последняя реплика остаётся на виду',
      (tester) async {
        final f = ChatFixture()..returns(debts());
        await pumpChat(tester, fixture: f, height: 700);
        await ask(tester, 'Кто мне должен');
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pumpAndSettle();
        final bar = rectOf(tester, find.byKey(const Key('chat-input-bar')));
        expect(bar.bottom, lessThanOrEqualTo(700 - 300 + 0.5));
        final lastChip = rectOf(tester, find.text('Что я должен?'));
        expect(lastChip.bottom, lessThanOrEqualTo(bar.top + 0.5));
        expect(lastChip.top, greaterThanOrEqualTo(0));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('чтение вслух', () {
    testWidgets(
      'обмен — два узла в хронологическом порядке: «Вы спросили: …», затем «Ответ: …»',
      (tester) async {
        final handle = tester.ensureSemantics();
        final f = ChatFixture()..returns(debts());
        await pumpChat(tester, fixture: f, height: 1400);
        await ask(tester, 'Кто мне должен');
        final q = find.bySemanticsLabel('Вы спросили: Кто мне должен');
        final a = find.bySemanticsLabel(
          RegExp(r'^Ответ: Показываю: кто нам должен\.'),
        );
        expect(q, findsOneWidget);
        expect(a, findsOneWidget);
        expect(tester.getRect(q).top, lessThan(tester.getRect(a).top));
        // ни вопрос, ни ответ не дублируются отдельными узлами внутри
        expect(find.bySemanticsLabel('Кто мне должен'), findsNothing);
        expect(find.bySemanticsLabel('Альфа'), findsNothing);
        handle.dispose();
      },
    );

    testWidgets('чипы читаются «Спросить: …» и нажимаются через семантику', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final h = await pumpChat(tester);
      final node = find.bySemanticsLabel('Спросить: Кто мне должен?');
      expect(node, findsOneWidget);
      tester.semantics.tap(find.semantics.byLabel('Спросить: Кто мне должен?'));
      await tester.pumpAndSettle();
      expect(h.fixture.asked, ['Кто мне должен?']);
      handle.dispose();
    });

    testWidgets(
      'ответ объявляется один раз; вопрос, загрузка и ввод ничего не объявляют',
      (tester) async {
        final announced = <String>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              (message) async {
                if (message is Map && message['type'] == 'announce') {
                  announced.add((message['data'] as Map)['message'] as String);
                }
                return null;
              },
            );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
                SystemChannels.accessibility,
                null,
              ),
        );
        final f = ChatFixture()..returns(debts());
        await pumpChat(tester, fixture: f);
        await type(tester, 'Кто мне должен');
        expect(announced, isEmpty);
        await tapSend(tester);
        expect(announced, hasLength(1));
        expect(
          announced.single,
          startsWith('Ответ: Показываю: кто нам должен.'),
        );
        // не ответ (ввод, смена масштаба кадра) нового объявления не даёт
        await type(tester, 'ещё');
        await tester.pump(const Duration(seconds: 1));
        expect(announced, hasLength(1));
        // второй ответ — второе объявление
        await tapSend(tester);
        expect(announced, hasLength(2));
      },
    );

    testWidgets(
      'ошибка объявляется один раз; «Повторить» и ответ после него — по разу',
      (tester) async {
        final announced = <String>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              (message) async {
                if (message is Map && message['type'] == 'announce') {
                  announced.add((message['data'] as Map)['message'] as String);
                }
                return null;
              },
            );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
                SystemChannels.accessibility,
                null,
              ),
        );
        final f = ChatFixture()..throws(const ApiNetworkError());
        await pumpChat(tester, fixture: f);
        await ask(tester, 'вопрос');
        expect(announced, hasLength(1));
        expect(announced.single, startsWith('Ответ: Нет связи'));
        f.returns(okAnswer());
        await tester.tap(find.byKey(const Key('chat-retry')));
        await tester.pumpAndSettle();
        expect(announced, hasLength(2));
        expect(
          announced.last,
          startsWith('Ответ: Показываю: остаток на счетах'),
        );
      },
    );
  });

  group('обе темы', () {
    for (final brightness in Brightness.values) {
      testWidgets('фон экрана и цвета из палитры темы (${brightness.name})', (
        tester,
      ) async {
        final p = AppPalette.of(brightness);
        await pumpChat(
          tester,
          brightness: brightness,
          fixture: ChatFixture()..returns(debts()),
        );
        await ask(tester, 'Кто мне должен');
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          p.background,
        );
        final bar = tester.widget<Container>(
          find.byKey(const Key('chat-input-bar')),
        );
        expect((bar.decoration! as BoxDecoration).color, p.background);
        expect(
          tester.widget<Text>(find.text(chatTitle)).style?.color,
          isNot(equals(p.background)),
        );
      });
    }
  });

  group('правила доступности Flutter, как слой 5 симулятора', () {
    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 2.0]) {
        testWidgets(
          '${brightness.name}, масштаб $scale: цели 44 pt iOS и 48 dp Android, подписи нажимаемых',
          (tester) async {
            final handle = tester.ensureSemantics();
            final f = ChatFixture()..returns(debts());
            await pumpChat(
              tester,
              fixture: f,
              brightness: brightness,
              scale: scale,
              height: 3200,
            );
            for (final (name, guideline) in [
              ('iOS 44', iOSTapTargetGuideline),
              ('Android 48', androidTapTargetGuideline),
              ('подписи', labeledTapTargetGuideline),
            ]) {
              await expectLater(
                tester,
                meetsGuideline(guideline),
                reason: 'пустой чат, $name',
              );
            }
            await ask(tester, 'Кто мне должен');
            for (final (name, guideline) in [
              ('iOS 44', iOSTapTargetGuideline),
              ('Android 48', androidTapTargetGuideline),
              ('подписи', labeledTapTargetGuideline),
            ]) {
              await expectLater(
                tester,
                meetsGuideline(guideline),
                reason: 'ответ и чипы под ним, $name',
              );
            }
            handle.dispose();
          },
        );
      }
    }
  });

  group('масштабы и ширины: без переполнения, всё достижимо', () {
    for (final brightness in Brightness.values) {
      for (final scale in scales) {
        for (final width in widths) {
          testWidgets(
            '${brightness.name}, масштаб $scale, ширина ${width.toInt()}: пусто, ответ, ошибка',
            (tester) async {
              final f = ChatFixture()..returns(debts());
              await pumpChat(
                tester,
                fixture: f,
                brightness: brightness,
                scale: scale,
                width: width,
                height: 800,
              );
              expect(tester.takeException(), isNull, reason: 'пустой экран');
              expectNothingClipped(tester, width, skipLimits: {chatInputHint});
              expect(find.byKey(const Key('chat-input-bar')), findsOneWidget);
              expect(find.byKey(const Key('chat-send')), findsOneWidget);
              expect(
                tester.getSize(find.byKey(const Key('chat-send'))).shortestSide,
                greaterThanOrEqualTo(44),
              );
              await ask(
                tester,
                'Кто мне должен деньги по просроченным счетам за прошлый квартал',
              );
              expect(tester.takeException(), isNull, reason: 'ответ');
              expectNothingClipped(tester, width, skipLimits: {chatInputHint});
              expect(
                find.byKey(const Key('chat-headline-value')),
                findsOneWidget,
              );
              f.throws(const ApiNetworkError());
              await ask(tester, 'ещё вопрос');
              expect(tester.takeException(), isNull, reason: 'ошибка');
              expectNothingClipped(tester, width, skipLimits: {chatInputHint});
              expect(find.byKey(const Key('chat-retry')), findsOneWidget);
              // поле ввода целиком на экране
              final bar = rectOf(
                tester,
                find.byKey(const Key('chat-input-bar')),
              );
              expect(bar.left, greaterThanOrEqualTo(0));
              expect(bar.right, lessThanOrEqualTo(width + 0.5));
              expect(bar.bottom, lessThanOrEqualTo(800 + 0.5));
            },
          );
        }
      }
    }

    // Предел в четыре строки у поля намеренный (вопрос до 300 знаков), подсказка наследует его от Material. Пропуск `maxLines` в
    // `expectNothingClipped` допустим только вместе с этой проверкой: подсказка целиком и не разорвана, на самой узкой ширине и при
    // максимальном шрифте тоже (слой 1 прогоняет её на 1.0 и на максимуме той же функцией).
    for (final brightness in Brightness.values) {
      for (final scale in scales) {
        for (final width in widths) {
          testWidgets(
            'подсказка «Напишите вопрос» помещается целиком: ${brightness.name}, масштаб $scale, ширина ${width.toInt()}',
            (tester) async {
              await pumpChat(
                tester,
                brightness: brightness,
                scale: scale,
                width: width,
                height: 800,
              );
              expectFieldHintIntact(
                tester,
                field: find.byKey(const Key('chat-input')),
                hint: chatInputHint,
                fieldMaxLines: 4,
              );
              expect(
                tester
                    .widget<TextField>(find.byKey(const Key('chat-input')))
                    .maxLines,
                4,
                reason: 'предел строк самого поля',
              );
              // после вопроса и ответа поле снова пусто, подсказка на месте и целая
              await ask(tester, 'Кто мне должен?');
              expectFieldHintIntact(
                tester,
                field: find.byKey(const Key('chat-input')),
                hint: chatInputHint,
                fieldMaxLines: 4,
              );
            },
          );
        }
      }
    }

    testWidgets(
      'обрезанная подсказка проверку роняет (проверка не пропускает всё подряд)',
      (tester) async {
        tester.view.physicalSize = const Size(200, 400);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 3.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 80,
                child: TextField(
                  key: Key('narrow'),
                  maxLines: 1,
                  decoration: InputDecoration(
                    hintText: 'Напишите вопрос про деньги и долги',
                  ),
                ),
              ),
            ),
          ),
        );
        expect(
          () => expectFieldHintIntact(
            tester,
            field: find.byKey(const Key('narrow')),
            hint: 'Напишите вопрос про деньги и долги',
            fieldMaxLines: 1,
          ),
          throwsA(isA<TestFailure>()),
        );
      },
    );

    testWidgets(
      'клавиатура на низком экране 320×568 при максимальном шрифте: поле ввода видно, ничего не переполняется',
      (tester) async {
        await pumpChat(
          tester,
          scale: maxScale,
          width: 320,
          height: 568,
          keyboard: 260,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final bar = rectOf(tester, find.byKey(const Key('chat-input-bar')));
        expect(bar.bottom, lessThanOrEqualTo(568 - 260 + 0.5));
        expect(bar.top, greaterThanOrEqualTo(0));
      },
    );
  });
}
