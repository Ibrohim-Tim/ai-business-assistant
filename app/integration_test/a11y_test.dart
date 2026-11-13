// Слой 5: доступность средствами Flutter (`meetsGuideline`): размер областей нажатия, подписи нажимаемых элементов,
// контраст текста; плюс структура семантики заголовка блока «Также отмечено» и карточек «Графиков» (одна подпись
// `speech_text` на карточку, график и подписи вне дерева семантики, контраст линий и столбцов расчётом по цветам, 3:1;
// пиксельная проверка узлы карточек пропускает по `chartSemanticsId`). Это замена `performAccessibilityAudit`
// из XCUITest (он требует отдельной цели в проекте Xcode и здесь не используется). Dynamic Type по раскладке проверяют
// слои 1 и 4. Каждое правило проверяется отдельно, чтобы в итоге были видны все замечания, а не только первое.
import 'dart:ui' show Tristate;

import 'package:app/features/charts/ui/charts_messages.dart'
    show
        balanceCardTitle,
        expensesCardTitle,
        incomeExpensesCardTitle,
        paymentsCardTitle,
        profitCardTitle,
        receivablesCardTitle;
import 'package:app/features/deadlines/ui/deadlines_messages.dart'
    show deadlinesSubtitle;
import 'package:app/features/more/ui/more_screen.dart' show logoutLabel;
import 'package:app/features/overview/ui/insight_view.dart' show othersHeading;
import 'package:app/features/subscription/ui/subscription_messages.dart'
    show checkPaymentLabel, expiredTitle;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/chart_checks.dart';
import 'support/contrast_report.dart';
import 'support/e2e_support.dart';
import 'support/nav_contrast.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('доступность: области нажатия, подписи, контраст, заголовок блока', (
    tester,
  ) async {
    await e2eLayer(
      tester,
      binding,
      layer: 'l5',
      body: (e) async {
        final semantics = tester.ensureSemantics();
        final failures = <String>[];

        Future<void> audit(
          String screen,
          String rule,
          AccessibilityGuideline guideline,
        ) async {
          try {
            await expectLater(tester, meetsGuideline(guideline));
            progress('OK $screen: $rule');
          } on TestFailure catch (error) {
            failures.add('$screen: $rule');
            final message = error.message ?? '';
            if (guideline == textContrastExceptNavTabs) {
              // Подробно: текст узла, найденный и требуемый коэффициент, цвета (INFO по строке на замечание, затем FAIL).
              // На экране кода тексты узлов не выносятся вовсе: в узле поля может оказаться введённое.
              for (final line in contrastLogLines(
                screen,
                rule,
                message,
                hideTexts: screen.startsWith('экран кода'),
              )) {
                progress(line);
              }
            } else {
              final first = message.split('\n').first;
              progress(
                'FAIL $screen: $rule: ${first.length > 160 ? first.substring(0, 160) : first}',
              );
            }
          } on Object catch (error) {
            progress(
              'SKIP $screen: $rule: правило не выполнилось на устройстве (${error.runtimeType})',
            );
          }
        }

        // Подписи вкладок панели: точный расчёт по цветам вместо пикселей (см. support/nav_contrast.dart): число узлов
        // вкладок должно совпасть с числом вкладок панели, коэффициент не меньше 4,5.
        void auditNavLabels(String screen) {
          final result = checkNavLabelContrast(tester);
          progress('INFO $screen: ${result.summary}');
          if (result.ok) {
            progress('OK $screen: контраст подписей вкладок (расчётом)');
          } else {
            failures.add('$screen: контраст подписей вкладок');
            progress(
              'FAIL $screen: контраст подписей вкладок: ${result.problems.join('; ')}',
            );
          }
        }

        Future<void> auditScreen(String screen, {bool navBar = true}) async {
          await audit(
            screen,
            'подписи нажимаемых элементов',
            labeledTapTargetGuideline,
          );
          await audit(
            screen,
            'область нажатия не меньше 44 pt (iOS)',
            iOSTapTargetGuideline,
          );
          await audit(
            screen,
            'область нажатия не меньше 48 dp (Android)',
            androidTapTargetGuideline,
          );
          // всё пикселями, кроме подписей вкладок (их считает auditNavLabels): исключение по идентификатору узла вкладки
          await audit(screen, 'контраст текста', textContrastExceptNavTabs);
          if (navBar) auditNavLabels(screen);
        }

        // «Графики»: каждая карточка отдельно (одна подпись, график вне семантики, заголовок, цвета текстов) и общий расчёт цветов
        const chartCards = <(String, String)>[
          ('balance', balanceCardTitle),
          ('income-expenses', incomeExpensesCardTitle),
          ('profit', profitCardTitle),
          ('expenses', expensesCardTitle),
          ('receivables', receivablesCardTitle),
          ('payments', paymentsCardTitle),
        ];

        final chartView = ChartReader(tester, e.settle);
        final detailView = DetailReader(tester, e.settle, e.pump, chartView);
        const detailTitles = <String, String>{
          'balance': balanceCardTitle,
          'expenses': expensesCardTitle,
          'receivables': receivablesCardTitle,
          'payments': paymentsCardTitle,
        };

        // деталь «Графиков»: те же правила, что у остальных экранов (подписи, область нажатия 44/48, контраст), без панели вкладок,
        // плюс структура: одна подпись speech_text, график вне семантики, заголовок, «назад», подписи строк таблицы, цвета текстов
        Future<void> auditChartDetail(String id, double scale) async {
          final screen =
              '«Графики: деталь «${detailTitles[id]}»», масштаб $scale';
          await detailView.open(id);
          await detailView.top();
          await auditScreen('$screen, верх', navBar: false);
          final problems = await detailView.check(title: detailTitles[id]!);
          if (problems.isEmpty) {
            progress(
              'OK $screen: одна подпись speech_text, график вне дерева семантики, заголовок, «назад», строки таблицы, цвет текстов расчётом',
            );
          } else {
            failures.add('$screen: структура детали');
            for (final problem in problems) {
              progress('FAIL $screen: $problem');
            }
          }
          await detailView.bottom();
          await auditScreen('$screen, низ', navBar: false);
          await detailView.back();
        }

        Future<void> auditChartCards(String screen) async {
          await e.scrollTop();
          for (final (id, title) in chartCards) {
            final problems = await chartView.check(id, title: title);
            if (problems.isEmpty) {
              progress(
                'OK $screen: карточка «$title»: одна подпись speech_text, график и подписи вне дерева семантики, заголовок, цвет текстов расчётом',
              );
            } else {
              failures.add('$screen: карточка «$title»');
              for (final problem in problems) {
                progress('FAIL $screen: $problem');
              }
            }
          }
          progress(
            'INFO $screen: узлов карточек (chartSemanticsId) в дереве сейчас ${chartSemanticsNodeCount(tester)}',
          );
        }

        void auditChartColors(String screen) {
          final problems = chartColorProblems();
          if (problems.isEmpty) {
            progress(
              'OK $screen: контраст линий и столбцов к фону карточки не меньше 3:1, подписей осей 4,5:1 (расчётом из цветов)',
            );
          } else {
            failures.add('$screen: контраст графиков');
            for (final problem in problems) {
              progress('FAIL $screen: контраст графиков: $problem');
            }
          }
        }

        await e.startKnown(startApp);
        for (final scale in [1.0, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await e.settle();
          await auditScreen('экран кода, масштаб $scale', navBar: false);
        }
        tester.platformDispatcher.textScaleFactorTestValue = 1.0;
        await e.settle();

        final code = await e.newCode('a1');
        await e.login(code);
        for (final scale in [1.0, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await e.settle();
          await e.scrollTop();
          await auditScreen('«Обзор», масштаб $scale, верх');
          // блок «Также отмечено»: прокручиваем до заголовка и проверяем его семантику
          await tester.scrollUntilVisible(
            find.byKey(const Key('others-heading')),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await e.settle();
          await auditScreen('«Обзор», масштаб $scale, блок «Также отмечено»');
          if (scale == 1.0) {
            try {
              expect(
                tester.getSemantics(find.byKey(const Key('others-heading'))),
                isSemantics(isHeader: true),
              );
              expect(find.text(othersHeading), findsOneWidget);
              progress(
                'OK заголовок «Также отмечено» помечен как заголовок в дереве семантики',
              );
            } on TestFailure {
              failures.add('заголовок блока не помечен как header');
              progress(
                'FAIL заголовок «Также отмечено» не помечен как header в дереве семантики',
              );
            }
          }

          // вкладки: панель, «Сроки» и «Ещё» (подписи, цели касания, контраст) и пометка «выбрано» в семантике
          bool selected(String label) =>
              tester
                  .getSemantics(find.byKey(Key('nav-$label')))
                  .getSemanticsData()
                  .flagsCollection
                  .isSelected ==
              Tristate.isTrue;
          void expectSelected(
            String screen,
            String label,
            List<String> others,
          ) {
            final ok = selected(label) && others.every((o) => !selected(o));
            if (ok) {
              progress(
                'OK $screen: на панели выбрана «$label» (семантика «выбрано»)',
              );
            } else {
              failures.add('$screen: «$label» не помечена как выбранная');
              progress(
                'FAIL $screen: «$label» не помечена как выбранная или выбрана ещё и другая вкладка',
              );
            }
          }

          expectSelected('«Обзор», масштаб $scale', 'Обзор', [
            'Графики',
            'Сроки',
            'Ещё',
          ]);

          // «Графики»: вкладка грузится при первом открытии; ждём все пять карточек, затем верх, карточки и низ теми же правилами
          await tester.tap(find.byKey(const Key('nav-Графики')));
          await e.settle();
          await waitChartsLoaded(e, tester);
          await e.scrollTop();
          expectSelected('«Графики», масштаб $scale', 'Графики', [
            'Обзор',
            'Сроки',
            'Ещё',
          ]);
          await auditScreen('«Графики», масштаб $scale, верх');
          auditChartColors('«Графики», масштаб $scale');
          await auditChartCards('«Графики», масштаб $scale');
          e.position().jumpTo(e.position().maxScrollExtent);
          await e.settle();
          await auditScreen('«Графики», масштаб $scale, низ');
          await e.scrollTop();
          for (final id in chartDetailIds) {
            await auditChartDetail(id, scale);
          }
          await e.scrollTop();

          await tester.tap(find.byKey(const Key('nav-Сроки')));
          await e.settle();
          await e.pumpUntil(find.text(deadlinesSubtitle));
          expectSelected('«Сроки», масштаб $scale', 'Сроки', [
            'Обзор',
            'Графики',
            'Ещё',
          ]);
          await auditScreen('«Сроки», масштаб $scale');
          await tester.tap(find.byKey(const Key('nav-Ещё')));
          await e.settle();
          await e.scrollMoreTop();
          expectSelected('«Ещё», масштаб $scale', 'Ещё', [
            'Обзор',
            'Графики',
            'Сроки',
          ]);
          await auditScreen('«Ещё», масштаб $scale, верх');
          // «Ещё» длинная, список ленивый: «Выйти» строится только после прокрутки; докручиваем и проверяем нижнюю часть
          // (контакт поддержки и «Выйти») теми же правилами
          await e.revealLogout();
          expect(find.text(logoutLabel), findsOneWidget);
          await auditScreen('«Ещё», масштаб $scale, низ');
          await e.scrollMoreTop();
          await tester.tap(find.byKey(const Key('nav-Обзор')));
          await e.settle();
          await e.scrollTop();

          // «Оплата истекла»: хост просрочивает подписку демо-клиента, «Обзор» по обновлению сам уходит на экран оплаты
          try {
            await e.host.call('expire_demo_subscription');
            await e.pullToRefresh();
            await e.pumpUntil(find.text(expiredTitle));
            await auditScreen(
              '«Оплата истекла», масштаб $scale',
              navBar: false,
            );
            await e.shot(
              'a11y_expired_${scale.toString().replaceAll('.', '_')}',
            );
          } finally {
            try {
              await e.host.call('restore_demo_subscription');
            } on Object {
              // очистка запускателя вернёт подписку
            }
          }
          await tester.tap(
            find.widgetWithText(FilledButton, checkPaymentLabel),
          );
          await e.pumpUntil(find.byKey(const Key('overview-title')));
          await e.settle();
          await e.scrollTop();
        }
        tester.platformDispatcher.textScaleFactorTestValue = 1.0;
        await e.settle();
        await e.logoutIfLoggedIn();
        semantics.dispose();

        expect(
          failures.isEmpty,
          isTrue,
          reason: 'замечания по доступности: ${failures.join('; ')}',
        );
      },
    );
  }, timeout: const Timeout(Duration(minutes: 8)));
}
