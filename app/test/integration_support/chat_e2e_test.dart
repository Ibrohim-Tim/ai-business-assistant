import 'dart:io';

import 'package:app/features/chat/domain/chat_chips.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/chat_e2e.dart';
import '../app/shell_test.dart' show openTab, pumpShell;
import '../support/chat_fixture.dart';
import '../support/roboto.dart';

// Помощники слоёв симулятора для чата и охрана бюджета вопросов: сам прогон на симуляторе не запускается, поэтому здесь проверяется то,
// что проверяется без него: числа и форматы эталона, и что тексты слоёв задают ровно столько вопросов, сколько записано в run_all.sh.

String read(String path) => File(path).readAsStringSync();

String code(String text) => text
    .split('\n')
    .map(
      (l) => l.trimLeft().startsWith('//')
          ? ''
          : l.replaceFirst(RegExp(r'\s//.*$'), ''),
    )
    .join('\n');

int calls(String text) =>
    RegExp(r'e\.(chatTapChip|chatAsk)\(').allMatches(text).length;

int runAllNumber(String name) {
  final m = RegExp(
    '^$name=(\\S+)',
    multiLine: true,
  ).firstMatch(read('integration_test/run_all.sh'))!;
  final value = m.group(1)!;
  return value.startsWith(r'$')
      ? runAllNumber(value.substring(1))
      : int.parse(value);
}

String between(String text, String from, String to) {
  final i = text.indexOf(from);
  expect(i, isNonNegative, reason: 'нет «$from»');
  final j = text.indexOf(to, i + from.length);
  expect(j, isNonNegative, reason: 'нет «$to» после «$from»');
  return text.substring(i, j);
}

void main() {
  group('chatRubles: сумма как на сервере (format.Rubles)', () {
    final nbsp = String.fromCharCode(0x00A0);
    final ruble = String.fromCharCode(0x20BD);
    final minus = String.fromCharCode(0x2212);
    test('рубли с округлением половин от нуля и разрядами', () {
      expect(chatRubles(0), '0$nbsp$ruble');
      expect(chatRubles(49), '0$nbsp$ruble');
      expect(chatRubles(50), '1$nbsp$ruble');
      expect(chatRubles(99), '1$nbsp$ruble');
      expect(chatRubles(100), '1$nbsp$ruble');
      expect(chatRubles(15000000), '150${nbsp}000$nbsp$ruble');
      expect(chatRubles(123456789), '1${nbsp}234${nbsp}568$nbsp$ruble');
      expect(chatRubles(100000000), '1${nbsp}000${nbsp}000$nbsp$ruble');
    });
    test('минус настоящий, у нуля знака нет', () {
      expect(chatRubles(-125000), '$minus${'1'}${nbsp}250$nbsp$ruble');
      expect(chatRubles(-50), '$minus${'1'}$nbsp$ruble');
      expect(chatRubles(-49), '0$nbsp$ruble');
    });
    test('пробелы неразрывные, обычных нет', () {
      expect(chatRubles(123456789).contains(' '), isFalse);
      expect(chatRubles(-123456789).contains('-'), isFalse);
    });
  });

  group('ChatReference из блока charts', () {
    Map<String, dynamic> charts({int total = 9000}) => {
      'as_of': '2026-09-29',
      'balance': [
        {'key': '2026-08', 'value_kopecks': 111},
        {'key': '2026-09', 'value_kopecks': 41230000},
      ],
      'receivables': {
        'total': total,
        'debtors': {
          'current': {'total': 4000},
          'overdue_1_30': {'total': 3500},
          'overdue_60_plus': {'total': 1500},
        },
      },
    };

    test(
      'остаток — последняя точка, долг — сумма итогов корзин, дата снимка',
      () {
        final ref = ChatReference.fromCharts(charts());
        expect(ref.balanceKopecks, 41230000);
        expect(ref.receivablesKopecks, 9000);
        expect(ref.asOf.toString(), contains('2026'));
        expect(
          ref.stale,
          isTrue,
          reason: 'снимок за прошлый год давно старше трёх суток',
        );
      },
    );

    test('итоги корзин не сходятся с общим итогом: эталон отвергается', () {
      expect(
        () => ChatReference.fromCharts(charts(total: 9001)),
        throwsStateError,
      );
    });
  });

  group(
    'бюджет вопросов: тексты слоёв задают ровно записанное в run_all.sh',
    () {
      test('слой 1: заход при 1.0 — два вопроса, при 2.0 — один, при максимуме — два', () {
        final flow = code(read('integration_test/app_flow_test.dart'));
        final block = between(
          flow,
          "await openTab('ИИ');",
          "await openTab('Обзор');",
        );
        final first = between(block, 'if (!chatAsked) {', '} else {');
        final second = block.substring(block.indexOf('} else {'));
        expect(calls(first), 2);
        expect(calls(second), 1);
        // прогон A (масштабы 1.0 и 2.0): первый и второй заходы; прогон B (максимум): только первый
        expect(
          flow,
          contains("[(1.0, 'a1.0'), (2.0, 'b2.0')]"),
          reason: 'прогон A: два захода',
        );
        expect(
          flow,
          contains("[(null, 'cmax')]"),
          reason: 'прогон B: один заход',
        );
        expect(
          calls(first) + calls(second) + calls(first),
          runAllNumber('LAYER1_CHAT'),
        );
      });

      test('слой 2: E13 три, E14 один, E15 один, E16 два', () {
        final errors = code(read('integration_test/errors_test.dart'));
        int of(String id, String next) {
          final body = between(errors, "'$id ", next);
          return calls(body) +
              RegExp(r'tester\.tap\(e\.chatRetry\)').allMatches(body).length;
        }

        final e13 = of('E13', "'E14 ");
        final e14 = of('E14', "'E15 ");
        final e15 = of('E15', "'E16 ");
        final e16 = errors.substring(errors.indexOf("'E16 "));
        expect([e13, e14, e15, calls(e16)], [3, 1, 1, 2]);
        expect(e13 + e14 + e15 + calls(e16), runAllNumber('CHAT_Q_L2'));
      });

      test('слой 3: N7 один вопрос', () {
        final native = code(read('integration_test/native_test.dart'));
        final n7 = native.substring(native.indexOf("'N7 "));
        expect(calls(n7), runAllNumber('CHAT_Q_L3'));
      });

      test('слой 5: два места вопроса на масштабах 1.0 и 2.0, два прохода — четыре вопроса', () {
        final a11y = code(read('integration_test/a11y_test.dart'));
        final block = between(
          a11y,
          "await e.pumpUntil(find.byKey(const Key('chat-screen')));",
          "await tester.tap(find.byKey(const Key('nav-Сроки')))",
        );
        expect(
          calls(block),
          2,
          reason: 'чип при 1.0 и набор при 2.0: на масштаб один вопрос',
        );
        expect(a11y, contains('for (final scale in [1.0, 2.0]) {'));
        const passes = 2; // светлая и тёмная тема: run_simple_layer 5 дважды
        expect(
          read('integration_test/run_all.sh'),
          contains(
            'run_simple_layer 5 "доступность (области нажатия, подписи, контраст)" a11y_dark a11y_test.dart dark',
          ),
        );
        expect(1 * 2 * passes, runAllNumber('CHAT_Q_L5'));
      });

      test('сумма слоёв с запасом, слой 4 вопросов не задаёт', () {
        final total =
            runAllNumber('CHAT_Q_L1') +
            runAllNumber('CHAT_Q_L2') +
            runAllNumber('CHAT_Q_L3') +
            runAllNumber('CHAT_Q_L5');
        expect(total, lessThanOrEqualTo(runAllNumber('CHAT_BUDGET_MAX')));
        expect(
          runAllNumber('CHAT_BUDGET_MAX'),
          lessThan(runAllNumber('CHAT_BUDGET_LIMIT')),
        );
      });
    },
  );

  group('заголовки групп пустого чата: поиск по ключам с прокруткой (слой 1)', () {
    setUpAll(loadRoboto);

    for (final scale in [1.0, 2.0, 3.1176]) {
      testWidgets(
        'масштаб $scale: каждый заголовок находится в ленте, виден и прокрутка возвращается к началу',
        (tester) async {
          await pumpShell(
            tester,
            size: const Size(402, 874),
            textScale: scale,
            chat: ChatFixture(),
          );
          await openTab(tester, 'ИИ');
          await tester.pumpAndSettle();
          final viewport = tester.getRect(chatListScrollable());
          for (final group in chatChipGroups) {
            final title = find.byKey(ValueKey('chat-group-${group.title}'));
            await revealInChatList(
              tester,
              title,
              name: group.title,
              pump: tester.pump,
            );
            await tester.pumpAndSettle();
            expect(title, findsOneWidget, reason: group.title);
            expect(tester.widget<Text>(title).data, group.title);
            final rect = tester.getRect(title);
            expect(
              rect.top >= viewport.top - 0.5 &&
                  rect.bottom <= viewport.bottom + 0.5,
              isTrue,
              reason:
                  'заголовок «${group.title}» в видимой части ленты: $rect в $viewport',
            );
          }
          await scrollChatListToTop(tester, pump: tester.pump);
          await tester.pumpAndSettle();
          expect(
            tester.state<ScrollableState>(chatListScrollable()).position.pixels,
            0,
          );
        },
      );
    }

    testWidgets(
      'почему по тексту искать нельзя: «Сроки» дважды на 1.0, а на крупном шрифте последняя группа ещё не построена',
      (tester) async {
        await pumpShell(
          tester,
          size: const Size(402, 874),
          chat: ChatFixture(),
        );
        await openTab(tester, 'ИИ');
        await tester.pumpAndSettle();
        expect(
          find.text('Сроки'),
          findsNWidgets(2),
          reason: 'заголовок группы и подпись вкладки',
        );
        expect(find.byKey(const ValueKey('chat-group-Сроки')), findsOneWidget);
        await pumpShell(
          tester,
          size: const Size(402, 874),
          textScale: 3.1176,
          chat: ChatFixture(),
        );
        await openTab(tester, 'ИИ');
        await tester.pumpAndSettle();
        final last = find.byKey(const ValueKey('chat-group-Сроки'));
        expect(
          last,
          findsNothing,
          reason: 'лента ленивая: последняя группа за краем не построена',
        );
        expect(
          find.text('Сроки'),
          findsOneWidget,
          reason: 'остаётся только подпись вкладки',
        );
        await revealInChatList(tester, last, name: 'Сроки', pump: tester.pump);
        expect(last, findsOneWidget);
      },
    );
  });

  group('ввод в поле чата', () {
    test('голого tester.enterText нет; один testTextInput.enterText, внутри chatAsk, со сверкой длины и тремя попытками', () {
      final support = code(read('integration_test/support/chat_e2e.dart'));
      expect(RegExp(r'tester\.enterText\(').hasMatch(support), isFalse);
      expect(
        RegExp(r'testTextInput\.enterText\(').allMatches(support).length,
        1,
      );
      final ask = between(
        support,
        'Future<int> chatAsk(',
        'Future<int> chatTapChip(',
      );
      expect(ask, contains('testTextInput.enterText('));
      expect(
        ask,
        contains('await tester.tap(chatInput);'),
        reason: 'сначала нажатие на поле, как у typeCode',
      );
      expect(ask, contains('attempt <= 3'));
      expect(ask, contains('WARN ввод в чате'));
      expect(
        ask,
        contains('question.runes.length'),
        reason: 'длина сверяется со знаками вопроса',
      );
    });
  });

  group('слои для чата присутствуют', () {
    test('снимки эталонов и пустой чат после повторного входа в слое 1', () {
      final flow = code(read('integration_test/app_flow_test.dart'));
      expect(flow, contains(r"shot('16_chat_empty_$label')"));
      expect(flow, contains(r"shot('17_chat_answer_$label')"));
      expect(flow, contains('ChatReference.fromCharts(charts)'));
      expect(flow, contains("where: 'чат после выхода и повторного входа'"));
      expect(flow, isNot(contains("Key('chat-stub')")));
    });

    test('слой 2 проверяет 401, 403, 429 и обрыв связи в чате', () {
      final errors = code(read('integration_test/errors_test.dart'));
      for (final marker in [
        "'E13 чат",
        "'E14 чат",
        "'E15 чат",
        "'E16 чат",
        "host.call('exhaust_chat_quota'",
        "lastStatus('chat')",
        'AuthNotice.sessionExpired',
        'expiredTitle',
      ]) {
        expect(errors, contains(marker), reason: marker);
      }
    });

    test('слой 1: на экране чата общая проверка обрезки идёт только через expectChatNotClipped (подсказка поля проверяется отдельно)', () {
      final lines = code(read('integration_test/app_flow_test.dart'))
          .split('\n');
      var shots = 0;
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].contains("shot('16_chat_empty_") ||
            lines[i].contains("shot('17_chat_answer_")) {
          shots++;
          expect(
            lines[i - 1],
            contains('e.expectChatNotClipped(width)'),
            reason: 'перед снимком чата: ${lines[i]}',
          );
        }
      }
      expect(shots, 3);
      final helper = code(read('integration_test/support/chat_e2e.dart'));
      // пропуск предела строк только у подсказки и только вместе с проверкой, что подсказка цела
      expect(helper, contains('skipLimits: {chatInputHint}'));
      expect(
        RegExp(
          r'if \(field\.controller\?\.text\.isEmpty \?\? true\) \{\s*expectFieldHintIntact\(',
        ).hasMatch(helper),
        isTrue,
        reason: 'подсказка проверяется у пустого поля',
      );
      expect(helper, contains('fieldMaxLines: 4'));
      // и ни одного другого пропуска предела в слоях
      for (final f in [
        'app_flow_test.dart',
        'errors_test.dart',
        'native_test.dart',
        'a11y_test.dart',
      ]) {
        expect(
          code(read('integration_test/$f')),
          isNot(contains('skipLimits')),
          reason: f,
        );
      }
    });

    test('слой 5: порядок чтения, цели касания, пять вкладок', () {
      final a11y = code(read('integration_test/a11y_test.dart'));
      expect(a11y, contains('expectChatReadingOrder('));
      expect(a11y, contains('expectChatTargets('));
      // заголовки групп пустого чата: расчёт по цветам вместо пикселей, исключение только вместе с расчётом
      expect(a11y, contains('checkChatGroupContrast(tester'));
      final contrast = code(read('integration_test/support/nav_contrast.dart'));
      expect(contrast, contains('data.identifier == chatGroupSemanticsId'));
      expect(
        RegExp(r"'ИИ',\s*\]\);").allMatches(a11y).length,
        greaterThanOrEqualTo(4),
      );
    });
  });
}
