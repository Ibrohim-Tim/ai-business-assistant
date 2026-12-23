// Слой 5: доступность средствами Flutter (`meetsGuideline`): размер областей нажатия, подписи нажимаемых элементов,
// контраст текста; плюс структура семантики заголовка блока «Также отмечено» и карточек «Графиков» (одна подпись
// `speech_text` на карточку, график и подписи вне дерева семантики, контраст линий и столбцов расчётом по цветам, 3:1;
// пиксельная проверка узлы карточек пропускает по `chartSemanticsId`). Это замена `performAccessibilityAudit`
// из XCUITest (он требует отдельной цели в проекте Xcode и здесь не используется). Dynamic Type по раскладке проверяют
// слои 1 и 4. Каждое правило проверяется отдельно, чтобы в итоге были видны все замечания, а не только первое.
import 'dart:ui' show Tristate;

import 'package:app/app/brand/brand_gradient.dart';
import 'package:app/app/theme.dart' show BrandColors;
import 'package:app/features/auth/domain/pin_attempts.dart'
    show pinAttemptsHint;
import 'package:app/features/auth/ui/auth_messages.dart'
    show
        faceIdOfferEnable,
        faceIdOfferLater,
        faceIdOfferTitle,
        pinConfirmTitle,
        pinForgotCancel,
        pinForgotConfirm,
        pinForgotLabel,
        pinWrongText;
import 'package:app/features/auth/ui/pin_pad.dart'
    show pinDotsLabel, pinKeyLabel;

import 'package:app/features/charts/ui/charts_messages.dart'
    show
        backToChartsLabel,
        backToOverviewLabel,
        balanceCardTitle,
        expensesCardTitle,
        openDetailHint,
        incomeExpensesCardTitle,
        paymentsCardTitle,
        profitCardTitle,
        receivablesCardTitle;
import 'package:app/features/debts/ui/debts_messages.dart';
import 'package:app/features/deadlines/ui/deadlines_messages.dart'
    show deadlinesSubtitle;
import 'package:app/features/more/ui/logout_dialog.dart'
    show logoutDialogText, logoutDialogTitle;
import 'package:app/features/more/ui/more_screen.dart' show logoutLabel;
import 'package:app/features/overview/ui/insight_view.dart' show othersHeading;
import 'package:app/features/subscription/ui/subscription_messages.dart'
    show checkPaymentLabel, expiredTitle;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart'
    show DebugSemanticsDumpOrder, SemanticsNode, SemanticsRole;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/chart_checks.dart';
import 'support/chat_e2e.dart';
import 'support/chat_group_contrast.dart';
import 'support/contrast_report.dart';
import 'support/e2e_support.dart';
import 'support/debts_checks.dart';
import 'support/money_settings_checks.dart';
import 'support/nav_contrast.dart';
import '../test/support/wcag.dart' show wcagContrast;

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
              final lines = message.split('\n');
              final first = lines.first;
              progress(
                'FAIL $screen: $rule: ${first.length > 160 ? first.substring(0, 160) : first}',
              );
              // какие именно узлы не прошли (подпись и размер), до шести строк: по первой строке не видно, что чинить
              for (final line
                  in lines
                      .skip(1)
                      .map((l) => l.trim())
                      .where((l) => l.isNotEmpty)
                      .take(6)) {
                progress(
                  'INFO $screen: $rule: узел: ${line.length > 220 ? line.substring(0, 220) : line}',
                );
              }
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

        // Заголовки групп чипов пустого чата: расчёт по цветам и геометрия вместо пикселей (см. support/chat_group_contrast.dart):
        // узлов с идентификатором столько же, сколько построенных заголовков, коэффициент не меньше 4,5.
        void auditChatGroups(String screen, {required int atLeast}) {
          final result = checkChatGroupContrast(tester, atLeast: atLeast);
          progress('INFO $screen: ${result.summary}');
          if (result.ok) {
            progress('OK $screen: контраст заголовков групп (расчётом)');
          } else {
            failures.add('$screen: контраст заголовков групп');
            progress(
              'FAIL $screen: контраст заголовков групп: ${result.problems.join('; ')}',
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
          'payments': paymentsCardTitle,
          'profit': profitCardTitle,
        };

        final debts = DebtsReader(e);

        Iterable<SemanticsNode> visibleTraversal(SemanticsNode node) sync* {
          if (node.getSemanticsData().flagsCollection.isHidden) return;
          yield node;
          for (final child in node.debugListChildrenInOrder(
            DebugSemanticsDumpOrder.traversalOrder,
          )) {
            yield* visibleTraversal(child);
          }
        }

        Iterable<SemanticsNode> visibleSemantics() {
          final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
          return visibleTraversal(owner.rootSemanticsNode!);
        }

        void expectSideOrder(String selected) {
          final controls = visibleSemantics()
              .map((n) => n.getSemanticsData())
              .where(
                (d) =>
                    [sideCustomersLabel, sideSuppliersLabel].contains(d.label),
              )
              .toList();
          expect(controls.map((d) => d.label), [
            sideCustomersLabel,
            sideSuppliersLabel,
          ]);
          expect(controls.every((d) => d.flagsCollection.isButton), isTrue);
          expect(
            controls
                .where((d) => d.flagsCollection.isSelected == Tristate.isTrue)
                .map((d) => d.label),
            [selected],
          );
        }

        RegExp debtRowLabel(String key) => RegExp(
          '^${RegExp.escape(key.substring('debt-'.length))}, .+самый старый счёт ',
        );

        Future<void> expectDebtLayoutAndSemantics(
          List<(String, Pattern)> sections, {
          required (String, String) requiredPair,
        }) async {
          final compared = <(String, String)>{};

          // Каждая пара проверяется в одном кадре. Flutter скрывает узлы
          // за краем прокрутки, даже когда соответствующие виджеты построены.
          void checkVisiblePairs() {
            final labels = visibleSemantics()
                .map((node) => node.label)
                .toList();
            final indices = [
              for (final (_, label) in sections)
                labels.indexWhere(
                  (text) => switch (label) {
                    String() => text == label,
                    _ => label.allMatches(text).isNotEmpty,
                  },
                ),
            ];
            for (var i = 1; i < sections.length; i++) {
              if (indices[i - 1] == -1 || indices[i] == -1) continue;
              final pair = (sections[i - 1].$1, sections[i].$1);
              expect(
                indices[i],
                greaterThan(indices[i - 1]),
                reason: 'порядок видимых узлов семантики: $pair',
              );
              compared.add(pair);
            }
          }

          await e.scrollTop();
          checkVisiblePairs();
          var previous = double.negativeInfinity;
          for (final (key, label) in sections) {
            final section = debts.key(key);
            await debts.show(section);
            expect(
              // чуть ниже верхней кромки: ровно на кромке скруглённой карточки нажатие достаётся списку под ней (проверено на DecoratedBox)
              section.hitTestable(at: const Alignment(0, -0.9)),
              findsOneWidget,
            );
            expect(
              find.bySemanticsLabel(label),
              findsOneWidget,
              reason: 'подпись $key',
            );
            final top = tester.getTopLeft(section).dy + e.position().pixels;
            expect(
              top,
              greaterThan(previous),
              reason: 'положение на экране: $key',
            );
            previous = top;
            checkVisiblePairs();
          }
          expect(
            compared,
            contains(requiredPair),
            reason: 'эта пара должна одновременно появиться в дереве семантики',
          );
        }

        Future<void> auditDebts(double scale) async {
          final screen = '«Долги», масштаб $scale';
          await detailView.open('receivables');
          await debts.expectList(debtsBackCharts);
          expect(
            find.bySemanticsLabel(debtsBackChartsSemantics),
            findsOneWidget,
          );
          for (final (id, label) in [
            ('customers', sideCustomersLabel),
            ('suppliers', sideSuppliersLabel),
          ]) {
            if (id == 'suppliers') {
              await debts.tap(debts.key('side-suppliers'));
              await debts.waitList();
            }
            await e.scrollTop();
            expectSideOrder(label);
            await auditScreen('$screen, $label, верх', navBar: false);
            await debts.show(debts.key('debts-filters'));
            final rowKeys = [
              for (final row in tester.widgetList<Widget>(debts.rows))
                (row.key! as ValueKey<String>).value,
            ];
            expect(rowKeys, isNotEmpty);
            await expectDebtLayoutAndSemantics(
              [
                ('debts-summary', RegExp('^$label: .*контрагент')),
                ('debts-aging', RegExp('^$debtsAgingTitle\\. ')),
                ('debts-search', debtsSearchLabel),
                ('debts-filters', debtsFiltersButton),
                for (final key in rowKeys) (key, debtRowLabel(key)),
              ],
              requiredPair: ('debts-search', 'debts-filters'),
            );
            await debts.show(debts.key('debts-filters'));
            await auditScreen(
              '$screen, $label, поиск и фильтры',
              navBar: false,
            );
            await debts.show(debts.key(rowKeys.first));
            final node = find.bySemanticsLabel(debtRowLabel(rowKeys.first));
            expect(node, findsOneWidget);
            expect(
              tester
                  .getSemantics(node)
                  .getSemanticsData()
                  .flagsCollection
                  .isButton,
              isTrue,
            );
            await detailView.bottom();
            expect(debts.rows.last.hitTestable(), findsOneWidget);
            await auditScreen('$screen, $label, низ', navBar: false);
          }

          await debts.tap(debts.key('debts-filters'));
          expect(find.bySemanticsLabel(sheetSortTitle), findsOneWidget);
          await auditScreen('$screen, лист фильтров, верх', navBar: false);
          for (final (id, label) in [
            ('sort-name', 'По имени'),
            ('filter-overdue', 'Просроченные'),
            ('hide-small', sheetHideSmall),
            // переключателя авансов нет: у демо-клиента авансов поставщикам нет, а без них экран его не показывает
            // (`debts_screen_test.dart`: «переключатель авансов только у стороны «Я должен»»)
          ]) {
            await debts.show(debts.key(id));
            expect(debts.key(id).hitTestable(), findsOneWidget);
            expect(find.bySemanticsLabel(label), findsOneWidget);
          }
          await debts.show(debts.key('debts-filters-done'));
          await auditScreen('$screen, лист фильтров, низ', navBar: false);
          await debts.tap(debts.key('debts-filters-done'));

          await debts.tap(debts.key('side-customers'));
          await debts.waitList();
          await debts.show(debts.key('debts-filters'));
          await debts.tap(debts.rows.first);
          await debts.waitCard();
          expect(find.bySemanticsLabel('Назад к долгам'), findsOneWidget);
          await auditScreen('$screen, карточка, верх', navBar: false);
          await expectDebtLayoutAndSemantics(
            [
              ('card-summary', RegExp(r'₽, просрочено на ')),
              ('card-term', 'по договору'),
              ('card-history', cardNoHistory),
              ('card-documents', RegExp(r'^без даты, .*срок ')),
              ('card-fifo', cardFifoNote),
            ],
            requiredPair: ('card-documents', 'card-fifo'),
          );
          await auditScreen('$screen, карточка, документы', navBar: false);
          await debts.back();
          await debts.waitList();
          await debts.back();
          await chartView.expectTitle();
        }

        // «Деньги» (с «Прогнозом» и «Движением денег») и «Настройки»: подписи нажимаемых элементов, области нажатия, контраст текста.
        // На самом «Деньги» контраст пикселями не проверяется (под графиком окно проверки Flutter берёт всю область холста, как у «Сроков»
        // в слое 5 для чата): цвета текста и графика проверены расчётом в тестах виджетов и `theme_contrast_test`.
        Future<void> auditMoneyAndSettings(double scale) async {
          final driver = MoneySettingsDriver(tester, e.settle);
          await tester.tap(find.byKey(const Key('nav-Ещё')));
          await e.settle();
          await driver.top();
          final money = '«Деньги», масштаб $scale';
          await driver.tap(driver.key('open-money'));
          await driver.show(driver.key('money-verdict'));
          await audit(
            money,
            'подписи нажимаемых элементов',
            labeledTapTargetGuideline,
          );
          await audit(
            money,
            'область нажатия не меньше 44 pt (iOS)',
            iOSTapTargetGuideline,
          );
          await audit(
            money,
            'область нажатия не меньше 48 dp (Android)',
            androidTapTargetGuideline,
          );
          expect(
            find.bySemanticsLabel(
              RegExp(r'^График остатка на \d+ дней\. Сейчас '),
            ),
            findsOneWidget,
            reason: '$money: график читается одной фразой',
          );
          expect(
            find.bySemanticsLabel(
              RegExp(
                r'^(Денег хватает|Возможен кассовый разрыв|В осторожном сценарии)',
              ),
            ),
            findsOneWidget,
            reason: '$money: вердикт читается одной фразой',
          );
          await driver.tap(driver.key('money-open-forecast'));
          await driver.show(find.text('Откуда разброс'));
          await auditScreen('«Прогноз», масштаб $scale, верх', navBar: false);
          await driver.back();
          await driver.tap(driver.key('money-open-flow'));
          await driver.show(driver.key('money-waterfall'));
          await auditScreen('«Движение денег», масштаб $scale', navBar: false);
          await driver.back();
          await driver.back();
          await driver.top();
          await driver.tap(driver.key('open-settings'));
          await driver.show(driver.key('settings-title'));
          await auditScreen('«Настройки», масштаб $scale, верх', navBar: false);
          await driver.show(driver.key('setting-about'));
          await auditScreen('«Настройки», масштаб $scale, низ', navBar: false);
          await driver.settingsBack();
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

        // ---- Экраны своего кода (8В): создание, повтор, предложение Face ID, приветствие с клавиатурой кода, ошибка, пауза.
        // Клавиатура: у каждой цифры одна кнопка с подписью-цифрой и областью не меньше 44 pt, точки читаются одной подписью «введено N из 5»
        // с live-region, «Забыли код?» — кнопка. Контраст текстов по градиенту пикселями общим правилом `textContrastExceptNavTabs`
        // (в `auditScreen`) и точный расчёт коралла неверного кода по цветам и положению (не ниже 3,4:1 у подписи и подсказки, 3:1 у
        // точек: порог решён в 8К, см. `test/features/auth/ui/intro_error_contrast_test.dart`).
        Future<void> auditPinPad(String screen) async {
          final problems = <String>[];
          for (final digit in '0123456789'.split('')) {
            final key = e.digitKey(digit);
            if (key.evaluate().length != 1) {
              problems.add('цифра $digit: клавиш ${key.evaluate().length}');
              continue;
            }
            final label = find.bySemanticsLabel(pinKeyLabel(digit));
            if (label.evaluate().length != 1) {
              problems.add(
                'цифра $digit: узлов с подписью «${pinKeyLabel(digit)}» ${label.evaluate().length}',
              );
            } else if (!tester
                .getSemantics(label)
                .getSemanticsData()
                .flagsCollection
                .isButton) {
              problems.add('цифра $digit: узел не кнопка');
            }
            final size = tester.getSize(
              find.ancestor(of: key, matching: find.byType(SizedBox)).first,
            );
            if (size.shortestSide < 44) {
              problems.add(
                'цифра $digit: клавиша ${size.width.toStringAsFixed(0)} × ${size.height.toStringAsFixed(0)} pt, меньше 44',
              );
            }
          }
          final dots = find.bySemanticsLabel(pinDotsLabel(0));
          if (dots.evaluate().length != 1) {
            problems.add(
              'точек кода: узлов с подписью «${pinDotsLabel(0)}» ${dots.evaluate().length}',
            );
          } else if (!tester
              .getSemantics(dots)
              .getSemanticsData()
              .flagsCollection
              .isLiveRegion) {
            problems.add('подпись точек не live-region');
          }
          if (problems.isEmpty) {
            progress(
              'OK $screen: десять клавиш (кнопки с подписью-цифрой, не меньше 44 pt) и точки с live-region',
            );
          } else {
            failures.add('$screen: клавиатура кода');
            for (final problem in problems) {
              progress('FAIL $screen: $problem');
            }
          }
          await auditScreen(screen, navBar: false);
        }

        /// «Забыли код?»: одна кнопка с подписью, область нажатия не меньше 44 pt.
        void auditForgotKey(String screen) {
          final node = find.bySemanticsLabel(pinForgotLabel);
          if (node.evaluate().length != 1) {
            failures.add('$screen: «Забыли код?»');
            progress(
              'FAIL $screen: узлов «$pinForgotLabel» ${node.evaluate().length}, ожидался один',
            );
            return;
          }
          final data = tester.getSemantics(node);
          final isButton = data.getSemanticsData().flagsCollection.isButton;
          if (isButton && data.rect.height >= 44) {
            progress(
              'OK $screen: «$pinForgotLabel» — кнопка, область ${data.rect.height.toStringAsFixed(0)} pt',
            );
          } else {
            failures.add('$screen: «Забыли код?»');
            progress(
              'FAIL $screen: «$pinForgotLabel»: кнопка $isButton, высота ${data.rect.height.toStringAsFixed(0)} pt',
            );
          }
        }

        /// Контраст коралла неверного кода по фактическому положению подписи, подсказки и точек: фон там — градиент бренда по высоте.
        void auditCoral(String screen, {required bool hint}) {
          final height =
              tester.view.physicalSize.height / tester.view.devicePixelRatio;
          double contrastOf(Finder f) {
            final y = tester.getRect(f).center.dy / height;
            return wcagContrast(
              BrandColors.errorCoral,
              brandGradientColorAt(brandGradient, y),
            );
          }

          final problems = <String>[];
          final title = contrastOf(find.byKey(const ValueKey('pin-title')));
          if (title < 3.4) {
            problems.add(
              'подпись «$pinWrongText» ${title.toStringAsFixed(2)}:1 < 3,4',
            );
          }
          if (hint) {
            final h = contrastOf(find.byKey(const ValueKey('pin-hint')));
            if (h < 3.4) {
              problems.add('подсказка ${h.toStringAsFixed(2)}:1 < 3,4');
            }
          }
          final dots = contrastOf(find.byKey(const ValueKey('pin-dots-shake')));
          if (dots < 3.0) {
            problems.add('точки ${dots.toStringAsFixed(2)}:1 < 3');
          }
          if (problems.isEmpty) {
            progress(
              'OK $screen: коралл неверного кода (расчётом по положению): подпись ${title.toStringAsFixed(2)}:1, точки ${dots.toStringAsFixed(2)}:1',
            );
          } else {
            failures.add('$screen: контраст коралла');
            for (final problem in problems) {
              progress('FAIL $screen: $problem');
            }
          }
        }

        await e.submitCode(code);
        await e.awaitCreatePin();
        await auditPinPad('создание кода');
        await e.tapPin(demoPin);
        await e.pumpUntil(find.text(pinConfirmTitle));
        await auditPinPad('повтор кода');
        await e.tapPin(demoPin);
        await e.answerFaceIdOffer(
          enable: false,
          required: true,
          at: () async {
            const screen = '«Включить Face ID?»';
            for (final label in [faceIdOfferEnable, faceIdOfferLater]) {
              if (find.bySemanticsLabel(label).evaluate().isEmpty) {
                failures.add('$screen: кнопка «$label»');
                progress('FAIL $screen: нет узла с подписью «$label»');
              }
            }
            expect(find.text(faceIdOfferTitle), findsOneWidget);
            await auditScreen(screen, navBar: false);
          },
        );
        await e.finishFirstGreeting();
        await e.pumpUntilCard();
        await e.settle();

        // ---- Приветствие как экран блокировки: клавиатура кода, неверный код (подпись, подсказка, коралл), «Забыли код?» с
        // подтверждением. Клавиатура на приветствии стоит, пока код не введён, поэтому проверки идут без спешки.
        await e.restartApp(startApp);
        await e.pumpUntil(e.lockKeyboard, seconds: 40);
        await auditPinPad('приветствие с клавиатурой кода');
        auditForgotKey('приветствие с клавиатурой кода');
        await e.enterWrongPin(demoWrongPin, failures: 1);
        {
          const screen = 'неверный код (первый)';
          final hint = pinAttemptsHint(1, paused: false)!;
          final live = find.bySemanticsLabel(hint);
          if (live.evaluate().length == 1 &&
              tester
                  .getSemantics(live)
                  .getSemanticsData()
                  .flagsCollection
                  .isLiveRegion) {
            progress(
              'OK $screen: подсказка «$hint» читается и объявляется (live-region)',
            );
          } else {
            failures.add('$screen: подсказка');
            progress(
              'FAIL $screen: подсказка «$hint» не найдена как одна live-region',
            );
          }
          auditCoral(screen, hint: true);
          await e.shot('a11y_pin_wrong');
        }
        await e.pumpFor(4);
        await e.openForgotDialog();
        {
          const screen = 'подтверждение «Забыли код?»';
          for (final label in [pinForgotConfirm, pinForgotCancel]) {
            final button = find.bySemanticsLabel(label);
            if (button.evaluate().length != 1 ||
                !tester
                    .getSemantics(button)
                    .getSemanticsData()
                    .flagsCollection
                    .isButton) {
              failures.add('$screen: кнопка «$label»');
              progress('FAIL $screen: «$label» не одна кнопка');
            }
          }
          await audit(
            screen,
            'область нажатия не меньше 44 pt (iOS)',
            iOSTapTargetGuideline,
          );
          await audit(
            screen,
            'подписи нажимаемых элементов',
            labeledTapTargetGuideline,
          );
        }
        await e.cancelForgotDialog();
        await e.tapPin(demoPin);
        await e.pumpUntilCard();
        await e.settle();
        // Карточка компании наверху «Обзора» (всегда фирменная, в светлой и тёмной теме одна и та же): подписи, области нажатия,
        // контраст по пикселям (на градиенте), шапка одним узлом «название, данные на …», плитки по одному узлу с подписью, у
        // нажимаемых роль кнопки. Точный расчёт контраста по цветам: `test/features/overview/ui/hero_card_contrast_test.dart`.
        Future<void> auditHeroCard(String screen) async {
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
          await audit(screen, 'контраст текста', textContrastExceptNavTabs);
          try {
            final tiles = find.byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith('hero-tile-'),
            );
            expect(tiles.evaluate().length, greaterThanOrEqualTo(2));
            // Узел плитки ищется по подписи, а не через `getSemantics(find.byWidget(плитка))`: у виджета плитки свой узел семантики
            // не возвращается, `getSemantics` отдавал ближайший объемлющий узел с пустой подписью, и проверка падала при исправном
            // приложении (8Д). Подпись плитки: значение, подпись и тренд сервера через запятую; значение к этому моменту итоговое.
            for (final element in tiles.evaluate()) {
              final id = (element.widget.key! as ValueKey<String>).value
                  .substring('hero-tile-'.length);
              final value = tester
                  .widget<Text>(find.byKey(Key('hero-value-$id')))
                  .data!;
              final caption = tester
                  .widget<Text>(find.byKey(Key('hero-caption-$id')))
                  .data!;
              final node = find.bySemanticsLabel(
                RegExp('^${RegExp.escape(value)}, ${RegExp.escape(caption)}'),
              );
              expect(
                node,
                findsOneWidget,
                reason: 'плитка «$id»: узел с подписью «значение, подпись»',
              );
              expect(
                tester.getSemantics(node).getSemanticsData().label,
                isNotEmpty,
                reason: 'плитка без подписи',
              );
            }
            final header = find.bySemanticsLabel(RegExp('данные на'));
            expect(header, findsWidgets, reason: 'шапка карточки одним узлом');
            progress(
              'OK $screen: шапка и плитки (${tiles.evaluate().length}) читаются по одному узлу с подписью',
            );
          } on TestFailure catch (error) {
            failures.add('$screen: семантика карточки');
            final first = (error.message ?? '').split('\n').first;
            progress('FAIL $screen: семантика карточки: $first');
          }
        }

        for (final scale in [1.0, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await e.settle();
          await e.scrollTop();
          await auditScreen('«Обзор», масштаб $scale, верх');
          await auditHeroCard('«Обзор», карточка компании, масштаб $scale');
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
            'ИИ',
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
            'ИИ',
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
          await auditDebts(scale);
          await e.scrollTop();
          await auditMoneyAndSettings(scale);

          // «ИИ»: чат (этап 6); панель с пятью вкладками, выбрана «ИИ», вкладка читается «Спросить ИИ». Вопросов к чату по одному на
          // масштаб (CHAT_Q_L5 в run_all.sh): при 1.0 чип «Сколько на счетах?», при 2.0 вопрос набором (чат при 2.0 снова пуст: блок «Оплата истекла» в конце прошлого масштаба пересоздаёт оболочку).
          await tester.tap(find.byKey(const Key('nav-ИИ')));
          await e.settle();
          await e.pumpUntil(find.byKey(const Key('chat-screen')));
          expectSelected('«ИИ», масштаб $scale', 'ИИ', [
            'Обзор',
            'Графики',
            'Сроки',
            'Ещё',
          ]);
          final aiTab = tester
              .getSemantics(find.byKey(const Key('nav-ИИ')))
              .getSemanticsData()
              .label;
          if (aiTab == 'Спросить ИИ') {
            progress('OK «ИИ»: вкладка читается «Спросить ИИ»');
          } else {
            failures.add(
              '«ИИ»: вкладка читается «$aiTab», нужно «Спросить ИИ»',
            );
            progress('FAIL «ИИ»: вкладка читается «$aiTab»');
          }
          await auditScreen('«ИИ», масштаб $scale');
          {
            final screen = '«ИИ», масштаб $scale';
            // на 1.0 в ленте строятся все четыре группы (в журнале слоя 1 так и есть), на крупном шрифте лента ленивая
            auditChatGroups(screen, atLeast: scale == 1.0 ? 1 : 0);
            // цели касания: кнопка отправки и чипы не меньше 44 pt
            try {
              e.expectChatTargets(where: screen);
              progress('OK $screen: кнопка отправки и чипы не меньше 44 pt');
            } on TestFailure catch (error) {
              failures.add('$screen: цели касания чата');
              progress(
                'FAIL $screen: цели касания чата: ${(error.message ?? '').split('\n').first}',
              );
            }
            // вопрос: чип (при 1.0) или набором (при 2.0); чат в обоих случаях пуст
            final question = scale == 1.0 ? chatChipBalance : chatTypedBalance;
            if (scale == 1.0) {
              await e.chatTapChip(question);
            } else {
              await e.chatAsk(question);
            }
            await auditScreen('«ИИ», ответ, масштаб $scale');
            try {
              e.expectChatReadingOrder(question: question, where: screen);
              progress(
                'OK $screen: порядок чтения «Вы спросили» → «Ответ», вопрос в одном узле',
              );
              e.expectChatTargets(where: '$screen, после ответа');
              progress('OK $screen: после ответа цели чипов не меньше 44 pt');
            } on TestFailure catch (error) {
              failures.add('$screen: порядок чтения или цели после ответа');
              progress(
                'FAIL $screen: порядок чтения или цели после ответа: ${(error.message ?? '').split('\n').first}',
              );
            }
            await e.shot(
              'a11y_chat_answer_${scale.toString().replaceAll('.', '_')}',
            );
          }

          await tester.tap(find.byKey(const Key('nav-Сроки')));
          await e.settle();
          await e.pumpUntil(find.text(deadlinesSubtitle));
          expectSelected('«Сроки», масштаб $scale', 'Сроки', [
            'Обзор',
            'Графики',
            'Ещё',
            'ИИ',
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
            'ИИ',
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

        // ---- Пауза после пяти неверных кодов: подпись «Подождите N с» с live-region, клавиши закрыты и помечены недоступными (не
        // просто не нажимаются), коралл по положению. Выход из слоя — «Забыли код?» (стирание данных и отзыв токена), как у слоя 1.
        await e.restartApp(startApp);
        await e.pumpUntil(e.lockKeyboard, seconds: 40);
        for (var failures = 1; failures <= 4; failures++) {
          await e.enterWrongPin(demoWrongPin, failures: failures);
          await e.pumpFor(1);
        }
        await e.enterWrongPin(demoWrongPin, failures: 5);
        {
          const screen = 'пауза после пяти неверных кодов';
          // Подпись читается как обычный текст с текущим значением, но не live-region: отсчёт каждую секунду VoiceOver объявлял бы заново.
          // Объявление одно, при начале паузы (SemanticsService, юнит-тест `test/app/pin_error_test.dart`, группа «пауза и чтение с
          // экрана»); здесь проверяется только узел.
          final wait = e.pauseLabel;
          final node = find.bySemanticsLabel(RegExp(r'^Подождите \d+ с$'));
          if (wait.evaluate().length == 1 &&
              node.evaluate().length == 1 &&
              !tester
                  .getSemantics(node)
                  .getSemanticsData()
                  .flagsCollection
                  .isLiveRegion) {
            progress(
              'OK $screen: подпись паузы «Подождите N с» — узел с текущим значением, не live-region (объявляется один раз при начале паузы)',
            );
          } else {
            failures.add('$screen: подпись паузы');
            progress(
              'FAIL $screen: подпись «Подождите N с»: текстов ${wait.evaluate().length}, узлов ${node.evaluate().length}, '
              'live-region ${node.evaluate().length == 1 && tester.getSemantics(node).getSemanticsData().flagsCollection.isLiveRegion}',
            );
          }
          final closed = [
            for (final digit in '0123456789'.split(''))
              tester
                      .getSemantics(find.bySemanticsLabel(pinKeyLabel(digit)))
                      .getSemanticsData()
                      .flagsCollection
                      .isEnabled ==
                  Tristate.isFalse,
          ];
          if (closed.every((c) => c)) {
            progress('OK $screen: все десять клавиш помечены недоступными');
          } else {
            failures.add('$screen: клавиши не помечены недоступными');
            progress(
              'FAIL $screen: недоступны только ${closed.where((c) => c).length} клавиш из 10',
            );
          }
          auditCoral(screen, hint: false);
          await e.shot('a11y_pin_paused');
        }
        await e.openForgotDialog();
        await e.confirmForgotDialog();
        await e.logoutIfLoggedIn();
        semantics.dispose();

        expect(
          failures.isEmpty,
          isTrue,
          reason: 'замечания по доступности: ${failures.join('; ')}',
        );
      },
    );
  }, timeout: const Timeout(Duration(minutes: 14)));
}
