import 'package:app/features/charts/ui/chart_widgets.dart' show ChartSemantics;
import 'package:app/app/shell.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/nav_contrast.dart';
import '../app/shell_test.dart' show openTab, pumpShell;
import '../support/roboto.dart';
import '../support/wcag.dart';

// Контраст подписей вкладок панели расчётом (integration_test/support/nav_contrast.dart) и узкое исключение подписей из
// пиксельной проверки слоя 5. Почему расчёт: на устройстве пиксельная проверка принимает за «тёмный» цвет сглаженный
// пиксель тонкого слова «Ещё» и выдаёт 1,43:1 при настоящем 6,17:1 (журнал слоя 5).

const _iphone = FakeViewPadding(top: 62 * 3, bottom: 34 * 3);
const _bad = Color(0xFF9AA0A8); // на белом 2,64:1

Text _badText(String t) => Text(
  t,
  style: const TextStyle(fontFamily: 'Roboto', fontSize: 14, color: _bad),
);

/// Плохой по контрасту текст, устроенный в семантике как вкладка панели (контейнер с подписью и идентификатором).
Widget _asTab(String label) => Semantics(
  container: true,
  identifier: navTabSemanticsId,
  label: label,
  excludeSemantics: true,
  child: _badText(label),
);

/// Панель из [destinations] под белым телом с [body] внизу слева.
Future<void> _pumpBar(
  WidgetTester tester, {
  List<NavDestination> destinations = appDestinations,
  Widget? body,
  int current = 0,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Align(
          alignment: Alignment.bottomLeft,
          child: body ?? const SizedBox.shrink(),
        ),
        bottomNavigationBar: AppNavBar(
          destinations: destinations,
          currentIndex: current,
          onSelect: (_) {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadRoboto);

  group('функция контраста WCAG', () {
    test('известные значения', () {
      expect(wcagContrast(Colors.black, Colors.white), closeTo(21, 0.001));
      expect(wcagContrast(Colors.white, Colors.white), closeTo(1, 0.001));
      // #777777 на белом: 4,48 (общеизвестный предел «почти 4,5»)
      expect(
        wcagContrast(const Color(0xFF777777), Colors.white),
        closeTo(4.48, 0.01),
      );
      expect(
        wcagContrast(Colors.white, const Color(0xFF777777)),
        closeTo(4.48, 0.01),
      );
      // цвета подписей вкладок на белом (числа из журнала слоя 5 и расчёта)
      expect(
        wcagContrast(AppColors.textSecondary, AppColors.card),
        closeTo(6.17, 0.01),
      );
      expect(
        wcagContrast(AppColors.accent, AppColors.card),
        closeTo(7.38, 0.01),
      );
    });
  });

  group('расчёт по подписям вкладок настоящей панели', () {
    test('порог для мелкого текста подписи — 4,5:1 (WCAG)', () {
      expect(navLabelMinContrast, 4.5);
    });

    for (final scale in const [1.0, 2.0]) {
      for (final selected in const ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё']) {
        testWidgets(
          'масштаб $scale, выбрана «$selected»: пять подписей, у выбранной и у «ИИ» акцент, у остальных второстепенный цвет',
          (tester) async {
            final handle = tester.ensureSemantics();
            await pumpShell(
              tester,
              textScale: scale,
              devicePixelRatio: 3,
              insets: _iphone,
            );
            if (selected != 'Обзор') await openTab(tester, selected);
            final r = checkNavLabelContrast(tester);
            expect(r.problems, isEmpty);
            expect(r.ok, isTrue);
            expect(r.tabs, 5);
            expect(r.ratios.keys.toList(), [
              'Обзор',
              'Графики',
              'ИИ',
              'Сроки',
              'Ещё',
            ]);
            for (final label in r.ratios.keys) {
              // центральная вкладка выделена всегда: её подпись акцентным цветом и без выбора
              final color = label == selected || label == 'ИИ'
                  ? AppColors.accent
                  : AppColors.textSecondary;
              expect(
                r.ratios[label],
                closeTo(wcagContrast(color, AppColors.card), 0.001),
                reason: label,
              );
              expect(r.ratios[label], greaterThanOrEqualTo(4.5), reason: label);
            }
            expect(r.minRatio, closeTo(6.17, 0.01));
            expect(
              RegExp(r'^подписи вкладок: 5, контраст \d\.\d\d:1 расчётом$')
                  .hasMatch(r.summary),
              isTrue,
              reason: r.summary,
            );
            handle.dispose();
          },
        );
      }
    }

    testWidgets(
      'настоящая панель без оболочки: пять вкладок, считаются все, «ИИ» читается «Спросить ИИ»',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpBar(tester, current: 3);
        final r = checkNavLabelContrast(tester);
        expect(r.problems, isEmpty);
        expect(r.tabs, 5);
        expect(r.ratios.keys.toList(), [
          'Обзор',
          'Графики',
          'ИИ',
          'Сроки',
          'Ещё',
        ]);
        expect(
          tester.getSemantics(find.byKey(const Key('nav-ИИ'))).label,
          'Спросить ИИ',
        );
        handle.dispose();
      },
    );

    testWidgets(
      'у вкладки своя подпись для чтения: расчёт ищет узел по ней, а не по видимой',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpBar(
          tester,
          destinations: const [
            NavDestination(
              label: 'А',
              semanticsLabel: 'Читается иначе',
              icon: Icons.home_outlined,
              selectedIcon: Icons.home_rounded,
            ),
          ],
        );
        final r = checkNavLabelContrast(tester);
        expect(r.problems, isEmpty);
        expect(r.ratios.keys.toList(), ['А']);
        handle.dispose();
      },
    );

    testWidgets(
      'порог работает: при 7,0 подписи второстепенного цвета не проходят',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpBar(tester, current: 0);
        final r = checkNavLabelContrast(tester, minimum: 7);
        expect(r.ok, isFalse);
        expect(r.problems.length, 3); // «Графики», «Сроки» и «Ещё» (6,17); у выбранной «Обзор» 7,38 проходит
        expect(r.problems.join(), contains('«Графики»'));
        expect(r.problems.join(), contains('«Сроки»'));
        expect(r.problems.join(), contains('«Ещё»'));
        expect(r.problems.join(), isNot(contains('«Обзор»')));
        handle.dispose();
      },
    );

    testWidgets('лишний узел с идентификатором вкладки роняет расчёт', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpBar(tester, body: _asTab('Лишний'));
      final r = checkNavLabelContrast(tester);
      expect(r.ok, isFalse);
      expect(
        r.problems.join(),
        contains('узлов вкладок 6, а вкладок на панели 5'),
      );
      handle.dispose();
    });

    testWidgets('без панели расчёт не проходит молча', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final r = checkNavLabelContrast(tester);
      expect(r.ok, isFalse);
      expect(r.tabs, 0);
      handle.dispose();
    });
  });

  group('исключение из пиксельной проверки узкое', () {
    testWidgets('панель сама по себе проходит', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpBar(tester);
      await expectLater(tester, meetsGuideline(textContrastExceptNavTabs));
      handle.dispose();
    });

    testWidgets(
      'узел с идентификатором вкладки пиксельной проверкой пропущен',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpBar(tester, body: _asTab('Метка'));
        // плохой цвет, но узел помечен как вкладка: пиксели его не смотрят (его ловит расчёт: лишний узел)
        await expectLater(tester, meetsGuideline(textContrastExceptNavTabs));
        await expectLater(tester, doesNotMeetGuideline(textContrastGuideline));
        expect(checkNavLabelContrast(tester).ok, isFalse);
        handle.dispose();
      },
    );

    testWidgets(
      'узел карточки графика (chartSemanticsId) пропущен, такой же узел без идентификатора — нет',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpBar(
          tester,
          body: ChartSemantics(
            speech: 'Подпись карточки',
            child: _badText('Подпись карточки'),
          ),
        );
        await expectLater(tester, meetsGuideline(textContrastExceptNavTabs));
        handle.dispose();
        final other = tester.ensureSemantics();
        await _pumpBar(
          tester,
          body: Semantics(
            container: true,
            label: 'Подпись карточки',
            excludeSemantics: true,
            child: _badText('Подпись карточки'),
          ),
        );
        await expectLater(
          tester,
          doesNotMeetGuideline(textContrastExceptNavTabs),
        );
        other.dispose();
      },
    );

    // Любой другой текст, даже у самой панели и даже то же слово, проверяется пикселями по-прежнему.
    final strays = <String, Widget>{
      'слово «Ещё» вне панели, без идентификатора': _badText('Ещё'),
      'текст в самом низу экрана над панелью': Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: _badText('Нижняя строка'),
      ),
      'кнопка с пометкой «выбрано» и подписью вкладки, но без идентификатора':
          Semantics(
            container: true,
            button: true,
            selected: false,
            label: 'Обзор',
            excludeSemantics: true,
            child: _badText('Обзор'),
          ),
    };
    for (final e in strays.entries) {
      testWidgets('${e.key}: пиксельная проверка его не пропускает', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await _pumpBar(tester, body: e.value);
        await expectLater(
          tester,
          doesNotMeetGuideline(textContrastExceptNavTabs),
        );
        handle.dispose();
      });
    }
  });
}
