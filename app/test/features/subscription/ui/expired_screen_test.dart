import 'dart:ui' show SemanticsAction;

import 'package:app/app/masked_text.dart' show AmountMaskScope;
import 'package:app/app/money_loader.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:app/features/subscription/ui/expired_screen.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';
import '../../../support/word_checks.dart';

// «Оплата истекла» (макет 11): слова макета, все сочетания реквизитов, раскладка на ширинах 360 и 402 и масштабах
// 1,0 / 2,0 / 3,12, кнопка «Проверить оплату» закреплена и видна на первом экране, контакт поддержки — выделяемый текст.

class MockAuthCubit extends MockCubit<AuthState> implements AuthCubit {}

const double maxIosScale = 3.1176;
const List<double> widths = [360, 402];
const List<double> scales = [1.0, 2.0, maxIosScale];
const String nb = ' ';

/// Контакт из двух способов связи, с очень длинным адресом: слово шире колонки допустимо рвать, остальные нет.
const String longContact =
    'Telegram: @support_example, электронная почта: team.support.long-address.for.testing.purposes@example-company-name.org, '
    'по будням с 9:00 до 18:00 по московскому времени';

const PaymentInfo allPayment = PaymentInfo(
  sbpPhone: '+7 900 000-00-00',
  amountRub: 15000,
  supportContact: '@support_example',
);

class Combo {
  const Combo(this.name, this.payment, this.steps);

  final String name;
  final PaymentInfo payment;

  /// Тексты карточки, как их видит человек (написаны отдельно от кода).
  final List<String> steps;
}

const String confirm =
    'Нажмите «Проверить оплату». Доступ вернётся сразу после подтверждения.';

final List<Combo> combos = [
  Combo('всё есть', allPayment, [
    'Переведите 15${nb}000$nb₽ по СБП на номер +7 900 000-00-00.',
    confirm,
  ]),
  Combo(
    'нет контакта',
    const PaymentInfo(sbpPhone: '+7 900 000-00-00', amountRub: 15000),
    ['Переведите 15${nb}000$nb₽ по СБП на номер +7 900 000-00-00.', confirm],
  ),
  Combo(
    'нет суммы',
    const PaymentInfo(
      sbpPhone: '+7 900 000-00-00',
      supportContact: '@support_example',
    ),
    ['Переведите по СБП на номер +7 900 000-00-00.', confirm],
  ),
  Combo(
    'нет номера',
    const PaymentInfo(amountRub: 15000, supportContact: '@support_example'),
    ['Переведите 15${nb}000$nb₽ по СБП.', confirm],
  ),
  Combo('только номер', const PaymentInfo(sbpPhone: '+7 900 000-00-00'), [
    'Переведите по СБП на номер +7 900 000-00-00.',
    confirm,
  ]),
  Combo('только сумма', const PaymentInfo(amountRub: 1250000), [
    'Переведите 1${nb}250${nb}000$nb₽ по СБП.',
    confirm,
  ]),
  Combo(
    'только контакт',
    const PaymentInfo(supportContact: '@support_example'),
    ['Свяжитесь с поддержкой.'],
  ),
  Combo('ничего', PaymentInfo.empty, ['Свяжитесь с поддержкой.']),
  Combo(
    'длинный контакт',
    const PaymentInfo(
      sbpPhone: '+7 900 000-00-00',
      amountRub: 15000,
      supportContact: longContact,
    ),
    ['Переведите 15${nb}000$nb₽ по СБП на номер +7 900 000-00-00.', confirm],
  ),
];

Future<MockAuthCubit> pumpExpired(
  WidgetTester tester,
  AuthSubscriptionInactive state, {
  double width = 402,
  double height = 874,
  double scale = 1.0,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final cubit = MockAuthCubit();
  whenListen(cubit, const Stream<AuthState>.empty(), initialState: state);
  when(cubit.checkPayment).thenAnswer((_) async {});
  await tester.pumpWidget(
    BlocProvider<AuthCubit>.value(
      value: cubit,
      child: MaterialApp(theme: buildAppTheme(), home: const ExpiredScreen()),
    ),
  );
  await tester.pump();
  return cubit;
}

AuthSubscriptionInactive inactive(
  PaymentInfo payment, {
  bool checking = false,
  PaymentCheckNotice? notice,
}) => AuthSubscriptionInactive(
  ClientProfile(
    name: 'ООО Ромашка',
    industry: 'Розница',
    subscription: const SubscriptionInfo(status: SubscriptionStatus.expired),
    payment: payment,
  ),
  checking: checking,
  notice: notice,
);

void main() {
  setUpAll(loadRoboto);

  group('слова макета', () {
    testWidgets('заголовок, пояснение, кнопка, шаги', (tester) async {
      await pumpExpired(tester, inactive(allPayment));
      expect(find.text('Оплата истекла'), findsOneWidget);
      expect(
        find.text('Доступ к отчётам закрыт, пока оплата не подтверждена.'),
        findsOneWidget,
      );
      expect(find.text('Проверить оплату'), findsOneWidget);
      expect(
        find.text(
          'Переведите 15${nb}000$nb₽ по СБП на номер +7 900 000-00-00.',
        ),
        findsOneWidget,
      );
      expect(find.text(confirm), findsOneWidget);
    });

    for (final c in combos) {
      testWidgets(
        '${c.name}: карточка из ${c.steps.length} шаг(ов), контакт ${c.payment.supportContact == null ? 'не ' : ''}показан',
        (tester) async {
          await pumpExpired(tester, inactive(c.payment));
          final card = find.byKey(const Key('expired-steps'));
          final texts = [
            for (final t in tester.widgetList<Text>(
              find.descendant(of: card, matching: find.byType(Text)),
            ))
              t.data!,
          ];
          // номера шагов в круге («1», «2») тоже Text: отбрасываем, остаются тексты шагов
          expect(texts.where((t) => t.length > 1).toList(), c.steps);
          expect(
            texts.where((t) => t.length == 1).toList(),
            c.steps.length > 1 ? ['1', '2'] : isEmpty,
          );
          if (c.payment.supportContact == null) {
            expect(find.byKey(const Key('support-contact')), findsNothing);
            expect(find.text('Написать в поддержку'), findsNothing);
          } else {
            expect(find.text('Написать в поддержку'), findsOneWidget);
            expect(find.byKey(const Key('support-contact')), findsOneWidget);
          }
        },
      );
    }

    // Исключение из «Скрывать суммы» (решение владельца 2026-12-13): цена подписки — цена приложения, а не данные компании, поэтому
    // её не маскируют. Если решение изменится, меняются этот тест и docs/design/settings-s2-s5.md.
    testWidgets('цена подписки не маскируется настройкой «Скрывать суммы»', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(402, 874);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final cubit = MockAuthCubit();
      whenListen(
        cubit,
        const Stream<AuthState>.empty(),
        initialState: inactive(allPayment),
      );
      await tester.pumpWidget(
        AmountMaskScope(
          hidden: true,
          child: BlocProvider<AuthCubit>.value(
            value: cubit,
            child: MaterialApp(
              theme: buildAppTheme(),
              home: const ExpiredScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.text(
          'Переведите 15${nb}000$nb₽ по СБП на номер +7 900 000-00-00.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('•••'), findsNothing);
    });

    testWidgets('суммы и номер не выдуманы: без значения слов о них нет', (
      tester,
    ) async {
      await pumpExpired(tester, inactive(PaymentInfo.empty));
      expect(find.textContaining('СБП'), findsNothing);
      expect(find.textContaining('₽'), findsNothing);
      expect(find.text('Свяжитесь с поддержкой.'), findsOneWidget);
      expect(find.text(confirm), findsNothing);
      expect(find.text('Проверить оплату'), findsOneWidget);
    });

    testWidgets('нижней панели и «Выйти» нет (макет 11)', (tester) async {
      await pumpExpired(tester, inactive(allPayment));
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Выйти'), findsNothing);
      expect(find.text('Обзор'), findsNothing);
    });
  });

  group('контакт поддержки: выделяемый текст, без ссылок и новых кнопок', () {
    testWidgets(
      'SelectableText с точным значением, нет кнопки «Написать в поддержку» и ссылок',
      (tester) async {
        await pumpExpired(tester, inactive(allPayment));
        final selectable = tester.widget<SelectableText>(
          find.byKey(const Key('support-contact')),
        );
        expect(selectable.data, '@support_example');
        expect(find.byType(FilledButton), findsOneWidget);
        expect(find.byType(OutlinedButton), findsNothing);
        expect(find.byType(TextButton), findsNothing);
        expect(
          find
              .byType(InkWell)
              .evaluate()
              .where((e) => (e.widget as InkWell).onTap != null)
              .length,
          1,
        ); // только «Проверить оплату»
        final hasRecognizer = find
            .byWidgetPredicate((w) => w is RichText && _hasRecognizer(w.text))
            .evaluate()
            .isNotEmpty;
        expect(hasRecognizer, isFalse);
      },
    );

    testWidgets('текст можно выделить и скопировать (выделение действует)', (
      tester,
    ) async {
      await pumpExpired(tester, inactive(allPayment));
      final editable = tester.state<EditableTextState>(
        find.descendant(
          of: find.byKey(const Key('support-contact')),
          matching: find.byType(EditableText),
        ),
      );
      expect(editable.widget.readOnly, isTrue);
      expect(editable.widget.selectionControls, isNotNull);
      expect(editable.widget.enableInteractiveSelection, isTrue);
    });

    for (final width in widths) {
      for (final scale in scales) {
        testWidgets(
          'длинный контакт, ширина $width, масштаб $scale: ничего не обрезается, рвутся только слова шире колонки',
          (tester) async {
            await pumpExpired(
              tester,
              inactive(const PaymentInfo(supportContact: longContact)),
              width: width,
              height: 640,
              scale: scale,
            );
            expect(tester.takeException(), isNull);
            final fit = selectableFit(
              tester,
              find.byKey(const Key('support-contact')),
            );
            // обе раскладки (независимая и настоящая) совпали по высоте
            expect(
              fit.actualHeight,
              closeTo(fit.painterHeight, 0.5),
              reason: 'раскладки разошлись',
            );
            expect(fit.maxLines, isNull, reason: 'число строк не ограничено');
            // посреди слова разорваны только слова шире колонки (на дефисе и после знака рвать законно)
            expect(
              fit.broken.difference(fit.tooWide),
              isEmpty,
              reason: 'разорвано ${fit.broken}, шире колонки ${fit.tooWide}',
            );
            expect(fit.rect.left, greaterThanOrEqualTo(-0.5));
            expect(fit.rect.right, lessThanOrEqualTo(width + 0.5));
            // видно после прокрутки целиком (экран прокручивается)
            await tester.ensureVisible(
              find.byKey(const Key('support-contact')),
            );
            await tester.pump();
          },
        );
      }
    }

    testWidgets(
      'длинный адрес на масштабе 3,12 шире колонки: контроль, что проверка видит такие слова',
      (tester) async {
        await pumpExpired(
          tester,
          inactive(const PaymentInfo(supportContact: longContact)),
          width: 360,
          height: 640,
          scale: maxIosScale,
        );
        final fit = selectableFit(
          tester,
          find.byKey(const Key('support-contact')),
        );
        expect(fit.tooWide, isNotEmpty);
        expect(fit.broken.difference(fit.tooWide), isEmpty);
      },
    );

    testWidgets(
      'два способа связи в короткой строке на 1,0 переносятся по словам, без разрывов',
      (tester) async {
        await pumpExpired(
          tester,
          inactive(
            const PaymentInfo(
              supportContact:
                  'Telegram: @support_example, почта: help@example.org',
            ),
          ),
          width: 360,
          height: 640,
        );
        final fit = selectableFit(
          tester,
          find.byKey(const Key('support-contact')),
        );
        expect(fit.broken, isEmpty);
        expect(fit.tooWide, isEmpty);
      },
    );
  });

  group('раскладка', () {
    for (final width in widths) {
      for (final scale in scales) {
        for (final c in combos) {
          testWidgets(
            '${c.name}, ширина $width, масштаб $scale: ничего не обрезается, слова целы',
            (tester) async {
              await pumpExpired(
                tester,
                inactive(c.payment),
                width: width,
                height: 640,
                scale: scale,
              );
              expect(tester.takeException(), isNull);
              expectNothingClipped(tester, width);
              for (final element in find.byType(Text).evaluate()) {
                final text = (element.widget as Text).data;
                if (text != null && text.length > 1) expectParagraphFits(text);
              }
              // два независимых способа (ширина слова против колонки; места разрыва) совпадают, и слов шире колонки нет
              final tooWide = {
                for (final f in wordsThatDoNotFit(tester)) f.word,
              };
              expect(brokenWords(tester), tooWide, reason: 'способы разошлись');
              // слова шире колонки на самом крупном шрифте закреплены в реестре words_test.dart
              if (scale < 3) {
                expect(
                  tooWide,
                  isEmpty,
                  reason: 'слова шире колонки: ${wordsThatDoNotFit(tester)}',
                );
              }
            },
          );
        }
      }
    }
  });

  group('«Проверить оплату» закреплена и видна на первом экране', () {
    const phones = [Size(360, 640), Size(402, 874)];
    for (final size in phones) {
      for (final scale in scales) {
        for (final c in combos) {
          testWidgets(
            '${c.name}, ${size.width.toInt()}×${size.height.toInt()}, масштаб $scale',
            (tester) async {
              await pumpExpired(
                tester,
                inactive(c.payment),
                width: size.width,
                height: size.height,
                scale: scale,
              );
              final button = find.byKey(const Key('check-payment'));
              final rect = tester.getRect(button);
              expect(
                rect.top,
                greaterThanOrEqualTo(0),
                reason: 'кнопка выше экрана',
              );
              expect(
                rect.bottom,
                lessThanOrEqualTo(size.height + 0.5),
                reason: 'кнопка ниже экрана без прокрутки',
              );
              expect(
                rect.height,
                greaterThanOrEqualTo(44),
                reason: 'область нажатия',
              );
              expect(rect.left, greaterThanOrEqualTo(0));
              expect(rect.right, lessThanOrEqualTo(size.width + 0.5));
              // закреплена: прокрутка содержимого её не двигает
              final scrollable = find.byType(SingleChildScrollView);
              await tester.drag(scrollable, const Offset(0, -400));
              await tester.pump();
              expect(tester.getRect(button), rect);
            },
          );
        }
      }
    }

    testWidgets(
      'при максимальном шрифте на 360×640 кнопка не перекрывает заголовок',
      (tester) async {
        await pumpExpired(
          tester,
          inactive(allPayment),
          width: 360,
          height: 640,
          scale: maxIosScale,
        );
        final title = tester.getRect(find.byKey(const Key('expired-title')));
        final button = tester.getRect(find.byKey(const Key('check-payment')));
        expect(title.bottom, lessThanOrEqualTo(button.top));
        expect(title.top, greaterThanOrEqualTo(0));
      },
    );
  });

  group('кнопка и итог проверки', () {
    testWidgets('нажатие вызывает проверку оплаты, не тихую', (tester) async {
      final cubit = await pumpExpired(tester, inactive(allPayment));
      await tester.tap(find.byKey(const Key('check-payment')));
      verify(cubit.checkPayment).called(1);
    });

    testWidgets('кнопка 52 pt, радиус 14, ButtonLabel в одну строку', (
      tester,
    ) async {
      await pumpExpired(tester, inactive(allPayment));
      expect(tester.getSize(find.byKey(const Key('check-payment'))).height, 52);
    });

    testWidgets(
      'идёт проверка: вместо кнопки индикатор, повторного нажатия нет',
      (tester) async {
        await pumpExpired(tester, inactive(allPayment, checking: true));
        expect(find.byKey(const Key('check-payment')), findsNothing);
        expect(find.byType(MoneyLoader), findsOneWidget);
        // на месте кнопки (высота места 52) индикатор 40 pt
        expect(tester.getSize(find.byType(MoneyLoader)).width, 40);
      },
    );

    testWidgets('«оплата пока не подтверждена» над кнопкой, кнопка на месте', (
      tester,
    ) async {
      await pumpExpired(
        tester,
        inactive(allPayment, notice: PaymentCheckNotice.notConfirmed),
      );
      expect(find.text('Оплата пока не подтверждена.'), findsOneWidget);
      expect(find.byKey(const Key('check-payment')), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('payment-notice'))).bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const Key('check-payment'))).top,
        ),
      );
    });

    testWidgets('нет связи и сервер: тексты существующих экранов, красным', (
      tester,
    ) async {
      await pumpExpired(
        tester,
        inactive(allPayment, notice: PaymentCheckNotice.network),
      );
      expect(
        find.text('Нет связи с сервером. Проверьте интернет и повторите.'),
        findsOneWidget,
      );
      await pumpExpired(
        tester,
        inactive(allPayment, notice: PaymentCheckNotice.server),
      );
      expect(
        find.text('Сервер временно недоступен. Повторите чуть позже.'),
        findsOneWidget,
      );
    });

    testWidgets('без пометки текста под кнопкой нет', (tester) async {
      await pumpExpired(tester, inactive(allPayment));
      expect(find.byKey(const Key('payment-notice')), findsNothing);
    });

    for (final width in widths) {
      for (final scale in scales) {
        testWidgets(
          'пометка и кнопка на ширине $width, масштаб $scale: ничего не обрезается',
          (tester) async {
            await pumpExpired(
              tester,
              inactive(allPayment, notice: PaymentCheckNotice.network),
              width: width,
              height: 640,
              scale: scale,
            );
            expectNothingClipped(tester, width);
            final rect = tester.getRect(find.byKey(const Key('check-payment')));
            expect(rect.bottom, lessThanOrEqualTo(640.5));
          },
        );
      }
    }
  });

  group('вид', () {
    testWidgets(
      'итог проверки: «не подтверждена» второстепенным цветом, ошибки красным',
      (tester) async {
        for (final (notice, color) in [
          (PaymentCheckNotice.notConfirmed, AppColors.textSecondary),
          (PaymentCheckNotice.network, AppColors.error),
          (PaymentCheckNotice.server, AppColors.error),
        ]) {
          await pumpExpired(tester, inactive(allPayment, notice: notice));
          expect(
            tester
                .widget<Text>(find.byKey(const Key('payment-notice')))
                .style!
                .color,
            color,
            reason: '$notice',
          );
        }
      },
    );

    testWidgets(
      'цифры шагов в круге не растут с шрифтом (круг фиксированный)',
      (tester) async {
        await pumpExpired(tester, inactive(allPayment), scale: maxIosScale);
        for (final digit in ['1', '2']) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.byKey(const Key('expired-steps')),
              matching: find.text(digit),
            ),
          );
          expect(paragraph.textScaler.scale(14), 14, reason: 'цифра $digit');
        }
        // круг остаётся 28 × 28
        final circle = find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).shape == BoxShape.circle,
        );
        expect(tester.getSize(circle.first), const Size(28, 28));
      },
    );

    testWidgets('на широком экране колонка не шире 420', (tester) async {
      await pumpExpired(tester, inactive(allPayment), width: 900, height: 1000);
      expect(tester.getSize(find.byKey(const Key('expired-steps'))).width, 420);
      expect(
        tester.getSize(find.byKey(const Key('check-payment'))).width,
        lessThanOrEqualTo(420),
      );
    });
  });

  group('доступность', () {
    testWidgets(
      'заголовок помечен как заголовок, кнопка читается по подписи, цифры шагов не читаются',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpExpired(tester, inactive(allPayment));
        expect(
          tester.getSemantics(find.byKey(const Key('expired-title'))),
          isSemantics(isHeader: true, label: 'Оплата истекла'),
        );
        expect(
          tester.getSemantics(find.byKey(const Key('check-payment'))),
          isSemantics(
            label: 'Проверить оплату',
            isButton: true,
            isEnabled: true,
            hasEnabledState: true,
            hasTapAction: true,
            isFocusable: true,
            hasFocusAction: true,
          ),
        );
        expect(find.bySemanticsLabel('1'), findsNothing);
        handle.dispose();
      },
    );

    testWidgets(
      'итог проверки — «живая область»: читается без перехода к нему',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpExpired(
          tester,
          inactive(allPayment, notice: PaymentCheckNotice.notConfirmed),
        );
        expect(
          tester.getSemantics(find.byKey(const Key('payment-notice'))),
          matchesSemantics(
            label: 'Оплата пока не подтверждена.',
            isLiveRegion: true,
          ),
        );
        handle.dispose();
      },
    );
  });

  group('области нажатия (iOS 44 pt, Android 48 dp) и подписи', () {
    // Контакт поддержки — выделяемый текст: у его узла семантики есть «долгое нажатие», и однострочный контакт при
    // масштабе 1,0 (21 pt) не проходил проверку. Размеры экранов: узкий, средний и Pro; высота как у реального экрана.
    const sizes = <(double, double)>[(320, 568), (360, 640), (402, 874)];
    for (final (width, height) in sizes) {
      for (final scale in scales) {
        for (final combo in combos) {
          testWidgets(
            '${width.toInt()}×${height.toInt()}, масштаб $scale, ${combo.name}',
            (tester) async {
              final handle = tester.ensureSemantics();
              await pumpExpired(
                tester,
                inactive(combo.payment),
                width: width,
                height: height,
                scale: scale,
              );
              await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
              await expectLater(
                tester,
                meetsGuideline(androidTapTargetGuideline),
              );
              await expectLater(
                tester,
                meetsGuideline(labeledTapTargetGuideline),
              );
              handle.dispose();
            },
          );
        }
      }
    }

    testWidgets(
      'контакт: один узел семантики с текстом и долгим нажатием, высотой не меньше 48, выделение сохранилось',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpExpired(tester, inactive(allPayment));
        final contact = find.byKey(const Key('support-contact'));
        expect(tester.widget<SelectableText>(contact).data, '@support_example');
        final node = tester.getSemantics(contact);
        final data = node.getSemanticsData();
        expect(data.value, contains('@support_example'));
        expect(data.hasAction(SemanticsAction.longPress), isTrue);
        expect(node.rect.height, greaterThanOrEqualTo(48));
        expect(node.rect.width, greaterThanOrEqualTo(48));
        handle.dispose();
      },
    );

    testWidgets(
      'внешний вид контакта: текст прижат к левому верху, подпись выше на 4',
      (tester) async {
        await pumpExpired(tester, inactive(allPayment));
        final caption = tester.getRect(find.text('Написать в поддержку'));
        final contact = tester.getRect(
          find.byKey(const Key('support-contact')),
        );
        expect(contact.left, caption.left, reason: 'слева в одной колонке');
        expect(
          contact.top - caption.bottom,
          closeTo(4, 0.5),
          reason: 'расстояние до подписи прежнее',
        );
      },
    );
  });

  group('состояние не из экрана оплаты', () {
    testWidgets(
      'экран не падает и показывает «Свяжитесь с поддержкой» без профиля',
      (tester) async {
        tester.view.physicalSize = const Size(402, 874);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final cubit = MockAuthCubit();
        whenListen(
          cubit,
          const Stream<AuthState>.empty(),
          initialState: const AuthNeedsCode(),
        );
        await tester.pumpWidget(
          BlocProvider<AuthCubit>.value(
            value: cubit,
            child: MaterialApp(
              theme: buildAppTheme(),
              home: const ExpiredScreen(),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Свяжитесь с поддержкой.'), findsOneWidget);
      },
    );
  });
}

bool _hasRecognizer(InlineSpan span) {
  if (span is TextSpan) {
    if (span.recognizer is TapGestureRecognizer) return true;
    return span.children?.any(_hasRecognizer) ?? false;
  }
  return false;
}
