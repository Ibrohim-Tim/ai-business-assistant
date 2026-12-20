import 'package:app/app/detail_top_bar.dart' show detailBackShortLabel;

// Сквозной сценарий на симуляторе iOS против настоящего сервера (запускает integration_test/run_on_simulator.sh):
// чистая установка, вход по демо-коду, «Обзор» против эталона с сервера, блок «Также отмечено», крупный шрифт,
// pull-to-refresh, вкладки «Сроки», «Графики» (против независимого расчёта по генератору демо-датасета) и «Ещё», выход и
// повторный ввод потраченного кода. Снимки экрана складывает test_driver/integration_test.dart.
//
// Правила обращения с секретами:
//  - код активации читается из файла (путь в CODE_FILE); в --dart-define значение кода не передаётся: оно попало бы в
//    команду сборки и в бинарник;
//  - эталон (тексты карточки, баланс, профиль) снимает запускатель мимо приложения и кладёт в файл (REFERENCE_FILE);
//    токена API в процессе теста нет;
//  - код нигде не печатается и не попадает в reason проверок; перед каждым снимком проверяется, что код на экране не виден;
//  - print и debugPrint в этом каталоге запрещены (проверяет test/core/no_secret_output_test.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/app/shell.dart' show AppNavBar;
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/compact_money.dart' show axisIsTruncated;
import 'package:app/core/format/money.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/core/time/data_staleness.dart' show isDataStale;
import 'package:app/app/stale_data_notice.dart' show staleDataText;
import 'package:app/features/auth/bloc/auth_state.dart' show AuthNotice;
import 'package:app/features/auth/domain/pin_attempts.dart'
    show pinAttemptsHint;
import 'package:app/features/auth/ui/code_cells.dart'
    show CodeCell, codeCellChars, codeCellMinWidth;
import 'package:app/features/auth/ui/auth_messages.dart'
    show
        noticeText,
        pinConfirmTitle,
        pinCreateTitle,
        pinMismatchText,
        pinTooSimpleText,
        pinWrongText;
import 'package:app/features/charts/ui/chart_widgets.dart'
    show BarChartView, LegendRow, LineChartView, SegmentedBar, ValueRows;
import 'package:app/features/charts/ui/chart_layout.dart' show lineTicks;
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:app/features/deadlines/ui/deadlines_messages.dart';
import 'package:app/features/debts/ui/debts_messages.dart';
import 'package:app/features/debts/ui/debts_sheets.dart' show showTermSheet;
import 'package:app/features/more/ui/logout_dialog.dart'
    show logoutDialogText, logoutDialogTitle;
import 'package:app/features/more/ui/more_screen.dart'
    show logoutLabel, moreTitle;
import 'package:app/features/overview/ui/insight_view.dart';
import 'package:app/features/overview/ui/overview_messages.dart';
import 'package:app/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/layout_checks.dart';
import 'support/chart_checks.dart'
    show
        ChartReader,
        DetailReader,
        chartCountsMismatch,
        chartDetailIds,
        chartRequestCounts,
        waitChartsLoaded;
import 'support/chat_e2e.dart';
import 'support/debts_checks.dart';
import 'support/money_settings_checks.dart';
import 'support/stores_tax_checks.dart';
import 'support/ui_pack_checks.dart';
import 'support/e2e_support.dart';

const _codeFile = String.fromEnvironment('CODE_FILE');
const _referenceFile = String.fromEnvironment('REFERENCE_FILE');

/// `a` — системный размер обычный, масштабы 1.0 и 2.0 задаются в тесте; `max` — настоящий максимальный размер шрифта
/// симулятора (его выставляет запускатель), тест лишь проверяет, что он действительно большой.
const _scaleMode = String.fromEnvironment('SCALE_MODE', defaultValue: 'a');

const _codeTitle = 'Введите код активации';
const _runwayTail = 'Расчёт по средним расходам';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('вход, «Обзор» против эталона с сервера, «Также отмечено», шрифты, обновление, выход', (
    tester,
  ) async {
    await e2eLayer(
      tester,
      binding,
      layer: 'l1$_scaleMode',
      body: (e) async {
        // ---- входные данные: файлы на хосте (симулятор их читает по абсолютному пути)
        late final String code;
        late final Map<String, dynamic> ref;
        try {
          code = File(_codeFile).readAsStringSync().trim();
          ref = jsonDecode(
            File(_referenceFile).readAsStringSync(),
          ) as Map<String, dynamic>;
        } on Object {
          fail(
            'приложение на симуляторе не прочитало файлы запускателя по пути хоста '
            '(CODE_FILE, REFERENCE_FILE): проверьте пути и права',
          );
        }
        expect(code.isNotEmpty, isTrue, reason: 'файл с кодом пуст');
        e.addSecret(code);
        final insight = ref['insight'] as Map<String, dynamic>;
        final balance = ref['balance'] as Map<String, dynamic>;
        final me = ref['me'] as Map<String, dynamic>;
        final deadlines = ref['deadlines'] as Map<String, dynamic>;
        final charts = ref['charts'] as Map<String, dynamic>;
        final others = (insight['others'] as List).cast<String>();
        final notes = (insight['notes'] as List).cast<String>();
        final main = insight['main'] as String;

        // ---- защита от тихого прохода: эталон должен быть тем, что проверяет тест
        expect(
          insight['status'],
          'flag',
          reason: 'эталон: ожидалась карточка с флагом',
        );
        expect(
          insight['source'],
          'template',
          reason: 'эталон: ожидался шаблонный текст (LLM выключен)',
        );
        expect(
          others.isNotEmpty,
          isTrue,
          reason: 'эталон: остальных флагов нет, проверять нечего',
        );
        expect(
          others.any(
            (o) => o.contains('хватит примерно') && o.contains(_runwayTail),
          ),
          isTrue,
          reason: 'эталон: у строки про запас хода нет оговорки правила (сервер без FlagNotes?)',
        );

        final width =
            tester.view.physicalSize.width / tester.view.devicePixelRatio;
        final List<(double?, String)> labels = _scaleMode == 'max'
            ? [(null, 'cmax')]
            : [(1.0, 'a1.0'), (2.0, 'b2.0')];

        // ---- вспомогательные функции
        /// Ждёт, пока на экране появится хотя бы одно из условий.
        Future<void> pumpUntilAny(
          List<Finder> finders, {
          int seconds = 25,
        }) async {
          final end = DateTime.now().add(Duration(seconds: seconds));
          while (finders.every((f) => f.evaluate().isEmpty)) {
            if (DateTime.now().isAfter(end)) {
              fail(
                'не дождались на экране: ${finders.map((f) => f.describeMatch(Plurality.one)).join(' или ')}',
              );
            }
            await e.pump(const Duration(milliseconds: 200));
          }
          await e.pump(const Duration(milliseconds: 200));
        }

        Future<void> pumpUntil(Finder finder, {int seconds = 25}) =>
            pumpUntilAny([finder], seconds: seconds);

        bool codeVisibleOnScreen() {
          final plain = code.replaceAll('-', '');
          final texts = <String>[
            for (final e in find.byType(EditableText).evaluate())
              (e.widget as EditableText).controller.text,
            for (final e in find.byType(Text).evaluate())
              (e.widget as Text).data ?? '',
          ];
          return texts.any(
            (t) =>
                t.isNotEmpty &&
                (t.contains(code) || t.replaceAll('-', '').contains(plain)),
          );
        }

        Future<void> shot(String name) async {
          // Булева проверка: при падении значение кода в сообщении не печатается.
          expect(
            codeVisibleOnScreen(),
            isFalse,
            reason: 'на снимке «$name» виден код активации',
          );
          await e.pump(const Duration(milliseconds: 300));
          final png = await binding.takeScreenshot(name);
          await assertNotBlank(name, png);
        }

        /// Снимок без паузы перед ним: кадры схлопывания приветствия идут по реальному времени, 300 мс паузы сдвинули бы их на 20%.
        Future<void> shotNow(String name) async {
          expect(
            codeVisibleOnScreen(),
            isFalse,
            reason: 'на снимке «$name» виден код активации',
          );
          final png = await binding.takeScreenshot(name);
          await assertNotBlank(name, png);
        }

        // Снимок-эталон не должен показывать мигающий курсор: после ввода и стирания кода (шаг с `01a_*` предыдущего
        // масштаба) поле остаётся в фокусе, а курсор мигает по реальному времени и делает снимок нестабильным.
        // На симуляторе после unfocus() голый tester.enterText текст не вводил (поле оставалось пустым), поэтому весь ввод
        // идёт через e.typeCode: он сперва нажимает на поле, затем вводит, проверяет длину и повторяет с WARN.
        Future<void> unfocusCodeField(String label) async {
          FocusManager.instance.primaryFocus?.unfocus();
          await e.pump(const Duration(milliseconds: 100));
          await e.settle();
          expect(
            tester
                .widget<EditableText>(find.byType(EditableText))
                .focusNode
                .hasFocus,
            isFalse,
            reason:
                'перед снимком «01_code_empty_$label» поле кода осталось в фокусе: на эталоне был бы мигающий курсор',
          );
        }

        Future<void> setScale(double? wanted) async {
          if (wanted != null) {
            tester.platformDispatcher.textScaleFactorTestValue = wanted;
          }
          await e.settle();
          final context = tester.element(find.byType(Scaffold).first);
          final actual = MediaQuery.textScalerOf(context).scale(10) / 10;
          if (wanted != null) {
            expect(
              (actual - wanted).abs() < 0.05,
              isTrue,
              reason: 'масштаб текста $actual вместо $wanted',
            );
          } else {
            // Настоящий максимум iOS (AX5) около 3,1: иначе прогон «максимального шрифта» шёл бы на обычном.
            expect(
              actual > 2.5,
              isTrue,
              reason:
                  'системный масштаб текста $actual, ожидался максимальный (больше 2,5)',
            );
          }
        }

        ScrollPosition position() => tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;

        Future<void> jumpTo(double offset) async {
          position().jumpTo(offset.clamp(0.0, position().maxScrollExtent));
          await e.settle();
        }

        Finder tile(int i) => find.byKey(Key('other-$i'));

        /// Карточка компании наверху «Обзора»: название из /me в шапке, от двух до четырёх плиток (демо-клиент: «на счёте» среди них).
        /// Сфера клиента на «Обзоре» не показывается (она на «Ещё»).
        void expectHeroCard() {
          expect(
            find.byKey(const Key('hero-card')),
            findsOneWidget,
            reason: 'карточка компании наверху «Обзора»',
          );
          expect(
            find.text(me['name'] as String),
            findsOneWidget,
            reason: 'название компании из /me в шапке карточки',
          );
          final tiles = find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('hero-tile-'),
          );
          final count = tiles.evaluate().length;
          expect(
            count >= 2 && count <= 4,
            isTrue,
            reason: 'плиток в карточке от двух до четырёх, сейчас $count',
          );
          expect(
            find.descendant(
              of: find.byKey(const Key('hero-tile-balance')),
              matching: find.text('на счёте'),
            ),
            findsOneWidget,
            reason:
                'плитка «на счёте» (демо-клиент) с подписью сервера как есть',
          );
        }

        void layoutChecks() {
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          for (var i = 0; i < others.length; i++) {
            if (tile(i).evaluate().isNotEmpty) expectParagraphFits(others[i]);
          }
          for (final t in [main, ...notes]) {
            if (find.text(t).evaluate().isNotEmpty) expectParagraphFits(t);
          }
          expectNoOverlapBetween(tester, [
            for (var i = 0; i < others.length; i++) tile(i),
          ]);
        }

        /// Текст блока «Главное сегодня» (главный текст, оговорки) на «Обзоре» против эталона. Он стоит ниже карточки компании и плашки
        /// устаревших данных, а список ленивый: на крупном шрифте (2.0, максимальный) он за краем первого экрана и в дереве не построен,
        /// поэтому до него докручивают (`revealInList`), проверяют и возвращают список наверх: дальше идут проверки верха.
        Future<void> expectOverviewText(String text, String reason) async {
          await e.revealInList(find.text(text), name: reason);
          expect(find.text(text), findsOneWidget, reason: reason);
          await e.scrollTop();
        }

        /// Проход по «Обзору» сверху вниз: тексты и вид против эталона, раскладка на каждой остановке, снимки.
        Future<void> walkOverview(String label) async {
          await jumpTo(0);
          // верх: заголовок «Обзор», карточка, баланс, подпись свежести; имя клиента и сфера из /me теперь на «Ещё»
          expect(
            find.byKey(const Key('overview-title')),
            findsOneWidget,
            reason: 'заголовок «Обзор»',
          );
          expectHeroCard();
          await expectOverviewText(
            main,
            'главный текст карточки против эталона',
          );
          for (final n in notes) {
            await expectOverviewText(n, 'оговорка карточки против эталона');
          }
          // Остаток в списке стоит ПОСЛЕ блока «Также отмечено», а список ленивый: на верхнем экране его нет. Он и подпись
          // свежести проверяются на остановках прокрутки (ниже), остаток ещё и с ожиданием загрузки внизу.
          final balanceText = formatKopecks(balance['balance_kopecks'] as int);
          final asOf = CalendarDate.tryParse(insight['as_of'] as String)!;
          // Демо-данные имеют фиксированную дату, поэтому для настоящей сегодняшней даты они «устарели» (старше трёх суток): на
          // «Обзоре» вместо «Данные на …» плашка с тем же началом. Ожидание считается по тому же правилу и тем же часам, так что
          // слой проходит при любой сегодняшней дате позже даты демо-данных (и в первые трое суток, пока данные свежие).
          final overviewStale = isDataStale(
            asOf,
            const AppClock.system().moscowToday(),
          );
          final freshText = overviewStale
              ? staleDataText(asOf)
              : freshnessText(formatLongDate(asOf));
          var balanceSeen = false;
          var freshSeen = false;
          layoutChecks();
          await shot('02_overview_top_$label');

          // остановки по экрану
          final seen =
              <int, double>{}; // номер строки → абсолютная позиция по вертикали
          var shotMid = false;
          var offset = 0.0;
          while (true) {
            await jumpTo(offset);
            layoutChecks();
            for (var i = 0; i < others.length; i++) {
              if (tile(i).evaluate().isNotEmpty) {
                seen[i] = position().pixels + tester.getTopLeft(tile(i)).dy;
                expect(
                  find.text(others[i]),
                  findsOneWidget,
                  reason: 'строка ${i + 1} против эталона',
                );
              }
            }
            if (find.text(balanceText).evaluate().isNotEmpty) {
              balanceSeen = true;
            }
            if (find.text(freshText).evaluate().isNotEmpty) {
              freshSeen = true;
            }
            final max = position().maxScrollExtent;
            if (!shotMid && offset >= max / 2) {
              await shot('03_overview_mid_$label');
              shotMid = true;
            }
            if (offset >= max) break;
            offset += position().viewportDimension * 0.7;
          }
          // низ экрана: прокрутка дошла до конца и последняя рамка целиком в видимой области
          await jumpTo(position().maxScrollExtent);
          expect(
            position().pixels,
            position().maxScrollExtent,
            reason: 'прокрутка не дошла до конца',
          );
          // Остаток грузится независимо от карточки: ждём его внизу до 20 с (вместо заглушки появится карточка остатка).
          final balanceEnd = DateTime.now().add(const Duration(seconds: 20));
          while (find.text(balanceText).evaluate().isEmpty &&
              DateTime.now().isBefore(balanceEnd)) {
            // после загрузки список вырастает: каждый раз докручиваем к низу, иначе карточка остатка окажется за краем
            position().jumpTo(position().maxScrollExtent);
            await e.pump(const Duration(milliseconds: 200));
          }
          await jumpTo(position().maxScrollExtent);
          if (find.text(balanceText).evaluate().isNotEmpty) {
            balanceSeen = true;
          }
          if (find.text(freshText).evaluate().isNotEmpty) {
            freshSeen = true;
          }
          if (!balanceSeen) {
            // сравнение формата: суммы не секрет; неразрывные пробелы и минус показаны словами
            progress('DIAG остаток: ожидается «${visibleText(balanceText)}»');
            for (final element in find.byType(Text).evaluate()) {
              final shown = (element.widget as Text).data ?? '';
              if (shown.contains('₽')) {
                progress('DIAG на экране с ₽: «${visibleText(shown)}»');
              }
            }
          }
          expect(
            balanceSeen,
            isTrue,
            reason: 'остаток против эталона (после прокрутки до него)',
          );
          expect(
            freshSeen,
            isTrue,
            reason: overviewStale
                ? 'плашка «Данные на … Они могли устареть» на экране'
                : 'подпись «Данные на …» на экране',
          );
          // плашка стоит вверху ленивого списка: проверка только после возврата к началу (после прокрутки вниз она не построена)
          await e.expectStaleNotice(
            stale: overviewStale,
            screen: 'Обзор',
            checkFreshnessGone: true,
            several: true,
          );
          if (!overviewStale) await e.expectFreshnessLabel(screen: 'Обзор');
          // дальше проверки низа списка: возвращаемся вниз
          await jumpTo(position().maxScrollExtent);
          layoutChecks();
          // последняя карточка списка — остаток (после неё только кнопка «Выйти»): она целиком в видимой области
          final balanceCard = find.byKey(const Key('balance-card'));
          expect(
            balanceCard,
            findsOneWidget,
            reason: 'карточка остатка внизу экрана',
          );
          final viewHeight =
              tester.view.physicalSize.height / tester.view.devicePixelRatio;
          expect(
            tester.getBottomLeft(balanceCard).dy <= viewHeight + 0.5,
            isTrue,
            reason: 'низ карточки остатка ниже видимой области',
          );
          await shot('04_overview_bottom_$label');

          expect(
            seen.length,
            others.length,
            reason: 'показаны не все остальные флаги',
          );
          final ys = [for (var i = 0; i < others.length; i++) seen[i]!];
          for (var i = 1; i < ys.length; i++) {
            expect(
              ys[i] > ys[i - 1],
              isTrue,
              reason: 'порядок строк «Также отмечено» не как у сервера',
            );
          }
          // блок: заголовок без числа, помечен как заголовок; у строк значок и нейтральная рамка, цвет только у значка
          expect(
            find.text(othersHeading),
            findsOneWidget,
            reason: 'заголовок блока',
          );
          expect(
            tester
                .widget<Semantics>(find.byKey(const Key('others-heading')))
                .properties
                .header,
            isTrue,
            reason: 'заголовок помечен как header',
          );
          for (var i = 0; i < others.length; i++) {
            await jumpTo(0);
            await tester.scrollUntilVisible(
              tile(i),
              200,
              scrollable: find.byType(Scrollable).first,
            );
            final scheme = Theme.of(tester.element(tile(i))).colorScheme;
            // одна карточка на весь блок (белая, обычная рамка); у строки только линия сверху
            final card =
                tester
                        .widget<Container>(find.byKey(const Key('others-card')))
                        .decoration!
                    as BoxDecoration;
            expect(card.color, scheme.surface, reason: 'фон блока нейтральный');
            expect(
              (card.border! as Border).top.color,
              scheme.outlineVariant,
              reason: 'рамка блока нейтральная',
            );
            final icon = tester.widget<Icon>(
              find.descendant(of: tile(i), matching: find.byType(Icon)),
            );
            expect(
              icon.color,
              InsightLook.alertForeground(scheme),
              reason: 'значок строки ${i + 1} цветной',
            );
          }
          expect(
            find.byKey(const Key('others-unreadable')),
            findsNothing,
            reason: 'приложение прочитало все строки',
          );
          expect(tile(others.length), findsNothing, reason: 'лишние строки');
          await jumpTo(0);
        }

        // ---- 1. чистая установка: экран кода, «Войти» недоступна
        e.stage('1 экран кода');
        await e.startKnown(app.main);
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull,
          reason: '«Войти» недоступна без кода',
        );
        if (Platform.isAndroid) {
          await binding.convertFlutterSurfaceToImage();
        }
        for (final (scale, label) in labels) {
          await setScale(scale);
          await tester.ensureVisible(find.text(_codeTitle));
          // 12 ячеек кода тремя группами в одном ряду, ни одна не уже 16 pt и ряд не вылезает за экран (на любом масштабе)
          expect(find.byType(CodeCell), findsNWidgets(12));
          final firstCell = tester.getRect(
            find.byKey(const ValueKey('code-cell-0')),
          );
          final lastCell = tester.getRect(
            find.byKey(const ValueKey('code-cell-11')),
          );
          expect(firstCell.width, greaterThanOrEqualTo(codeCellMinWidth));
          expect(firstCell.left, greaterThanOrEqualTo(0));
          expect(
            lastCell.right,
            lessThanOrEqualTo(
              tester.view.physicalSize.width / tester.view.devicePixelRatio,
            ),
          );
          expect(firstCell.top, lastCell.top, reason: 'ячейки в одном ряду');
          await unfocusCodeField(label);
          await shot('01_code_empty_$label');
          // Кнопка «Войти»: экран ввода кода прокручивается; снимок после прокрутки к кнопке (для просмотра).
          await tester.ensureVisible(find.text('Войти'));
          await e.pump(const Duration(milliseconds: 300));
          await shot('01b_code_button_scrolled_$label');
          // Вымышленный код из самого широкого знака алфавита (не секрет, до сервера не уходит): он должен лежать в поле целиком,
          // без прокрутки внутри поля, на любом масштабе; снимок для просмотра.
          const fakeCode = 'WWWW-WWWW-WWWW';
          await e.typeCode(fakeCode);
          final scrollExtent = tester
              .state<EditableTextState>(find.byType(EditableText))
              .renderEditable
              .maxScrollExtent;
          final fieldScale =
              MediaQuery.textScalerOf(tester.element(find.byType(EditableText)))
                  .scale(100) /
              100;
          progress(
            'INFO поле кода, $label: масштаб текста поля ${fieldScale.toStringAsFixed(2)}, прокрутка внутри поля '
            '${scrollExtent.toStringAsFixed(1)}: ${scrollExtent == 0 ? 'помещается целиком' : 'НЕ помещается'}',
          );
          expect(
            scrollExtent,
            0,
            reason:
                'набранный код не помещается в поле целиком при масштабе $label (прокрутка внутри поля)',
          );
          // все 12 символов в ячейках (поле под ними невидимое, но его текст не должен прокручиваться: проверено выше)
          expect(
            codeCellChars(
              tester.widget<TextField>(find.byType(TextField)).controller!.text,
            ),
            hasLength(12),
          );
          await tester.ensureVisible(find.byType(TextField));
          await e.pump(const Duration(milliseconds: 300));
          await shot('01a_code_fake_typed_$label');
          await e.typeCode('');
          await tester.ensureVisible(find.text(_codeTitle));
          await e.settle();
        }

        // ---- 2. вводим код (на этом экране снимков нет), «Войти»
        e.stage('2 ввод кода и вход');
        await setScale(_scaleMode == 'max' ? null : 1.0);
        await e.typeCode(code);
        final typed = tester
            .widget<TextField>(find.byType(TextField))
            .controller!
            .text;
        expect(
          RegExp(r'^[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$').hasMatch(typed),
          isTrue,
          reason: 'поле показывает код в виде XXXX-XXXX-XXXX',
        );
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNotNull,
          reason: '«Войти» доступна с кодом',
        );
        // Первый вход (8В): создание кода, повтор, предложение Face ID, приветствие с именем из кода («Алексей», run_all.sh выдаёт код
        // с --first-name), «Обзор». Экраны кода и предложения снимаются без движения (от прогона к прогону они одинаковы: `10_*`,
        // `11_*`, `12_*` это эталоны слоя 4, остальные только для просмотра); приветствие идёт настоящей шкалой (анимации включаются
        // на него): снимки на 0,8 с, 1,8 с и 3 с, схлопывание на 25, 60 и 97%. Face ID в сквозных слоях заменён отказом («Не сейчас»),
        // дальше вход клавиатурой кода (Face ID проверяет слой 3).
        final firstLabel = labels.first.$2;
        await e.tapLogin();
        await e.awaitCreatePin();
        await shot('10_create_pin_$firstLabel');
        await e.tapPin('12345');
        await e.pumpUntil(find.text(pinTooSimpleText));
        await shot('10a_create_pin_too_simple_$firstLabel');
        await e.tapPin(demoPin);
        await e.pumpUntil(find.text(pinConfirmTitle));
        await shot('11_confirm_pin_$firstLabel');
        await e.tapPin(demoOtherPin);
        await e.pumpUntil(find.text(pinMismatchText));
        await shot('11a_confirm_pin_mismatch_$firstLabel');
        await e.pumpUntil(find.text(pinCreateTitle));
        await e.tapPin(demoPin);
        await e.pumpUntil(find.text(pinConfirmTitle));
        await e.tapPin(demoPin);
        try {
          await e.answerFaceIdOffer(
            enable: false,
            required: true,
            at: () async {
              await shot('12_faceid_offer_$firstLabel');
              await e.motionOn();
            },
          );
          await e.finishFirstGreeting(
            moments: {
              0.8: () => shot('02a_greeting_0.8s_$firstLabel'),
              1.8: () => shot('02b_greeting_1.8s_$firstLabel'),
              3.0: () => shot('02c_greeting_3.0s_$firstLabel'),
            },
            // фон сжимается в карточку «Обзора»: кадры на 25%, 60% и перед самым концом (накладка уходит на 100%)
            collapseMoments: {
              0.25: () => shotNow('02d_welcome_collapse_25_$firstLabel'),
              0.6: () => shotNow('02e_welcome_collapse_60_$firstLabel'),
              0.97: () => shotNow('02f_welcome_collapse_100_$firstLabel'),
            },
          );
        } finally {
          await e.motionOff();
        }
        await e.pumpUntilCard();
        await expectOverviewText(main, 'главный текст после входа');
        await e.settle();

        // ---- 3. «Обзор» на каждом масштабе
        e.stage('3 Обзор');
        for (final (scale, label) in labels) {
          await setScale(scale);
          await walkOverview(label);
        }

        // ---- 4. pull-to-refresh (один раз; данные те же, ошибок нет)
        e.stage('4 pull-to-refresh');
        await setScale(_scaleMode == 'max' ? null : 1.0);
        await jumpTo(0);
        await tester.fling(
          find.byType(ListView).first,
          const Offset(0, 400),
          1000,
        );
        await e.settle();
        expect(tester.takeException(), isNull);
        await expectOverviewText(
          main,
          'после обновления главный текст на месте',
        );
        expect(
          find.text(retryLabel),
          findsNothing,
          reason: 'после обновления нет ошибки секции',
        );

        // ---- 4a. оболочка: вкладки «Обзор» · «Сроки» · «Ещё», «Сроки» против эталона с сервера, «Ещё», возврат без новых запросов
        e.stage('4a оболочка и Сроки');
        const monthNames = [
          'января',
          'февраля',
          'марта',
          'апреля',
          'мая',
          'июня',
          'июля',
          'августа',
          'сентября',
          'октября',
          'ноября',
          'декабря',
        ];
        String refDate(String iso, String asOfIso) {
          final d = iso.split('-').map(int.parse).toList();
          final sameYear = iso.substring(0, 4) == asOfIso.substring(0, 4);
          final day = '${d[2]}\u00A0${monthNames[d[1] - 1]}';
          return sameYear ? day : '$day\u00A0${d[0]}';
        }

        String refDays(int days) {
          if (days == 0) return 'сегодня';
          final lastTwo = days % 100, last = days % 10;
          final word = (last == 1 && lastTwo != 11)
              ? 'день'
              : (last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14))
              ? 'дня'
              : 'дней';
          return 'через $days $word';
        }

        Finder nav(String label) => find.byKey(Key('nav-$label'));

        Future<void> openTab(String label) async {
          await tester.tap(nav(label));
          await e.settle();
          expect(tester.takeException(), isNull);
        }

        TextStyle navStyle(String label) => tester
            .widget<Text>(
              find.descendant(of: nav(label), matching: find.byType(Text)),
            )
            .style!;

        // ---- «Графики»: эталон (числа остатка и доходов/расходов из независимого расчёта chartref, тексты под графиками из
        // ответов API, которые приложение показывает как есть), признаки «есть что рисовать» по остальным метрикам
        final chartBalanceRef = (charts['balance'] as List)
            .cast<Map<String, dynamic>>();
        final chartFlowRef = (charts['cashflow'] as List)
            .cast<Map<String, dynamic>>();
        final chartTexts = (charts['texts'] as Map).cast<String, String>();
        final chartHas = (charts['has_values'] as Map).cast<String, bool>();
        final chartAsOf = CalendarDate.tryParse(charts['as_of'] as String)!;
        const chartIds = [
          'balance',
          'income-expenses',
          'profit',
          'expenses',
          'receivables',
          'payments',
        ];
        const chartTitleOf = {
          'balance': balanceCardTitle,
          'income-expenses': incomeExpensesCardTitle,
          'profit': profitCardTitle,
          'expenses': expensesCardTitle,
          'receivables': receivablesCardTitle,
          'payments': paymentsCardTitle,
        };
        const chartTextKey = {
          'balance': 'balance',
          'income-expenses': 'cashflow',
          'profit': 'cashflow',
          'expenses': 'expenses',
          'receivables': 'receivables',
          'payments': 'payments',
        };
        // за вход: открытие вкладки — по запросу на каждую из пяти метрик, переключение периода — по два (остаток и поток)
        const chartSwitchesPerLogin = 2;
        var chartsVisited = false;
        // единственный новый запрос деталей на вход: расходы за прошлый месяц (period=last_month)
        const chartDetailRequestsFirstTour = 1;

        // Чтение карточек «Графиков» только через ChartReader: он сначала показывает ту карточку, из которой читает (список ленивый).
        final chartView = ChartReader(tester, e.settle);

        double currentScale() =>
            MediaQuery.textScalerOf(tester.element(find.byType(Scaffold).first))
                .scale(10) /
            10;

        // ---- выбор точки пальцем: тексты строки над графиком ждём по независимому эталону (остаток, доходы, расходы, прибыль:
        // chartref; недели платежей: ответ API), а не по данным приложения
        String refPointMonth(Map<String, dynamic> r, String body) =>
            monthPointText(
              r['key'] as String,
              body,
              partial: r['partial'] as bool,
            );
        final paymentsWeeks = ((charts['payments'] as Map)['weeks'] as List)
            .cast<Map<String, dynamic>>();
        List<String> expectedPointTexts(String id) => switch (id) {
          'balance' => [
            for (final r in chartBalanceRef)
              refPointMonth(r, balancePointBody(r['value_kopecks'] as int?)),
          ],
          'income-expenses' => [
            for (final r in chartFlowRef)
              refPointMonth(
                r,
                incomeExpensePointBody(
                  r['income_kopecks'] as int?,
                  r['expense_kopecks'] as int?,
                ),
              ),
          ],
          'profit' => [
            for (final r in chartFlowRef)
              refPointMonth(r, profitPointBody(r['profit_kopecks'] as int?)),
          ],
          _ => [
            for (final w in paymentsWeeks)
              weekPointText(
                CalendarDate.tryParse(w['from'] as String)!,
                CalendarDate.tryParse(w['to'] as String)!,
                w['amount'] as int,
                hasUnknown: (w['unknown'] as int) > 0,
              ),
          ],
        };

        /// Жесты на графиках главного экрана: нажатие на первую и последнюю точку, повтор снимает выбор, движение выбирает
        /// точку под пальцем. При масштабе больше 2,5 вместо графика список, выбирать нечего.
        Future<void> checkChartGestures(bool listMode) async {
          for (final id in [
            'balance',
            'income-expenses',
            'profit',
            'payments',
          ]) {
            expect(
              await chartView.hasChartArea(id),
              !listMode,
              reason: listMode
                  ? 'при крупном шрифте области выбора нет: «$id»'
                  : 'область выбора точки в «$id»',
            );
            if (listMode) continue;
            final texts = expectedPointTexts(id);
            final last = texts.length - 1;
            expect(
              await chartView.infoText(id),
              chartSelectHint,
              reason: 'до выбора подсказка: «$id»',
            );
            await chartView.tapPoint(id, 0);
            expect(
              await chartView.infoText(id),
              texts[0],
              reason: 'первая точка «$id»',
            );
            await chartView.tapPoint(id, last);
            expect(
              await chartView.infoText(id),
              texts[last],
              reason: 'последняя точка «$id»',
            );
            await chartView.tapPoint(id, last);
            expect(
              await chartView.infoText(id),
              chartSelectHint,
              reason: 'повторное нажатие снимает выбор «$id»',
            );
            await chartView.dragAcross(id, last, 0);
            expect(
              await chartView.infoText(id),
              texts[0],
              reason: 'движение выбирает точку под пальцем «$id»',
            );
            await chartView.tapPoint(id, 0);
            expect(
              await chartView.infoText(id),
              chartSelectHint,
              reason: 'выбор снят «$id»',
            );
            expect(tester.takeException(), isNull);
          }
        }

        /// Проход по «Графикам» сверху вниз: загрузка, «Данные на …», рисование (при крупном шрифте список значений), числа
        /// против независимого расчёта, раскладка на каждой остановке, снимки, возврат наверх.
        Future<void> walkCharts(String label) async {
          // ждём по состоянию Cubit (после обхода деталей список прокручен, и верх списка не построен), затем наверх через помощник
          await waitChartsLoaded(e, tester);
          await chartView.top();
          final listMode = currentScale() > 2.5;
          expect(
            chartHas.values.every((v) => v),
            isTrue,
            reason: 'эталон: у метрики графиков нет данных, проверять нечего',
          );
          expect(
            chartBalanceRef.length,
            6,
            reason: 'эталон остатка: 6 месяцев',
          );
          expect(chartFlowRef.length, 6, reason: 'эталон потока: 6 месяцев');
          final balanceNow = chartBalanceRef.last['value_kopecks'] as int;
          final profitNow = chartFlowRef.last['profit_kopecks'] as int;

          // верх: заголовок, подпись «Данные на …», переключатель периода; шесть карточек в порядке макета (чтение только через помощник)
          await chartView.expectTitle();
          expect(
            await chartView.asOfText(),
            chartsAsOfText(chartAsOf),
            reason: 'подпись «Данные на …» против эталона',
          );
          await chartView.expectPeriodButtons(selected: 6);
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          await shot('04d_charts_top_$label');

          // карточки сверху вниз
          final ys = <double>[];
          for (final id in chartIds) {
            ys.add(await chartView.topOffset(id));
            await chartView.expectIn(
              id,
              find.text(chartTitleOf[id]!),
              findsOneWidget,
              reason: 'заголовок карточки «$id»',
            );
            await chartView.expectIn(
              id,
              find.text(retryLabel),
              findsNothing,
              reason: 'у карточки «$id» нет ошибки',
            );
            await chartView.expectIn(
              id,
              find.text(loadingLabel),
              findsNothing,
              reason: 'карточка «$id» дозагрузилась',
            );
            await chartView.expectIn(
              id,
              find.text(chartTexts[chartTextKey[id]]!),
              findsOneWidget,
              reason: 'строка сервера под графиком «$id» как есть',
            );
            final shown = switch (id) {
              'balance' || 'profit' => (
                line: !listMode,
                bars: false,
                strip: false,
                rows: listMode,
              ),
              'income-expenses' || 'payments' => (
                line: false,
                bars: !listMode,
                strip: false,
                rows: listMode,
              ),
              _ => (line: false, bars: false, strip: true, rows: false),
            };
            Matcher one(bool present) =>
                present ? findsOneWidget : findsNothing;
            await chartView.expectIn(
              id,
              find.byType(LineChartView),
              one(shown.line),
              reason: 'линия «$id»',
            );
            await chartView.expectIn(
              id,
              find.byType(BarChartView),
              one(shown.bars),
              reason: 'столбцы «$id»',
            );
            await chartView.expectIn(
              id,
              find.byType(SegmentedBar),
              one(shown.strip),
              reason: 'полоса «$id»',
            );
            await chartView.expectIn(
              id,
              find.byType(ValueRows),
              one(shown.rows),
              reason: 'список значений «$id»',
            );
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, width);
          }
          for (var i = 1; i < ys.length; i++) {
            expect(
              ys[i] > ys[i - 1],
              isTrue,
              reason: 'порядок карточек не как в макете',
            );
          }

          // числа против независимого расчёта: крупные числа остатка и прибыли последнего месяца
          await chartView.expectIn(
            'balance',
            find.text(formatKopecks(balanceNow)),
            listMode ? findsWidgets : findsOneWidget,
            reason: 'остаток на as_of против эталона',
          );
          await chartView.expectIn(
            'profit',
            find.text(formatKopecks(profitNow)),
            findsOneWidget,
            reason: 'прибыль последнего месяца против эталона',
          );
          if (!listMode) {
            // ряд, переданный рисованию, равен эталону по каждому месяцу
            expect((await chartView.widget<LineChartView>('balance')).values, [
              for (final r in chartBalanceRef) r['value_kopecks'],
            ], reason: 'ряд остатка по месяцам против эталона');
            expect((await chartView.widget<LineChartView>('profit')).values, [
              for (final r in chartFlowRef) r['profit_kopecks'],
            ], reason: 'ряд прибыли по месяцам против эталона');
            final groups = (await chartView.widget<BarChartView>(
              'income-expenses',
            )).groups;
            expect(groups.length, 6);
            for (var i = 0; i < 6; i++) {
              expect(groups[i].values, [
                chartFlowRef[i]['income_kopecks'],
                chartFlowRef[i]['expense_kopecks'],
              ], reason: 'доходы и расходы месяца ${i + 1} против эталона');
              expect(
                groups[i].partial,
                chartFlowRef[i]['partial'],
                reason: 'признак неполного месяца ${i + 1}',
              );
            }
          } else {
            // список значений: каждая строка месяца с числами из независимого расчёта
            String monthLabel(Map<String, dynamic> r) =>
                monthYearText(r['key'] as String) +
                ((r['partial'] as bool) ? partialSuffix : '');
            for (final r in chartBalanceRef) {
              await chartView.expectRow('balance', monthLabel(r), [
                formatKopecks(r['value_kopecks'] as int),
              ], reason: 'остаток месяца ${r['key']} против эталона');
            }
            for (final id in ['income-expenses', 'profit']) {
              for (final r in chartFlowRef) {
                await chartView.expectRow(id, monthLabel(r), [
                  '$incomeLegend: ${formatKopecks(r['income_kopecks'] as int)}',
                  '$expenseLegend: ${formatKopecks(r['expense_kopecks'] as int)}',
                  '$profitCardTitle: ${formatKopecks(r['profit_kopecks'] as int)}',
                ], reason: 'строка месяца ${r['key']} в «$id» против эталона');
              }
            }
          }

          // пометка «Шкала не с нуля»: по ряду из эталона (независимо от ответа приложения) решается, усечена ли ось остатка;
          // у прибыли ось всегда с нуля (пометки нет), при крупном шрифте оси нет вовсе
          final balanceTruncated = axisIsTruncated(
            lineTicks([
              for (final r in chartBalanceRef) r['value_kopecks'] as int?,
            ]),
          );
          await chartView.expectIn(
            'balance',
            find.text(axisNotZeroNote),
            !listMode && balanceTruncated ? findsOneWidget : findsNothing,
            reason: 'пометка «Шкала не с нуля» у остатка',
          );
          await chartView.expectIn(
            'profit',
            find.text(axisNotZeroNote),
            findsNothing,
            reason: 'у прибыли ось с нуля, пометки нет',
          );

          await checkChartGestures(listMode);

          // низ: последняя карточка целиком над панелью вкладок
          final paymentsBottom = await chartView.lastBottomAtEnd();
          final barTop = tester.getRect(find.byType(AppNavBar)).top;
          expect(
            paymentsBottom <= barTop + 0.5,
            isTrue,
            reason: 'низ карточки платежей под панелью вкладок',
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          await shot('04d_charts_bottom_$label');
          // возврат прокрутки наверх: «Данные на …» снова на экране
          await chartView.top();
          expect(position().pixels, 0);
          expect(await chartView.asOfText(), isNotNull);
        }

        /// Переключатель периода: список «3 / 6 / 12 мес». Данные меняются без ошибок, подпись «Данные на …» и последний месяц те же.
        Future<void> switchChartsPeriod(int months) async {
          // выбранная точка при смене периода сбрасывается: выбираем до смены, проверяем после загрузки
          final canSelect = currentScale() <= 2.5;
          if (canSelect) await chartView.tapPoint('balance', 1);
          await chartView.tapPeriod(months);
          await waitChartsLoaded(e, tester);
          if (canSelect) {
            expect(
              await chartView.infoText('balance'),
              chartSelectHint,
              reason: 'после смены периода выбор точки сброшен',
            );
          }
          await chartView.expectPeriodButtons(selected: months);
          expect(find.text(retryLabel), findsNothing);
          expect(await chartView.asOfText(), chartsAsOfText(chartAsOf));
          for (final id in ['balance', 'income-expenses', 'profit']) {
            expect(
              await chartView.points(id),
              months,
              reason: 'точек в карточке «$id» при периоде $months мес',
            );
          }
          await chartView.expectIn(
            'balance',
            find.text(
              formatKopecks(chartBalanceRef.last['value_kopecks'] as int),
            ),
            findsWidgets,
            reason: 'остаток на as_of не зависит от периода',
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          await jumpTo(0);
        }

        // ---- Детали «Графиков» (макеты 2–5): заход в каждую, таблица значений, график, возврат. Читать только через DetailReader
        // (он сначала показывает нужный элемент: деталь тоже ленивый список). Данные те же Cubit: открытие детали запросов не даёт,
        // единственный новый запрос на вход — «прошлый месяц» расходов.
        final detailView = DetailReader(tester, e.settle, e.pump, chartView);
        var detailsToured = false;
        const detailTitleOf = {
          'balance': balanceCardTitle,
          'expenses': expensesCardTitle,
          'payments': paymentsCardTitle,
          'profit': profitCardTitle,
        };
        final expensesRef = (charts['expenses'] as Map).cast<String, dynamic>();
        final paymentsRef = (charts['payments'] as Map).cast<String, dynamic>();

        String refMonthLabel(Map<String, dynamic> r) =>
            monthYearText(r['key'] as String) +
            ((r['partial'] as bool) ? partialSuffix : '');
        String refDayRange(String from, String to) =>
            '${formatDayMonth(CalendarDate.tryParse(from)!)} — ${formatDayMonth(CalendarDate.tryParse(to)!)}';
        String refChange(int change, int? bps) =>
            '$expensesChangeLabel: ${formatSignedKopecks(change)}${bps == null ? '' : ' (${formatSignedPercentBps(bps)})'}';

        Future<void> checkBalanceDetail(bool listMode) async {
          expect(
            chartBalanceRef.length,
            6,
            reason: 'эталон остатка: 6 месяцев',
          );
          for (var i = 0; i < chartBalanceRef.length; i++) {
            final r = chartBalanceRef[i];
            await detailView.expectRow(
              i,
              [refMonthLabel(r), formatKopecks(r['value_kopecks'] as int)],
              reason:
                  'строка месяца ${r['key']} в детали остатка против эталона',
            );
          }
          expect(
            await detailView.hasLine(),
            !listMode,
            reason: listMode
                ? 'при крупном шрифте линии нет'
                : 'линия остатка в детали',
          );
          // та же пометка в детали: есть, если ось остатка по эталону усечена и график на экране
          await detailView.expectAxisNote(
            present:
                !listMode &&
                axisIsTruncated(
                  lineTicks([
                    for (final r in chartBalanceRef) r['value_kopecks'] as int?,
                  ]),
                ),
          );
          if (!listMode) {
            final texts = expectedPointTexts('balance');
            expect(
              await detailView.infoText(),
              chartSelectHint,
              reason: 'деталь остатка: до выбора подсказка',
            );
            await detailView.tapPoint(0);
            expect(
              await detailView.infoText(),
              texts.first,
              reason: 'деталь остатка: первая точка',
            );
            await detailView.tapPoint(texts.length - 1);
            expect(
              await detailView.infoText(),
              texts.last,
              reason: 'деталь остатка: последняя точка',
            );
            await detailView.dragAcross(texts.length - 1, 0);
            expect(
              await detailView.infoText(),
              texts.first,
              reason: 'деталь остатка: движение',
            );
            await detailView.tapPoint(0);
            expect(
              await detailView.infoText(),
              chartSelectHint,
              reason: 'деталь остатка: повтор снимает выбор',
            );
            expect(
              await detailView.lineValues(),
              [for (final r in chartBalanceRef) r['value_kopecks']],
              reason: 'ряд остатка в детали: число точек равно периоду, значения против эталона',
            );
          }
        }

        Future<void> checkProfitDetail(bool listMode) async {
          expect(chartFlowRef.length, 6, reason: 'эталон потока: 6 месяцев');
          for (var i = 0; i < chartFlowRef.length; i++) {
            final r = chartFlowRef[i];
            await detailView.expectRow(
              i,
              [refMonthLabel(r), formatKopecks(r['profit_kopecks'] as int)],
              reason:
                  'строка месяца ${r['key']} в детали прибыли против эталона',
            );
          }
          expect(
            await detailView.hasLine(),
            !listMode,
            reason: listMode
                ? 'при крупном шрифте линии нет'
                : 'линия прибыли в детали',
          );
          // ось прибыли всегда с нуля: пометки «Шкала не с нуля» нет
          await detailView.expectAxisNote(present: false);
          if (!listMode) {
            final texts = expectedPointTexts('profit');
            expect(
              await detailView.infoText(),
              chartSelectHint,
              reason: 'деталь прибыли: до выбора подсказка',
            );
            await detailView.tapPoint(0);
            expect(
              await detailView.infoText(),
              texts.first,
              reason: 'деталь прибыли: первая точка',
            );
            await detailView.tapPoint(texts.length - 1);
            expect(
              await detailView.infoText(),
              texts.last,
              reason: 'деталь прибыли: последняя точка',
            );
            await detailView.dragAcross(texts.length - 1, 0);
            expect(
              await detailView.infoText(),
              texts.first,
              reason: 'деталь прибыли: движение',
            );
            await detailView.tapPoint(0);
            expect(
              await detailView.infoText(),
              chartSelectHint,
              reason: 'деталь прибыли: повтор снимает выбор',
            );
            expect(await detailView.lineValues(), [
              for (final r in chartFlowRef) r['profit_kopecks'],
            ], reason: 'ряд прибыли в детали против эталона');
          }
        }

        // «прошлый месяц» расходов грузится один раз на вход, в первый раз, когда его выбрали (в обходе деталей «Графиков» или раньше,
        // если на «Обзоре» нашлась находка по статье расходов)
        var expensesLastMonthLoaded = false;

        Future<void> checkExpensesDetail() async {
          final items = (expensesRef['items'] as List)
              .cast<Map<String, dynamic>>();
          expect(items, isNotEmpty, reason: 'эталон: статей расходов нет');
          Future<void> rows() async {
            for (var i = 0; i < items.length; i++) {
              final it = items[i];
              await detailView.expectRow(i, [
                (it['other'] as bool)
                    ? otherCategoriesName
                    : it['category'] as String,
                formatKopecks(it['amount'] as int),
                '$expensesShareLabel: ${formatPercentBps(it['share_bps'] as int)}',
                '$expensesWasLabel: ${formatKopecks(it['previous'] as int)}',
                refChange(it['change'] as int, it['change_bps'] as int?),
              ], reason: 'строка статьи $i в детали расходов против ответа API');
            }
          }

          expect(
            await detailView.monthChosen(last: false),
            isTrue,
            reason: 'по умолчанию выбран этот месяц',
          );
          await rows();
          final previous = expensesRef['previous'] as Map<String, dynamic>?;
          if (previous != null) {
            await detailView.expectKeyed('previous', [
              formatKopecks(previous['total'] as int),
              refChange(
                previous['change'] as int,
                previous['change_bps'] as int?,
              ),
            ], reason: 'сравнение с прошлым периодом против ответа API');
          }
          // «прошлый месяц»: одна загрузка на вход (её считает обход), повторный выбор запросов не даёт
          await detailView.chooseMonth(last: true);
          expensesLastMonthLoaded = true;
          expect(
            await detailView.monthChosen(last: true),
            isTrue,
            reason: 'выбран прошлый месяц',
          );
          await detailView.expectKeyed(
            'row-0',
            const [],
            reason: 'у прошлого месяца есть статьи',
          );
          await detailView.chooseMonth(last: false);
          expect(
            await detailView.monthChosen(last: false),
            isTrue,
            reason: 'снова этот месяц',
          );
          await rows();
        }

        /// Корзины «Кто должен» со списками должников (с 2026-11-14): каждая непустая корзина нажимается (шеврон, подсказка), внутри
        /// итог и должники против независимого расчёта по генератору (`chartref`): имя, сумма, срок, просрочка, «ещё»; «назад»
        /// возвращает на «Кто должен» (подпись «Кто должен», панели вкладок нет). Каждое открытие — ровно один запрос списка.
        /// Вызывается только из обхода деталей «Графиков» (не из подробностей «Обзора»), на каждом масштабе.
        final debts = DebtsReader(e);
        final debtRefs = (ref['debts'] as Map)
            .cast<String, Map<String, dynamic>>();
        final customers = debtRefs['customers']!;
        final suppliers = debtRefs['suppliers']!;
        final buyerItems = referenceItems(customers);
        final supplierItems = referenceItems(suppliers);
        final selectedBuyer = buyerItems.first;
        final buyerName = selectedBuyer['name'] as String;
        final byName = [
          ...buyerItems,
        ]..sort((a, b) => (a['name'] as String).compareTo(b['name'] as String));
        final overdueBuyers = byName
            .where((i) => (i['days_overdue'] as int) > 0)
            .toList();

        Future<void> debtShot(String name, String label) async {
          expect(tester.takeException(), isNull);
          expectDebtsFrameNotClipped(tester, width);
          await shot('04g_debts_${name}_$label');
        }

        Future<void> chooseDebtOption(String key) async {
          await debts.tap(debts.key(key));
          await debts.waitList();
          expect(debtOptionSelected(tester, debts.key(key)), isTrue);
        }

        Future<void> walkChartDebts(String label) async {
          // Карточка «Кто должен» берёт те же корзины возраста счетов и те же суммы, что экран «Долги» покупателей (эталон `debts`).
          for (final bucket in referenceItems(customers, field: 'buckets')) {
            final amount = bucket['amount'] as int;
            if (amount == 0) continue;
            await chartView.expectIn(
              'receivables',
              find.byWidgetPredicate(
                (w) =>
                    w is LegendRow &&
                    w.label == agingBucketLabel(bucket['key'] as String) &&
                    w.value == formatKopecks(amount),
              ),
              findsOneWidget,
              reason: 'в превью корзина по возрасту счетов против эталона',
            );
          }
          await detailView.open('receivables');
          await debts.expectList(debtsBackCharts);
          await debtShot('customers', label);
          await debts.expectSummary(customers, charts['as_of'] as String);
          await debts.expectRows(buyerItems);
          await debts.show(debts.rows.first);
          await debtShot('customer_rows', label);
          await debts.tap(debts.key('side-suppliers'));
          await debts.waitList();
          await e.scrollTop();
          await debtShot('suppliers', label);
          await debts.expectSummary(suppliers, charts['as_of'] as String);
          await debts.expectRows(supplierItems);
          await debts.show(debts.rows.first);
          await debtShot('supplier_rows', label);
          await debts.tap(debts.key('debts-filters'));
          await debtShot('filters', label);
          // у демо-клиента авансов поставщикам нет, без них переключатель не показывается
          expect(debts.key('hide-advances'), findsNothing);
          await debts.show(debts.key('debts-filters-done'));
          await debtShot('filters_bottom', label);
          await debts.tap(debts.key('debts-filters-done'));

          await debts.tap(debts.key('side-customers'));
          await debts.waitList();
          await debts.show(debts.key('debts-search'));
          expectDebtsFrameNotClipped(tester, width);
          await debts.typeSearch(buyerName.toLowerCase());
          FocusManager.instance.primaryFocus?.unfocus();
          await e.pump(const Duration(milliseconds: 400));
          await debts.waitList();
          await debts.expectRows([selectedBuyer]);
          await debts.tap(debts.key('debts-search-clear'));
          await e.pump(const Duration(milliseconds: 400));
          await debts.waitList();
          await debts.expectRows(buyerItems);

          await debts.tap(debts.key('debts-filters'));
          await chooseDebtOption('sort-name');
          await debts.tap(debts.key('debts-filters-done'));
          await debts.expectRows(byName);
          await debts.tap(debts.key('debts-filters'));
          await chooseDebtOption('filter-overdue');
          await debts.tap(debts.key('debts-filters-done'));
          await debts.expectRows(overdueBuyers);

          await debts.tap(debts.row(buyerName));
          await debts.waitCard();
          await debtShot('card', label);
          await debts.expectDemoCard(selectedBuyer, customers);
          await debtShot('documents', label);

          expect(debts.key('card-term-change'), findsNothing);
          // Контрактный срок демо нельзя менять. Кадр листа использует готовые
          // варианты UI с тестовым выбором, без записи срока на сервер.
          await debts.show(debts.key('card-term'));
          final sheet = showTermSheet(
            tester.element(debts.key('card-term')),
            current: 14,
            title: cardTermSheetTitle,
            resetLabel: cardTermReset,
          );
          await e.settle();
          expect(find.text(cardTermSheetTitle), findsOneWidget);
          await debtShot('term_fixture', label);
          Navigator.of(tester.element(find.text(cardTermSheetTitle))).pop();
          await e.settle();
          expect(await sheet, isNull);

          await debts.back();
          await debts.waitList();
          await debts.expectRows(overdueBuyers);

          // Настройки хранятся на устройстве и должны быть исходными для следующего масштаба.
          try {
            await debts.tap(debts.key('debts-filters'));
            await chooseDebtOption('filter-all');
            await chooseDebtOption('sort-amount');
          } finally {
            await debts.tap(debts.key('debts-filters-done'));
          }
          await debts.back();
          await chartView.expectTitle();

          final chartsContext = tester.element(debts.key('charts-title'));
          unawaited(
            GoRouter.of(chartsContext)
                .push('/charts/receivables/overdue_31_60'),
          );
          await debts.expectList(debtsBackCharts);
          await debts.expectRows(
            buyerItems.where((i) => (i['days_overdue'] as int) > 0).toList(),
          );
          await debts.back();
          await chartView.expectTitle();
        }

        Future<void> checkPaymentsDetail(bool listMode) async {
          final weeks = (paymentsRef['weeks'] as List)
              .cast<Map<String, dynamic>>();
          expect(weeks.length, 5, reason: 'пять недель окна');
          expect(
            await detailView.subtitleText(),
            paymentsWindowText(
              CalendarDate.tryParse(paymentsRef['from'] as String)!,
              CalendarDate.tryParse(paymentsRef['to'] as String)!,
            ),
            reason: 'окно платежей в подзаголовке из ответа',
          );
          for (var i = 0; i < weeks.length; i++) {
            await detailView.expectRow(i, [
              refDayRange(weeks[i]['from'] as String, weeks[i]['to'] as String),
              formatKopecks(weeks[i]['amount'] as int),
              if ((weeks[i]['unknown'] as int) > 0) weekUnknownAmount,
            ], reason: 'неделя $i в детали платежей против ответа API');
          }
          final overdue = paymentsRef['overdue'] as int?;
          if (overdue != null) {
            await detailView.expectKeyed('overdue', [
              formatKopecks(overdue),
              countText(paymentsRef['overdue_count'] as int),
            ], reason: 'просроченные платежи отдельно');
          }
          final undated = paymentsRef['undated'] as int?;
          if (undated != null) {
            await detailView.expectKeyed('undated', [
              formatKopecks(undated),
              countText(paymentsRef['undated_count'] as int),
            ], reason: 'платежи без срока отдельно');
          }
          if ((paymentsRef['unknown_count'] as int) > 0) {
            await detailView.expectKeyed('unknown', [
              countText(paymentsRef['unknown_count'] as int),
            ], reason: 'сроки без суммы отдельно');
          }
          expect(
            await detailView.hasBars(),
            !listMode,
            reason: listMode
                ? 'при крупном шрифте столбцов нет'
                : 'столбцы платежей в детали',
          );
          if (!listMode) {
            final texts = expectedPointTexts('payments');
            expect(
              await detailView.infoText(),
              chartSelectHint,
              reason: 'деталь платежей: до выбора подсказка',
            );
            await detailView.tapPoint(0);
            expect(
              await detailView.infoText(),
              texts.first,
              reason: 'деталь платежей: первая неделя',
            );
            await detailView.tapPoint(texts.length - 1);
            expect(
              await detailView.infoText(),
              texts.last,
              reason: 'деталь платежей: последняя неделя',
            );
            await detailView.tapPoint(texts.length - 1);
            expect(
              await detailView.infoText(),
              chartSelectHint,
              reason: 'деталь платежей: повтор снимает выбор',
            );
            expect(
              [for (final g in await detailView.barGroups()) g.values.single],
              [for (final w in weeks) w['amount']],
              reason: 'столбцы платежей против ответа API',
            );
          }
        }

        /// Тело детали [id] против эталона (для обхода деталей «Графиков» и для подробностей, открытых с «Обзора»: экраны те же).
        Future<void> checkDetailBody(String id, bool listMode) async {
          switch (id) {
            case 'balance':
              await checkBalanceDetail(listMode);
            case 'expenses':
              await checkExpensesDetail();
            case 'payments':
              await checkPaymentsDetail(listMode);
            case 'profit':
              await checkProfitDetail(listMode);
            default:
              fail('нет проверки тела детали «$id»');
          }
        }

        /// Обход деталей: на каждой заголовок, отсутствие панели вкладок, таблица и график против эталона, раскладка, снимки сверху и
        /// снизу, возврат кнопкой «назад» (панель на месте, деталь ушла).
        Future<void> walkChartDetails(String label) async {
          final listMode = currentScale() > 2.5;
          for (final id in chartDetailIds) {
            await detailView.open(id);
            expect(
              find.byType(AppNavBar),
              findsNothing,
              reason: 'на детали «$id» панели вкладок нет',
            );
            expect(
              await detailView.titleText(),
              detailTitleOf[id],
              reason: 'заголовок детали «$id»',
            );
            if (id != 'payments') {
              expect(
                await detailView.subtitleText(),
                chartsAsOfText(chartAsOf),
                reason: '«Данные на …» в детали «$id» против эталона',
              );
            }
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, width);
            await shot('04e_chart_detail_${id}_top_$label');
            expect(
              await detailView.backLabelText(),
              anyOf(chartsTitle, detailBackShortLabel),
              reason:
                  'деталь «$id» из «Графиков»: кнопка «назад» называет «Графики»',
            );
            await checkDetailBody(id, listMode);
            await detailView.bottom();
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, width);
            await shot('04e_chart_detail_${id}_bottom_$label');
            await detailView.back();
          }
        }

        // ---- «Обзор» нажимаемый (решение владельца 2026-11-14): карточка «Главное сегодня» ведёт по правилу флага, «Остаток денег» на
        // «Деньги на счёте». Ожидаемая деталь берётся из `rule` эталона по таблице, записанной здесь (не из кода приложения).
        const ruleDetail = {
          'receivable_overdue': 'receivables',
          'cash_gap_30d': 'payments',
          'runway': 'balance',
          'profit_decline': 'profit',
          'category_change': 'expenses',
        };
        // деталь → метрика, запрос которой она создаёт (ключи chartRequestCounts)
        const detailMetric = {
          'balance': 'balance',
          'profit': 'cashflow',
          'expenses': 'expenses',
          'payments': 'payments',
        };
        final ruleOfInsight = (insight['rule'] ?? '') as String;
        final insightDetail = ruleDetail[ruleOfInsight];
        var overviewOpened = false;

        Future<void> openFromOverview(
          Finder card,
          String id,
          String label,
          String shotName,
        ) async {
          final listMode = currentScale() > 2.5;
          // карточка целиком нажимается, а на максимальном шрифте может быть выше окна: центр лежал бы вне экрана. Нажатие у
          // верхнего левого угла (внутри карточки, на её полях) попадает в карточку при любом масштабе
          await tester.tapAt(tester.getTopLeft(card) + const Offset(24, 24));
          await e.settle();
          if (id == 'receivables') {
            await debts.expectList(debtsBackOverview);
            debts.expectRoute('/home/receivables');
            await debts.expectSummary(customers, charts['as_of'] as String);
            await debts.back(route: '/home');
            return;
          }
          await detailView.expectOpened();
          expect(
            await detailView.titleText(),
            detailTitleOf[id] ?? profitCardTitle,
            reason: 'деталь, открытая с «Обзора»: заголовок',
          );
          expect(
            await detailView.backLabelText(),
            anyOf(overviewTitle, detailBackShortLabel),
            reason: 'деталь с «Обзора»: кнопка «назад» называет «Обзор»',
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          await shot('${shotName}_top_$label');
          await checkDetailBody(id, listMode);
          await detailView.bottom();
          expectNothingClipped(tester, width);
          await shot('${shotName}_bottom_$label');
          await detailView.back();
          expect(
            find.byKey(const Key('overview-title')).evaluate().isNotEmpty ||
                find.byKey(const Key('insight-card')).evaluate().isNotEmpty ||
                find.byKey(const Key('balance-card')).evaluate().isNotEmpty,
            isTrue,
            reason: 'после «назад» снова «Обзор»',
          );
        }

        Future<void> walkOverviewOpen(String label) async {
          final before = await chartRequestCounts(e.requestCount);
          await jumpTo(0);
          final insightCard = find.byKey(const Key('insight-card'));
          // «Главное сегодня» стоит ниже карточки компании и плашки: на крупном шрифте (2.0, максимальный) за краем первого экрана и не
          // построена. Докрутка до неё и вывод на экран (нажатие идёт по её полю), положение запоминается для проверки после «назад».
          await e.revealInList(
            insightCard,
            name: 'карточка «Главное сегодня» на «Обзоре»',
          );
          await Scrollable.ensureVisible(
            tester.element(insightCard),
            alignment: 0.3,
            duration: Duration.zero,
          );
          await e.settle();
          final atInsightCard = position().pixels;
          final chevron = find.descendant(
            of: insightCard,
            matching: find.byIcon(Icons.chevron_right_rounded),
          );
          if (insightDetail == null) {
            // у правила нет подробностей (например, сезонное предупреждение): ни шеврона, ни перехода
            expect(
              chevron,
              findsNothing,
              reason: 'правило «$ruleOfInsight» без подробностей: шеврона нет',
            );
            await tester.tap(insightCard);
            await e.settle();
            detailView.expectClosed();
          } else {
            expect(
              chevron,
              findsOneWidget,
              reason: 'карточка по правилу «$ruleOfInsight» нажимается',
            );
            await openFromOverview(
              insightCard,
              insightDetail,
              label,
              '02a_overview_to_$insightDetail',
            );
            expect(
              position().pixels,
              atInsightCard,
              reason: 'прокрутка «Обзора» после «назад» сохранилась',
            );
          }
          // «Остаток денег»: докрутка (в списке он после блока «Также отмечено»), нажатие, возврат на то же место
          final balanceCard = find.byKey(const Key('balance-card'));
          await tester.scrollUntilVisible(
            balanceCard,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await Scrollable.ensureVisible(
            tester.element(balanceCard),
            alignment: 0.3,
            duration: Duration.zero,
          );
          await e.settle();
          final scrolled = position().pixels;
          await openFromOverview(
            balanceCard,
            'balance',
            label,
            '02b_overview_to_balance',
          );
          expect(
            position().pixels,
            scrolled,
            reason: 'прокрутка «Обзора» после «назад» сохранилась',
          );
          await jumpTo(0);
          // плитка «на счёте» карточки компании ведёт на те же «Деньги на счёте»; повторный заход запросов не даёт
          await openFromOverview(
            find.byKey(const Key('hero-tile-balance')),
            'balance',
            label,
            '02h_overview_hero_to_balance',
          );
          await jumpTo(0);
          for (final (tile, side, data) in [
            ('overdue_receivables', 'customers', customers),
            ('payables_due', 'suppliers', suppliers),
          ]) {
            final entry = debts.key('hero-tile-$tile');
            if (side == 'suppliers' && !await e.findInList(entry)) {
              progress(
                'INFO Долги: плитка поставщиков вне набора демо, проверяем её маршрут с «Обзора»',
              );
              await jumpTo(0);
              final context = tester.element(debts.key('overview-title'));
              GoRouter.of(context).go('/home/debts?side=suppliers');
              await e.settle();
            } else {
              await debts.tap(entry);
            }
            await debts.expectList(debtsBackOverview);
            debts.expectRoute(
              side == 'suppliers'
                  ? '/home/debts?side=suppliers'
                  : '/home/receivables',
            );
            await debts.expectSummary(data, charts['as_of'] as String);
            await debts.back(route: '/home');
            await jumpTo(0);
          }

          // запросы: Cubit создаётся лениво, на вход один запрос каждой метрики. Первый раз: остаток (карточка остатка) и метрика
          // детали по правилу; «прошлый месяц» расходов, если деталь расходов открыта. Повторно (другой масштаб): ничего.
          final after = await chartRequestCounts(e.requestCount);
          final expected = overviewOpened
              ? const <String, int>{}
              : {
                  'balance': 1,
                  if (detailMetric.containsKey(insightDetail))
                    detailMetric[insightDetail]!: 1,
                };
          if (!overviewOpened && insightDetail == 'expenses') {
            expected['expenses'] = 2; // этот месяц и «прошлый месяц» (деталь расходов выбирает его при проверке)
          }
          expect(
            chartCountsMismatch(before, after, expected),
            isNull,
            reason: overviewOpened
                ? 'повторный заход с «Обзора» запросов не даёт'
                : 'первый заход с «Обзора»: создаются только нужные Cubit, по одному запросу',
          );
          overviewOpened = true;
        }

        // ответы API демо-клиента с разбивкой по магазинам (после seeddemo --enrich): запускатель собирает их до слоя и сверяет связи до копейки
        final demoFacts = await DemoFacts.load(e.host.call);

        var chatAsked = false; // чат за текущий вход уже спрашивали (переписка живёт, пока открыта оболочка)

        Future<void> walkTabs(String label) async {
          await jumpTo(0);
          // панель: пять вкладок по порядку (Обзор, Графики, ИИ, Сроки, Ещё), выбрана «Обзор»; подписи целиком (не разорваны),
          // выбранная акцентом, «ИИ» выделена всегда
          for (final l in ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё']) {
            expect(nav(l), findsOneWidget, reason: 'вкладка «$l»');
            expect(
              tester.getSize(nav(l)).height >= 44,
              isTrue,
              reason: 'цель касания вкладки «$l» меньше 44',
            );
          }
          expect(
            navStyle('Обзор').color,
            paletteOf(tester).accent,
            reason: 'выбрана «Обзор»',
          );
          expect(navStyle('Сроки').color, isNot(paletteOf(tester).accent));
          expect(navStyle('Графики').color, isNot(paletteOf(tester).accent));
          expect(
            navStyle('ИИ').color,
            paletteOf(tester).accent,
            reason: 'центральная «ИИ» акцентная и без выбора',
          );

          // ---- «ИИ»: чат (этап 6). Первый заход за вход: пустой экран (эталон 16_), чип «Сколько на счетах?» и вопрос набором
          // «Кто мне должен»; числа ответов равны независимому расчёту по генератору демо-датасета (ответ сервера чата через
          // эти отчёты не считался). Второй заход за тот же вход (масштаб 2.0): переписка пережила смену вкладок, ещё один вопрос
          // набором. Запросов к чату: два на первый заход и один на второй (LAYER1_CHAT в run_all.sh).
          await openTab('ИИ');
          await pumpUntil(find.byKey(const Key('chat-screen')));
          final chatRef = ChatReference.fromCharts(charts);
          if (!chatAsked) {
            await e.expectChatEmpty(where: 'чат, первый заход, $label');
            e.expectChatNotClipped(width);
            await shot('16_chat_empty_$label');
            await e.chatTapChip(chatChipBalance);
            await e.expectChatBalanceAnswer(chatRef, where: 'чат, чип, $label');
            e.expectChatNotClipped(width);
            await shot('17_chat_answer_$label');
            await e.chatAsk(chatTypedReceivables);
            await e.expectChatReceivablesAnswer(
              chatRef,
              where: 'чат, вопрос набором, $label',
            );
            await shot('17a_chat_receivables_$label');
            chatAsked = true;
          } else {
            expect(
              e.chatGreeting,
              findsNothing,
              reason:
                  'чат, $label: переписка пережила смену вкладок, приветствия нет',
            );
            expect(
              e.chatReplyCount(),
              greaterThan(0),
              reason: 'чат, $label: ответы прежнего захода на месте',
            );
            await e.chatAsk(chatTypedBalance);
            await e.expectChatBalanceAnswer(
              chatRef,
              where: 'чат, второй заход, $label',
            );
            e.expectChatNotClipped(width);
            await shot('17_chat_answer_$label');
          }
          expect(tester.takeException(), isNull);
          await openTab('Обзор');
          expect(
            navStyle('Обзор').color,
            paletteOf(tester).accent,
            reason: 'после «ИИ» выбрана «Обзор»',
          );

          // ---- «Обзор» → подробности → назад (до «Графиков»: проверяет ленивое создание общих Cubit)
          await walkOverviewOpen(label);

          // ---- «Сроки»
          await openTab('Сроки');
          await pumpUntil(find.text(deadlinesSubtitle));
          expect(
            navStyle('Сроки').color,
            paletteOf(tester).accent,
            reason: 'выбрана «Сроки»',
          );
          final items = (deadlines['items'] as List)
              .cast<Map<String, dynamic>>();
          final asOf = deadlines['as_of'] as String;
          expect(
            items.isNotEmpty,
            isTrue,
            reason: 'эталон: сроков нет, проверять нечего',
          );
          if (items.isNotEmpty) {
            // первая карточка срока на максимальном шрифте может быть за краем первого экрана: ждём её с показом
            await e.pumpUntilShown([
              find.text(items.first['title'] as String),
            ], what: 'первый срок');
          }
          for (final item in items) {
            final title = item['title'] as String;
            await tester.scrollUntilVisible(
              find.text(title),
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await e.settle();
            final card = find
                .ancestor(
                  of: find.text(title),
                  matching: find.byType(MergeSemantics),
                )
                .first;
            final amount = item['amount_kopecks'];
            Finder inCard(String text) =>
                find.descendant(of: card, matching: find.text(text));
            expect(
              inCard(refDate(item['due_date'] as String, asOf)),
              findsOneWidget,
              reason: 'дата срока',
            );
            expect(
              inCard(refDays(item['days_until_due'] as int)),
              findsOneWidget,
              reason: 'дни до срока',
            );
            expect(
              inCard(
                amount == null
                    ? unknownAmountText
                    : formatKopecks(amount as int),
              ),
              findsOneWidget,
              reason: 'сумма срока против эталона',
            );
            expect(
              inCard(nearestLabel),
              (item['is_nearest'] as bool) ? findsOneWidget : findsNothing,
              reason: 'слово «Ближайший» только у ближайшего срока',
            );
          }
          // Плашка устаревших данных над списком: та же граница (старше трёх суток по Москве), что на «Обзоре»
          final deadlinesStale = isDataStale(
            CalendarDate.tryParse(asOf),
            const AppClock.system().moscowToday(),
          );
          await e.expectStaleNotice(
            stale: deadlinesStale,
            screen: 'Сроки',
            text: deadlinesStale
                ? staleDataText(CalendarDate.tryParse(asOf)!)
                : null,
          );
          if (deadlinesStale) {
            // первая карточка срока на максимальном шрифте может быть за краем первого экрана: сначала показ, потом сравнение
            final firstTitle = find.text(items.first['title'] as String);
            await e.expectNoticeAbove(firstTitle, name: 'первый срок');
          }
          await e.scrollTop();
          expect(
            find.text(retryLabel),
            findsNothing,
            reason: 'у «Сроков» нет ошибки',
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          await jumpTo(0);
          await shot('04a_deadlines_$label');

          // ---- «Графики»: первое открытие на вход грузит пять запросов (и по два на каждое переключение периода), возврат на
          // вкладку и переходы между вкладками запросов не добавляют (число считает хост по журналу сервера)
          final chartCountsBefore = await chartRequestCounts(e.requestCount);
          final preloadedByOverview = <String>{
            'balance',
            if (detailMetric.containsKey(insightDetail))
              detailMetric[insightDetail]!,
          };
          await openTab('Графики');
          expect(
            navStyle('Графики').color,
            paletteOf(tester).accent,
            reason: 'выбрана «Графики»',
          );
          await walkCharts(label);
          if (!chartsVisited) {
            await switchChartsPeriod(12);
            await switchChartsPeriod(6);
          }
          // ---- запросы графиков считаются по метрикам и по этапам (при расхождении названия метрик и числа, без значений)
          Future<Map<String, int>> chartCounts() =>
              chartRequestCounts(e.requestCount);
          void expectChartCounts(
            Map<String, int> before,
            Map<String, int> after,
            Map<String, int> expected,
            String stage,
          ) {
            final problem = chartCountsMismatch(before, after, expected);
            expect(problem, isNull, reason: stage);
          }

          // 1) вкладка: первое открытие на вход — по запросу на метрику и по два (остаток и поток) на каждое переключение периода;
          //    возврат на вкладку — 0
          final tabCounts = await chartCounts();
          expectChartCounts(
            chartCountsBefore,
            tabCounts,
            chartsVisited
                ? const {}
                : {
                    // остаток и (если открывали) метрика детали «Обзора» уже загружены: заново их вкладка не грузит
                    for (final m in [
                      'balance',
                      'cashflow',
                      'expenses',
                      'receivables',
                      'payments',
                    ])
                      m:
                          (preloadedByOverview.contains(m) ? 0 : 1) +
                          (m == 'balance' || m == 'cashflow'
                              ? chartSwitchesPerLogin
                              : 0),
                  },
            chartsVisited ? 'возврат на «Графики» не должен грузить заново' : 'первое открытие «Графиков»: по запросу на метрику и по два на переключение периода',
          );
          chartsVisited = true;

          // ---- детали «Графиков»: запросов нет, кроме одного «прошлого месяца» расходов на вход (при первом обходе)
          final lastMonthLoadedBeforeTour = expensesLastMonthLoaded;
          await walkChartDetails(label);
          await walkChartDebts(label);
          // 2) обход деталей: «прошлый месяц» расходов (period=last_month) грузится один раз на вход, остальное из загруженных Cubit.
          //    Этот запрос приходит ПОСЛЕ снимка вкладки, поэтому дальнейшие проверки сравнивают со снимком после обхода.
          final detailCounts = await chartCounts();
          expectChartCounts(
            tabCounts,
            detailCounts,
            {
              if (!(detailsToured || lastMonthLoadedBeforeTour))
                'expenses': chartDetailRequestsFirstTour,
            },
            detailsToured
                ? 'повторный обход: «прошлый месяц» не грузится заново'
                : 'первый обход деталей: «прошлый месяц» расходов, остальное из загруженных Cubit',
          );
          detailsToured = true;

          // ---- «Ещё»
          await debts.openMore();
          await debts.expectSummary(customers, charts['as_of'] as String);
          await debts.back(route: '/more');
          await e.scrollMoreTop();
          expect(
            navStyle('Ещё').color,
            paletteOf(tester).accent,
            reason: 'выбрана «Ещё»',
          );
          expect(find.text(moreTitle), findsWidgets);
          expect(
            find.text(me['name'] as String),
            findsOneWidget,
            reason: 'организация из /me',
          );
          final industry = (me['industry'] ?? '') as String;
          if (industry.isNotEmpty) {
            expect(find.text(industry), findsOneWidget, reason: 'сфера из /me');
          }
          expectNothingClipped(tester, width);
          await shot('04b_more_$label');
          // «Ещё» длинная (подписка, СБП, поддержка), список ленивый: на крупном шрифте «Выйти» не построена, пока до неё не
          // докрутили. Докрутка до строки; она целиком над панелью, область нажатия не меньше 44 pt, ничего не обрезано.
          await e.revealLogout();
          expect(find.text(logoutLabel), findsOneWidget);
          expect(find.byKey(const Key('logout')), findsOneWidget);
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          await shot('04c_more_bottom_$label');
          await e.scrollMoreTop();

          // ---- «Деньги» (с «Прогнозом» и «Движением денег») и «Настройки» («Скрывать суммы» на «Долгах»): те же шаги идут без симулятора
          // в test/integration_support/money_settings_driver_test.dart; числа прогноза проверены тестами сервера и виджетов
          final moneySettings = MoneySettingsDriver(
            tester,
            e.settle,
            width: width,
          );
          await moneySettings.walkMoney();
          await e.scrollMoreTop();
          await shot('04d_money_$label');
          await moneySettings.walkSettings();
          await e.scrollMoreTop();

          // ---- пакет правок интерфейса 2026-12-15: налоговый календарь (у демо есть налоговый профиль), строки «Ещё N» и «вверх» в «Долгах»,
          // закреплённая «назад»; плашка магазинов у демо есть (разбивка после seeddemo --enrich). Те же шаги без симулятора: test/integration_support/ui_pack_driver_test.dart
          // по решению владельца новые экраны проверяются только на масштабе 1.0 (крупный шрифт для них не делается)
          final uiPack = UiPackDriver(tester, e.settle, width: width);
          final normalScale = currentScale() < 1.05;
          if (normalScale) {
            await uiPack.walkCalendar();
            await e.scrollMoreTop();
            await shot('04e_tax_calendar_$label');
            await uiPack.walkDebtsMore();
            await e.scrollMoreTop();

            // ---- «Магазины», плашка на «Магазинах», карточка магазина, «Сотрудники», «Налоги» (у демо есть разбивка по магазинам после
            // seeddemo --enrich): подписи и суммы сверены с ответами API; те же шаги без симулятора: test/integration_support/stores_tax_driver_test.dart
            final storesTax = StoresTaxDriver(tester, e.settle, width: width);
            await storesTax.walkStores(demoFacts);
            await shot('04f_stores_$label');
            await storesTax.walkStoresFilter(demoFacts);
            await storesTax.walkStoreCard(demoFacts);
            await e.scrollMoreTop();
            await storesTax.walkEmployees(demoFacts);
            for (final n in storesTax.notes) {
              progress('OK Сотрудники, $label: $n');
            }
            storesTax.notes.clear();
            await e.scrollMoreTop();
            await shot('04g_employees_$label');
            await storesTax.walkTax(demoFacts);
            await e.scrollMoreTop();
            await shot('04h_tax_$label');
            await storesTax.walkTaxIgnoresStoreSelection(demoFacts);
            await e.scrollMoreTop();
          }

          // ---- возврат на «Обзор»: данные на месте, новых запросов нет (число запросов проверяет запускатель)
          await openTab('Обзор');
          await e.expectOverviewCard(
            findsOneWidget,
            reason: 'данные «Обзора» после возврата',
          );
          await expectOverviewText(
            main,
            'главный текст после возврата на «Обзор»',
          );
          // у демо-клиента есть разбивка по магазинам (seeddemo --enrich): плашка выбора на «Обзоре» обязательна
          await uiPack.walkStorePlate(expectPresent: true);
          // 3) после ухода с «Графиков» новых запросов нет: сравнение со снимком ПОСЛЕ обхода деталей (в нём уже есть «прошлый месяц»)
          // исключение по замыслу: смена набора магазинов перезагружает «Деньги по месяцам» (1 запрос) и расходы (2: этот и прошлый месяц) даже при
          // закрытых «Графиках» (`_reloadForStore`); смен набора в этом обходе столько, сколько сделали шаги выше, лишних запросов быть не должно
          final filterChanges =
              UiPackDriver.storePlateFilterChanges +
              (normalScale ? StoresTaxDriver.filterChanges : 0);
          expectChartCounts(
            detailCounts,
            await chartCounts(),
            {'cashflow': filterChanges, 'expenses': 2 * filterChanges},
            'после ухода с «Графиков» новых запросов графиков нет, кроме перезагрузки на каждую смену набора магазинов ($filterChanges)',
          );
        }

        for (final (scale, label) in labels) {
          await setScale(scale);
          Future<List<String>> debtRequests() async {
            final answer = await e.host.call('debt_requests');
            return answer.split(' ').skip(1).toList();
          }

          final before = await debtRequests();
          await walkTabs(label);
          final after = await debtRequests();
          expect(after.take(before.length), before);
          expect(after.skip(before.length), [
            if (insightDetail == 'receivables') 'list/customers/amount/all',
            'list/customers/amount/all', // плитка дебиторки
            'list/suppliers/amount/all', // переход с «Обзора»
            'list/customers/amount/all', // «Графики»
            'list/suppliers/amount/all',
            'list/customers/amount/all',
            'list/customers/amount/all/search',
            'list/customers/amount/all',
            'list/customers/name/all',
            'list/customers/name/overdue',
            'card/customers',
            'list/customers/name/overdue', // возврат с карточки
            'list/customers/name/all',
            'list/customers/amount/all',
            'list/customers/amount/overdue', // старый URL
            'list/customers/amount/all', // «Ещё»
            'list/customers/amount/all', // «Скрывать суммы» в настройках
            // «Долги» из «Ещё» (UiPackDriver.walkDebtsMore, «Ещё N» и «вверх»): шаг идёт только на обычном масштабе
            if (currentScale() < 1.05) 'list/customers/amount/all',
          ], reason: 'запросы «Долгов» на масштабе $label');
          progress(
            'OK Долги, $label: ${after.length - before.length} запросов',
          );
        }
        await setScale(_scaleMode == 'max' ? null : 1.0);

        // ---- 5. выход: подтверждение, потом экран кода
        e.stage('5 выход');
        await jumpTo(0);
        {
          // «Выйти» открывает диалог; пока не подтвердили, сессия жива
          await e.openLogoutDialog();
          expect(find.text(logoutDialogTitle), findsOneWidget);
          expect(find.text(logoutDialogText), findsOneWidget);
          for (final key in const ['logout-cancel', 'logout-confirm']) {
            expect(
              tester.getSize(find.byKey(Key(key))).height,
              greaterThanOrEqualTo(48),
              reason: 'кнопка диалога «$key» не меньше 48 pt',
            );
          }
          expectNothingClipped(tester, width);
          await shot('05a_logout_dialog');

          // «Отмена»: диалог закрыт, экран «Ещё» и сессия на месте, выхода не было
          await tester.tap(find.byKey(const Key('logout-cancel')));
          await e.settle();
          expect(find.byKey(const Key('logout-dialog')), findsNothing);
          expect(
            find.text(codeTitle),
            findsNothing,
            reason: 'после «Отмены» экрана кода нет',
          );
          // «Ещё» длинный (на максимальном шрифте название компании и «Выйти» вместе не строятся): каждое проверяется на своём
          // краю списка, обе проверки обязательны
          await e.scrollMoreTop();
          expect(
            find.byKey(const Key('company-name')),
            findsOneWidget,
            reason: 'экран «Ещё» остаётся: название компании вверху',
          );
          await tester.scrollUntilVisible(
            find.byKey(const Key('logout')),
            120,
            scrollable: e.moreScrollable,
          );
          await e.settle();
          expect(
            find.byKey(const Key('logout')),
            findsOneWidget,
            reason: 'экран «Ещё» остаётся: «Выйти» внизу',
          );

          // тап вне диалога равен «Отмене»
          await tester.tap(find.byKey(const Key('logout')));
          await e.pumpUntil(find.byKey(const Key('logout-dialog')));
          await tester.tapAt(const Offset(4, 4));
          await e.settle();
          expect(find.byKey(const Key('logout-dialog')), findsNothing);
          expect(
            find.text(codeTitle),
            findsNothing,
            reason: 'закрытие вне диалога не выходит',
          );

          // сессия жива: «Обзор» по-прежнему с данными, без запроса кода
          await openTab('Обзор');
          await e.expectOverviewCard(
            findsOneWidget,
            reason: 'после отменённого выхода данные «Обзора» на месте',
          );
        }
        await e.logoutIfLoggedIn();
        expect(
          find.byKey(const Key('insight-card')),
          findsNothing,
          reason: 'после выхода данных «Обзора» нет',
        );
        // «Выйти» без пояснения: ни «сервер не ответил», ни «данные входа не стёрты»
        for (final notice in [
          AuthNotice.signedOutServerUnconfirmed,
          AuthNotice.signedOutTokenNotWiped,
        ]) {
          expect(
            find.text(noticeText(notice)),
            findsNothing,
            reason: 'после выхода есть пояснение',
          );
        }
        await shot('05_code_after_logout_${labels.first.$2}');

        // ---- 6. тот же код повторно: «Код не подошёл…», поле очищено (код уже потрачен)
        e.stage('6 повторный код');
        if (_scaleMode != 'max') {
          await e.typeCode(code);
          await e.tapLogin();
          await pumpUntil(find.text(invalidCodeText));
          expect(
            tester
                .widget<TextField>(find.byType(TextField))
                .controller!
                .text
                .isEmpty,
            isTrue,
            reason: 'после отказа поле очищено',
          );
          await shot('06_code_invalid_a1.0');

          // ---- 7. первый вход на масштабе текста 2.0 (на максимальном размере он уже снят в шаге 2): новый код активации, создание
          // кода, «Не сейчас», приветствие с кадрами на 0,8 с, 1,8 с и 3 с
          e.stage('7 первый вход, масштаб 2.0');
          await setScale(2.0);
          await e.typeCode(await e.newCode('welcome2'));
          await e.motionOn();
          try {
            await e.tapLogin();
            await e.createPin(demoPin);
            await e.answerFaceIdOffer(enable: false);
            await e.finishFirstGreeting(
              moments: {
                0.8: () => shot('07a_greeting_0.8s_b2.0'),
                1.8: () => shot('07b_greeting_1.8s_b2.0'),
                3.0: () => shot('07c_greeting_3.0s_b2.0'),
              },
            );
          } finally {
            await e.motionOff();
          }
          await e.pumpUntilCard();
          await e.settle();
          // чат после выхода и нового входа пуст: переписка жила в прежней оболочке и стёрта вместе с ней (вопросов не задаётся)
          await e.openChatTab();
          await e.expectChatEmpty(where: 'чат после выхода и повторного входа');
          await openTab('Обзор');
          await setScale(1.0);

          // ---- 7a. приветствие как экран блокировки (8В): перезапуск приложения (токен в Keychain, код создан, Face ID не включён):
          // приветствие с клавиатурой кода и без данных «Обзора»; неверный код (подпись «Неверный код», «Осталось 4 попытки» под
          // точками), потом «Забыли код?»: подтверждение, «Отмена» оставляет всё на месте, подтверждение стирает данные и ведёт на
          // ввод кода активации, а токен отзывается и на сервере (журнал сервера). Правильный код здесь не вводится: он загрузил бы
          // «Обзор» ещё раз и сдвинул ожидаемое число запросов слоя (это проверяют слои 2 и 3).
          e.stage('7a блокировка: клавиатура, неверный код, «Забыли код?»');
          await e.restartApp(app.main);
          await e.pumpUntil(e.lockKeyboard, seconds: 40);
          expect(
            find.byKey(const Key('insight-card')),
            findsNothing,
            reason: 'на экране блокировки данных «Обзора» нет',
          );
          e.expectGreetingName(demoFirstName);
          await shot('13_lock_keyboard_a1.0');
          await e.tapPin(demoWrongPin);
          await e.pumpUntil(find.text(pinWrongText));
          expect(
            find.text(pinAttemptsHint(1, paused: false)!),
            findsOneWidget,
            reason: 'после первого неверного кода: «Осталось 4 попытки»',
          );
          await shot('14_pin_wrong_1_a1.0');
          // подпись и подсказка уходят сами (подпись через 2 с, подсказка через ≈ 3,3 с), клавиатура снова принимает ввод
          await e.pumpFor(5);
          expect(find.text(pinWrongText), findsNothing);
          expect(find.text(pinAttemptsHint(1, paused: false)!), findsNothing);
          expect(e.lockKeyboard, findsOneWidget);

          final logoutsBefore = await e.requestCount('logout');
          await e.openForgotDialog();
          await shot('15_pin_forgot_confirm_a1.0');
          await e.cancelForgotDialog();
          await e.openForgotDialog();
          await e.confirmForgotDialog();
          await e.waitForRequest('logout', after: logoutsBefore);
          expect(
            await e.lastStatus('logout'),
            '204',
            reason: 'токен отозван на сервере после «Забыли код?»',
          );
        }
      },
    );
  }, timeout: const Timeout(Duration(minutes: 16)));
}
