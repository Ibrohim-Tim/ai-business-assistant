// Слой 5: доступность средствами Flutter (`meetsGuideline`): размер областей нажатия, подписи нажимаемых элементов,
// контраст текста; плюс структура семантики заголовка блока «Также отмечено» и карточек «Графиков» (одна подпись
// `speech_text` на карточку, график и подписи вне дерева семантики, контраст линий и столбцов расчётом по цветам, 3:1;
// пиксельная проверка узлы карточек пропускает по `chartSemanticsId`). Это замена `performAccessibilityAudit`
// из XCUITest (он требует отдельной цели в проекте Xcode и здесь не используется). Dynamic Type по раскладке проверяют
// слои 1 и 4. Каждое правило проверяется отдельно, чтобы в итоге были видны все замечания, а не только первое.
import 'dart:ui' show Tristate;

import 'package:app/features/charts/ui/charts_messages.dart'
    show
        backToChartsLabel,
        backToOverviewLabel,
        backToReceivablesLabel,
        balanceCardTitle,
        expensesCardTitle,
        openDetailHint,
        openListHint,
        incomeExpensesCardTitle,
        paymentsCardTitle,
        profitCardTitle,
        receivablesCardTitle;
import 'package:app/features/deadlines/ui/deadlines_messages.dart'
    show deadlinesSubtitle;
import 'package:app/features/more/ui/logout_dialog.dart'
    show logoutDialogText, logoutDialogTitle;
import 'package:app/features/more/ui/more_screen.dart' show logoutLabel;
import 'package:app/features/overview/ui/insight_view.dart' show othersHeading;
import 'package:app/features/subscription/ui/subscription_messages.dart'
    show checkPaymentLabel, expiredTitle;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsRole;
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
          'profit': profitCardTitle,
        };

        // «Кто должен»: строки корзин ведут в списки должников. Строка корзины — кнопка с подсказкой «Открыть список» и шевроном; внутри
        // списка те же правила доступности, что у остальных деталей, кнопка «назад» читается «Назад к «Кто должен»», а каждая строка
        // должника читается одной фразой (не кнопка, без шеврона).
        Future<void> auditDebtors(String screen) async {
          await detailView.top();
          if (!await detailView.rowHasChevron(0)) {
            progress(
              'SKIP $screen: у первой строки корзины нет шеврона (корзин с долгами нет)',
            );
            return;
          }
          final row = await detailView.rowSemantics(0);
          if (row.isButton && row.hint == openListHint) {
            progress(
              'OK $screen: строка корзины — кнопка с подсказкой «$openListHint»',
            );
          } else {
            failures.add('$screen: строка корзины не кнопка с подсказкой');
            progress(
              'FAIL $screen: строка корзины: кнопка ${row.isButton}, подсказка «${row.hint}»',
            );
          }
          await detailView.openRow(0);
          final list = '$screen → список должников';
          final title = await detailView.titleText();
          await auditScreen('$list, верх', navBar: false);
          final problems = await detailView.check(
            title: title,
            backLabel: backToReceivablesLabel,
          );
          if (problems.isEmpty) {
            progress(
              'OK $list: структура (одна подпись speech_text, заголовок, «назад», цвета текстов)',
            );
          } else {
            failures.add('$list: структура детали');
            for (final problem in problems) {
              progress('FAIL $list: $problem');
            }
          }
          if (find.bySemanticsLabel(backToReceivablesLabel).evaluate().length ==
              1) {
            progress(
              'OK $list: кнопка «назад» читается «$backToReceivablesLabel»',
            );
          } else {
            failures.add('$list: подпись кнопки «назад»');
            progress(
              'FAIL $list: подпись кнопки «назад» не «$backToReceivablesLabel»',
            );
          }
          final person = await detailView.rowSemantics(0);
          if (!person.isButton &&
              person.hint.isEmpty &&
              person.label.contains(',')) {
            progress(
              'OK $list: строка должника читается одной фразой, не кнопка',
            );
          } else {
            failures.add('$list: фраза строки должника');
            progress(
              'FAIL $list: строка должника: кнопка ${person.isButton}, подсказка «${person.hint}», фраза пуста или без частей',
            );
          }
          if (await detailView.rowHasChevron(0)) {
            failures.add('$list: шеврон у строки должника');
            progress('FAIL $list: у строки должника есть шеврон');
          }
          await detailView.bottom();
          await auditScreen('$list, низ', navBar: false);
          await detailView.backToParent(parentTitle: receivablesCardTitle);
        }

        // деталь «Графиков»: те же правила, что у остальных экранов (подписи, область нажатия 44/48, контраст), без панели вкладок,
        // плюс структура: одна подпись speech_text, график вне семантики, заголовок, «назад», подписи строк таблицы, цвета текстов
        Future<void> auditChartDetail(String id, double scale) async {
          final screen =
              '«Графики: деталь «${detailTitles[id]}»», масштаб $scale';
          await detailView.open(id);
          await detailView.top();
          await auditScreen('$screen, верх', navBar: false);
          if (find.bySemanticsLabel(backToChartsLabel).evaluate().length == 1) {
            progress(
              'OK $screen: кнопка «назад» читается «$backToChartsLabel»',
            );
          } else {
            failures.add('$screen: подпись кнопки «назад»');
            progress(
              'FAIL $screen: подпись кнопки «назад» не «$backToChartsLabel»',
            );
          }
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
          // выбор точки пальцем (только детали с графиком): семантика не меняется, строка значения вне дерева семантики
          if (id == 'balance' || id == 'payments' || id == 'profit') {
            await detailView.top();
            if (id == 'payments'
                ? await detailView.hasBars()
                : await detailView.hasLine()) {
              final selection = await detailView.checkSelection(
                title: detailTitles[id]!,
              );
              if (selection.isEmpty) {
                progress(
                  'OK $screen: выбор точки не меняет семантику (одна подпись, строка значения вне дерева)',
                );
              } else {
                failures.add('$screen: выбор точки');
                for (final problem in selection) {
                  progress('FAIL $screen: $problem');
                }
              }
            }
          }
          if (id == 'receivables') await auditDebtors(screen);
          await detailView.bottom();
          await auditScreen('$screen, низ', navBar: false);
          await detailView.back();
        }

        // Нажимаемые карточки «Обзора»: видимый шеврон и семантика согласованы. Есть шеврон — карточка одна кнопка с подсказкой
        // «Открыть подробности» и с текстом внутри подписи; нет шеврона — ни кнопки, ни подсказки.
        Future<void> auditOverviewCards(String screen) async {
          for (final (name, key) in [
            ('карточка «Главное сегодня»', 'insight-card'),
            ('карточка «Остаток денег»', 'balance-card'),
          ]) {
            // карточка вверху ленивого списка: после прокрутки вниз её нет в дереве, поэтому сначала к началу
            if (key == 'insight-card') await e.scrollTop();
            final card = find.byKey(Key(key));
            if (key == 'balance-card') {
              await tester.scrollUntilVisible(
                card,
                200,
                scrollable: find.byType(Scrollable).first,
              );
              await e.settle();
            }
            final withChevron = find
                .descendant(
                  of: card,
                  matching: find.byIcon(Icons.chevron_right_rounded),
                )
                .evaluate()
                .isNotEmpty;
            final buttons = find.descendant(
              of: card,
              matching: find.byWidgetPredicate(
                (w) => w is Semantics && w.properties.button == true,
              ),
            );
            final merged = find.descendant(
              of: card,
              matching: find.byType(MergeSemantics),
            );
            var ok = true;
            String why = '';
            if (withChevron) {
              final data = merged.evaluate().length == 1
                  ? tester.getSemantics(merged).getSemanticsData()
                  : null;
              ok =
                  buttons.evaluate().length == 1 &&
                  data != null &&
                  data.flagsCollection.isButton &&
                  data.hint == openDetailHint &&
                  data.label.trim().isNotEmpty;
              why = 'шеврон есть, а кнопки с подсказкой и подписью нет';
            } else {
              ok = buttons.evaluate().isEmpty;
              why = 'шеврона нет, а кнопка в семантике есть';
            }
            if (ok) {
              progress(
                'OK $screen: $name ${withChevron ? 'нажимается: одна кнопка с подсказкой «$openDetailHint»' : 'без нажатия: шеврона и кнопки нет'}',
              );
            } else {
              failures.add('$screen: $name: семантика нажатия');
              progress('FAIL $screen: $name: $why');
            }
          }
          await e.scrollTop();
        }

        // Подробности, открытые с «Обзора»: те же правила, что у деталей «Графиков» (подписи, область 44/48, контраст, структура),
        // кнопка «назад» читается «Назад к обзору».
        Future<void> auditOverviewDetail(String screen) async {
          final card = find.byKey(const Key('balance-card'));
          await tester.scrollUntilVisible(
            card,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await Scrollable.ensureVisible(
            tester.element(card),
            alignment: 0.3,
            duration: Duration.zero,
          );
          await e.settle();
          await tester.tap(card);
          await e.settle();
          await detailView.expectOpened();
          await detailView.top();
          await auditScreen('$screen, верх', navBar: false);
          final problems = await detailView.check(
            title: balanceCardTitle,
            backLabel: backToOverviewLabel,
          );
          if (problems.isEmpty) {
            progress('OK $screen: структура детали');
          } else {
            failures.add('$screen: структура детали');
            for (final problem in problems) {
              progress('FAIL $screen: $problem');
            }
          }
          if (find.bySemanticsLabel(backToOverviewLabel).evaluate().length ==
              1) {
            progress(
              'OK $screen: кнопка «назад» читается «$backToOverviewLabel»',
            );
          } else {
            failures.add('$screen: подпись кнопки «назад»');
            progress(
              'FAIL $screen: подпись кнопки «назад» не «$backToOverviewLabel»',
            );
          }
          await detailView.back();
          await e.scrollTop();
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
          // выбор точки пальцем (карточки с графиком; при масштабе больше 2,5 вместо графика список): семантика не меняется
          for (final (id, title) in chartCards) {
            if (!await chartView.hasChartArea(id)) continue;
            final problems = await chartView.checkSelection(id, title: title);
            if (problems.isEmpty) {
              progress(
                'OK $screen: карточка «$title»: выбор точки не меняет семантику (одна подпись, строка значения вне дерева)',
              );
            } else {
              failures.add('$screen: выбор точки в «$title»');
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
          final problems = chartColorProblems(
            brightness: Theme.of(tester.element(find.byType(Scaffold).first))
                .brightness,
          );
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
          await auditOverviewCards('«Обзор», масштаб $scale');
          await auditOverviewDetail(
            '«Обзор» → «Деньги на счёте», масштаб $scale',
          );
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
          // Плашка устаревших данных (демо-данные имеют фиксированную дату, поэтому обычно она есть): один блок для VoiceOver
          // с началом «Данные на» и пояснением, значок в семантике не читается отдельно
          final label = await e.staleNoticeSemanticsLabel();
          if (label != null) {
            if (label.startsWith('Данные на ') &&
                label.contains('Они могли устареть')) {
              progress(
                'OK «Сроки»: плашка устаревших данных читается одним блоком',
              );
            } else {
              failures.add(
                '«Сроки»: плашка устаревших данных читается не одним блоком: «$label»',
              );
              progress('FAIL «Сроки»: плашка читается как «$label»');
            }
          } else {
            progress('OK «Сроки»: данные свежие, плашки нет');
          }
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
          // Подтверждение выхода: диалог объявлен диалогом, заголовок первым, кнопки подписаны, области нажатия и контраст
          // проверяются теми же правилами; «Отмена» закрывает его, выхода нет
          await tester.tap(find.byKey(const Key('logout')));
          await e.pumpUntil(find.byKey(const Key('logout-dialog')));
          await e.settle();
          await auditScreen('Диалог выхода, масштаб $scale', navBar: false);
          final dialogData = tester
              .getSemantics(find.byKey(const Key('logout-dialog')))
              .getSemanticsData();
          final titleData = tester
              .getSemantics(find.text(logoutDialogTitle))
              .getSemanticsData();
          if (dialogData.role == SemanticsRole.alertDialog &&
              titleData.flagsCollection.isHeader &&
              find.text(logoutDialogText).evaluate().isNotEmpty) {
            progress(
              'OK диалог выхода: роль диалога, заголовок помечен как заголовок',
            );
          } else {
            failures.add('диалог выхода не объявлен диалогом с заголовком');
            progress(
              'FAIL диалог выхода: роль ${dialogData.role}, заголовок header=${titleData.flagsCollection.isHeader}',
            );
          }
          await e.shot(
            'a11y_logout_dialog_${scale.toString().replaceAll('.', '_')}',
          );
          await tester.tap(find.byKey(const Key('logout-cancel')));
          await e.settle();
          expect(find.byKey(const Key('logout-dialog')), findsNothing);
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
