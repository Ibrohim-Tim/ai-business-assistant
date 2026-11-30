import 'package:app/app/shell.dart' show navTabSemanticsId;
import 'package:app/app/theme.dart';
import 'package:app/features/chat/domain/chat_chips.dart' show chatChipGroups;
import 'package:app/features/chat/ui/chat_screen.dart'
    show chatGroupSemanticsId;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsData;
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/chat_group_contrast.dart';
import '../../integration_test/support/nav_contrast.dart';
import '../features/chat/ui/chat_edge_test.dart' show pumpChatTab;
import '../support/roboto.dart';
import '../support/wcag.dart';

// Расчёт контраста заголовков групп чипов пустого чата (integration_test/support/chat_group_contrast.dart) и узкое исключение
// этих заголовков из пиксельной проверки слоя 5. Почему расчёт: окно пиксельной проверки Flutter — вся строка заголовка, и на
// устройстве она приняла сглаженный пиксель за текст («Сроки» 1.16 при настоящих 5.65:1); доказательство в
// test/features/chat/ui/chat_edge_test.dart. Здесь: настоящий экран проходит на всех масштабах, а расчёт ловит поломки.

const _good = Color(0xFF596270);
const _bad = Color(0xFF9AA0A8); // на белом 2,64:1

/// Мини-лента с заголовками как у экрана чата (ключ ленты, ключ `chat-group-…`, Scaffold с фоном); отклонения задают поломки.
Future<void> _pumpMini(
  WidgetTester tester, {
  List<String> titles = const ['Деньги'],
  bool identifier = true,
  Color? color = _good,
  Color? background = Colors.white,
  bool extraNode = false,
  double gap = 0,
  Widget? cover,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: background,
        body: Stack(
          children: [
            ListView(
              key: const Key('chat-screen'),
              children: [
                for (final t in titles)
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + gap),
                    child: Semantics(
                      header: true,
                      identifier: identifier ? chatGroupSemanticsId : null,
                      child: Text(
                        t,
                        key: ValueKey('chat-group-$t'),
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          fontSize: 13,
                          color: color,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (extraNode)
              Positioned(
                right: 0,
                bottom: 0,
                child: Semantics(
                  identifier: chatGroupSemanticsId,
                  label: 'лишний',
                  child: const SizedBox(width: 20, height: 20),
                ),
              ),
            ?cover,
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

SemanticsData _data(WidgetTester tester, Finder f) =>
    tester.getSemantics(f).getSemanticsData();

void main() {
  setUpAll(loadRoboto);

  group('настоящий экран чата', () {
    for (final brightness in Brightness.values) {
      for (final scale in const [1.0, 2.0, 3.1176]) {
        testWidgets(
          '${brightness.name}, масштаб $scale: узлов столько же, сколько построено заголовков, контраст не меньше 4.5',
          (tester) async {
            final handle = tester.ensureSemantics();
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            await pumpChatTab(tester, brightness);
            final r = checkChatGroupContrast(
              tester,
              atLeast: scale == 1.0 ? chatChipGroups.length : 0,
            );
            expect(r.problems, isEmpty);
            expect(r.ok, isTrue);
            for (final ratio in r.ratios.values) {
              expect(ratio, greaterThanOrEqualTo(chatGroupMinContrast));
            }
            if (scale == 1.0) {
              expect(r.titles, chatChipGroups.length);
              expect(
                RegExp(
                  r'^заголовки групп чата: 4, контраст \d+\.\d\d:1 расчётом$',
                ).hasMatch(r.summary),
                isTrue,
                reason: r.summary,
              );
            }
            handle.dispose();
          },
        );
      }
    }
  });

  group('расчёт ловит поломки', () {
    testWidgets('исправная мини-лента проходит', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpMini(tester, titles: const ['Деньги', 'Долги']);
      final r = checkChatGroupContrast(tester, atLeast: 2);
      expect(r.problems, isEmpty);
      expect(r.titles, 2);
      expect(
        r.ratios['Деньги'],
        closeTo(wcagContrast(_good, Colors.white), 0.001),
      );
      handle.dispose();
    });

    testWidgets('слабый контраст: расчёт роняет, пиксельная проверка '
        'слоя без идентификатора тоже, с идентификатором пропускает', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      // с идентификатором пиксельная проверка слоя заголовок не смотрит, поэтому защита от слабого цвета — только расчёт
      await _pumpMini(tester, color: _bad);
      final r = checkChatGroupContrast(tester);
      expect(r.ok, isFalse);
      expect(r.problems.single, contains('контраст 2.6'));
      await expectLater(tester, meetsGuideline(textContrastExceptNavTabs));
      // без идентификатора тот же слабый цвет ловит пиксельная проверка слоя
      await _pumpMini(tester, color: _bad, identifier: false);
      await expectLater(
        tester,
        doesNotMeetGuideline(textContrastExceptNavTabs),
      );
      handle.dispose();
    });

    testWidgets('заголовок без узла с идентификатором и лишний видимый узел', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpMini(tester, identifier: false);
      var r = checkChatGroupContrast(tester);
      expect(r.problems.single, contains('видимых узлов с идентификатором 0'));
      await _pumpMini(tester, extraNode: true);
      r = checkChatGroupContrast(tester);
      expect(
        r.problems.single,
        contains('видимый узел с идентификатором «лишний»'),
      );
      handle.dispose();
    });

    testWidgets(
      'лента длиннее экрана: заголовок за краем (в запасе кэша) построен, его узел скрыт, расчёт этого не считает ошибкой',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpMini(
          tester,
          titles: const ['Деньги', 'Долги', 'Расходы и прибыль', 'Сроки'],
          gap: 350,
        );
        bool isTitle(Widget w) => w is Text && w.key is ValueKey<String>;
        final onstage = find.byWidgetPredicate(isTitle).evaluate().length;
        final all = find
            .byWidgetPredicate(isTitle, skipOffstage: false)
            .evaluate()
            .length;
        // искатель по умолчанию не видит построенные в запасе кэша заголовки, а узлы семантики у них есть (скрытые)
        expect(onstage, 2);
        expect(all, 3, reason: 'третий построен за краем ленты, в запасе кэша');
        final r = checkChatGroupContrast(tester);
        expect(r.problems, isEmpty);
        expect(r.titles, all);
        handle.dispose();
      },
    );

    testWidgets(
      'мало заголовков, незнакомое название, цвет не задан, фон прозрачный',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpMini(tester);
        expect(
          checkChatGroupContrast(tester, atLeast: 2).problems,
          contains('построено заголовков 1, нужно не меньше 2'),
        );
        await _pumpMini(tester, titles: const ['Чужое']);
        expect(
          checkChatGroupContrast(tester).problems.single,
          contains('не из списка групп чипов'),
        );
        await _pumpMini(tester, color: null);
        expect(
          checkChatGroupContrast(tester).problems.single,
          contains('цвет не задан явно'),
        );
        await _pumpMini(tester, background: const Color(0x80FFFFFF));
        expect(
          checkChatGroupContrast(tester).problems,
          contains('фон экрана не задан непрозрачным цветом'),
        );
        handle.dispose();
      },
    );

    testWidgets(
      'видимый заголовок, перекрытый другим виджетом, роняет расчёт',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpMini(
          tester,
          cover: const Positioned.fill(child: ColoredBox(color: Colors.white)),
        );
        final r = checkChatGroupContrast(tester);
        expect(r.problems.single, contains('перекрыт'));
        handle.dispose();
      },
    );
  });

  group('исключение из пиксельной проверки узкое', () {
    testWidgets('пропускаются узлы только с идентификатором заголовка группы', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpMini(tester);
      const guideline = PixelContrastExceptNavTabs();
      final title = find.text('Деньги');
      expect(_data(tester, title).identifier, chatGroupSemanticsId);
      expect(guideline.shouldSkipNode(_data(tester, title)), isTrue);
      // другой идентификатор и пустой не пропускаются
      await _pumpMini(tester, identifier: false);
      expect(
        guideline.shouldSkipNode(_data(tester, find.text('Деньги'))),
        isFalse,
      );
      handle.dispose();
    });

    test('идентификатор заголовка не совпадает с другими исключениями', () {
      expect(chatGroupSemanticsId, 'chat-group-title');
      expect(chatGroupSemanticsId, isNot(navTabSemanticsId));
    });
  });

  test('палитры: текст заголовка к фону не ниже порога', () {
    for (final p in [AppPalette.light, AppPalette.dark]) {
      expect(
        wcagContrast(p.textSecondary, p.background),
        greaterThanOrEqualTo(chatGroupMinContrast),
      );
    }
  });
}
