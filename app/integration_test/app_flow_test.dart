// Сквозной сценарий на симуляторе iOS против настоящего сервера (запускает integration_test/run_on_simulator.sh):
// чистая установка, вход по демо-коду, «Обзор» против эталона с сервера, блок «Также отмечено», крупный шрифт,
// pull-to-refresh, выход и повторный ввод потраченного кода. Снимки экрана складывает test_driver/integration_test.dart.
//
// Правила обращения с секретами:
//  - код активации читается из файла (путь в CODE_FILE); в --dart-define значение кода не передаётся: оно попало бы в
//    команду сборки и в бинарник;
//  - эталон (тексты карточки, баланс, профиль) снимает запускатель мимо приложения и кладёт в файл (REFERENCE_FILE);
//    токена API в процессе теста нет;
//  - код нигде не печатается и не попадает в reason проверок; перед каждым снимком проверяется, что код на экране не виден;
//  - print и debugPrint в этом каталоге запрещены (проверяет test/core/no_secret_output_test.dart).
import 'dart:convert';
import 'dart:io';

import 'package:app/app/theme.dart' show AppColors;
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/money.dart';
import 'package:app/features/auth/bloc/auth_state.dart' show AuthNotice;
import 'package:app/features/auth/ui/code_field_scale.dart' show codeFieldHint;
import 'package:app/features/auth/ui/auth_messages.dart' show noticeText;
import 'package:app/features/deadlines/ui/deadlines_messages.dart';
import 'package:app/features/more/ui/more_screen.dart'
    show logoutLabel, moreTitle;
import 'package:app/features/overview/ui/insight_view.dart';
import 'package:app/features/overview/ui/overview_messages.dart';
import 'package:app/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/support/layout_checks.dart';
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

  testWidgets(
    'вход, «Обзор» против эталона с сервера, «Также отмечено», шрифты, обновление, выход',
    (tester) async {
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

          /// Проход по «Обзору» сверху вниз: тексты и вид против эталона, раскладка на каждой остановке, снимки.
          Future<void> walkOverview(String label) async {
            await jumpTo(0);
            // верх: заголовок «Обзор», карточка, баланс, подпись свежести; имя клиента и сфера из /me теперь на «Ещё»
            expect(
              find.byKey(const Key('overview-title')),
              findsOneWidget,
              reason: 'заголовок «Обзор»',
            );
            expect(
              find.text(me['name'] as String),
              findsNothing,
              reason: 'имени клиента на «Обзоре» нет (оно на «Ещё»)',
            );
            expect(
              find.text(main),
              findsOneWidget,
              reason: 'главный текст карточки против эталона',
            );
            for (final n in notes) {
              expect(
                find.text(n),
                findsOneWidget,
                reason: 'оговорка карточки против эталона',
              );
            }
            // Остаток в списке стоит ПОСЛЕ блока «Также отмечено», а список ленивый: на верхнем экране его нет. Он и подпись
            // свежести проверяются на остановках прокрутки (ниже), остаток ещё и с ожиданием загрузки внизу.
            final balanceText = formatKopecks(
              balance['balance_kopecks'] as int,
            );
            final asOf = CalendarDate.tryParse(insight['as_of'] as String)!;
            final freshText = freshnessText(formatLongDate(asOf));
            var balanceSeen = false;
            var freshSeen = false;
            layoutChecks();
            await shot('02_overview_top_$label');

            // остановки по экрану
            final seen =
                <
                  int,
                  double
                >{}; // номер строки → абсолютная позиция по вертикали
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
              reason: 'подпись «Данные на …» на экране',
            );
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
                          .widget<Container>(
                            find.byKey(const Key('others-card')),
                          )
                          .decoration!
                      as BoxDecoration;
              expect(
                card.color,
                scheme.surface,
                reason: 'фон блока нейтральный',
              );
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
                InsightLook.alertForeground,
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
            // подсказка поля целиком, в одну строку, без многоточия (на любом масштабе)
            expectOneLineNotTruncated(codeFieldHint);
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
                MediaQuery.textScalerOf(
                  tester.element(find.byType(EditableText)),
                ).scale(100) /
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
          await e.tapLogin();
          await pumpUntilAny([
            find.byKey(const Key('insight-card')),
            find.text(noPasscodeText),
          ]);
          if (find.text(noPasscodeText).evaluate().isNotEmpty) {
            fail(
              'вход невозможен: на симуляторе не включён Face ID (Device Hub, меню Device/Controls → Face ID → Enrolled), '
              'включите и запустите заново',
            );
          }
          await pumpUntil(find.text(main));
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
          expect(
            find.text(main),
            findsOneWidget,
            reason: 'после обновления главный текст на месте',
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

          Future<void> walkTabs(String label) async {
            await jumpTo(0);
            // панель: три вкладки по порядку, выбрана «Обзор»; подписи целиком (не разорваны), выбранная акцентом
            for (final l in ['Обзор', 'Сроки', 'Ещё']) {
              expect(nav(l), findsOneWidget, reason: 'вкладка «$l»');
              expect(
                tester.getSize(nav(l)).height >= 44,
                isTrue,
                reason: 'цель касания вкладки «$l» меньше 44',
              );
            }
            expect(
              navStyle('Обзор').color,
              AppColors.accent,
              reason: 'выбрана «Обзор»',
            );
            expect(navStyle('Сроки').color, isNot(AppColors.accent));

            // ---- «Сроки»
            await openTab('Сроки');
            await pumpUntil(find.text(deadlinesSubtitle));
            expect(
              navStyle('Сроки').color,
              AppColors.accent,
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
              await pumpUntil(find.text(items.first['title'] as String));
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
            expect(
              find.text(retryLabel),
              findsNothing,
              reason: 'у «Сроков» нет ошибки',
            );
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, width);
            await jumpTo(0);
            await shot('04a_deadlines_$label');

            // ---- «Ещё»
            await openTab('Ещё');
            expect(
              navStyle('Ещё').color,
              AppColors.accent,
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
              expect(
                find.text(industry),
                findsOneWidget,
                reason: 'сфера из /me',
              );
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

            // ---- возврат на «Обзор»: данные на месте, новых запросов нет (число запросов проверяет запускатель)
            await openTab('Обзор');
            expect(
              find.byKey(const Key('insight-card')),
              findsOneWidget,
              reason: 'данные «Обзора» после возврата',
            );
            expect(find.text(main), findsOneWidget);
          }

          for (final (scale, label) in labels) {
            await setScale(scale);
            await walkTabs(label);
          }
          await setScale(_scaleMode == 'max' ? null : 1.0);

          // ---- 5. выход: экран кода
          e.stage('5 выход');
          await jumpTo(0);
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
          }
        },
      );
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
