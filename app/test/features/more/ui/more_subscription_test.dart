import 'dart:ui' show SemanticsAction;

import 'package:app/app/theme.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/more/ui/more_screen.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';
import '../../../support/word_checks.dart';
import '../../subscription/ui/expired_screen_test.dart' show longContact;

// Блок подписки на «Ещё» (макет 18): статус, дата следующей оплаты, номер для СБП и сумма, контакт поддержки. Скрыт, пока
// /me не загружен или в нём нет ни подписки, ни реквизитов; пустых строк нет.

class MockAuthCubit extends MockCubit<AuthState> implements AuthCubit {}

const double maxIosScale = 3.1176;
const String nb = ' ';

Future<void> pumpMoreWith(
  WidgetTester tester,
  AuthState state, {
  double width = 402,
  double height = 2400,
  double scale = 1.0,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final cubit = MockAuthCubit();
  whenListen(cubit, const Stream<AuthState>.empty(), initialState: state);
  await tester.pumpWidget(
    BlocProvider<AuthCubit>.value(
      value: cubit,
      child: MaterialApp(theme: buildAppTheme(), home: const MoreScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

ClientProfile profile({
  SubscriptionInfo? subscription,
  PaymentInfo payment = PaymentInfo.empty,
}) => ClientProfile(
  name: 'ООО Ромашка',
  industry: 'Розница',
  subscription: subscription,
  payment: payment,
);

SubscriptionInfo sub(
  SubscriptionStatus status, {
  String? until = '2026-10-28',
}) => SubscriptionInfo(
  status: status,
  paidUntil: until == null ? null : profileWith(status).subscription!.paidUntil,
);

final block = find.byKey(const Key('subscription-block'));
final statusChip = find.byKey(const Key('subscription-status'));

String chipText(WidgetTester tester) => tester
    .widget<Text>(find.descendant(of: statusChip, matching: find.byType(Text)))
    .data!;

void main() {
  setUpAll(loadRoboto);

  group('скрыт', () {
    testWidgets(
      'пока /me не загружен (нет профиля): блока нет, название пустое',
      (tester) async {
        await pumpMoreWith(tester, const AuthConnecting());
        expect(block, findsNothing);
        expect(find.text('Подписка'), findsNothing);
      },
    );

    testWidgets(
      'в /me нет ни подписки, ни реквизитов: блока и разделителя нет',
      (tester) async {
        await pumpMoreWith(tester, const AuthAuthenticated(testProfile));
        expect(block, findsNothing);
        expect(find.byType(Divider), findsNothing);
        expect(find.text('ООО Ромашка'), findsOneWidget);
      },
    );

    testWidgets('пустой набор реквизитов без подписки тоже не рисует блок', (
      tester,
    ) async {
      await pumpMoreWith(tester, AuthAuthenticated(profile()));
      expect(block, findsNothing);
    });
  });

  group('содержимое по макету 18', () {
    testWidgets('активна, всё пришло', (tester) async {
      await pumpMoreWith(
        tester,
        AuthAuthenticated(profileWith(SubscriptionStatus.active)),
      );
      expect(block, findsOneWidget);
      expect(find.text('Подписка'), findsOneWidget);
      expect(chipText(tester), 'Активна');
      expect(
        find.text('Следующая оплата до 28$nbоктября${nb}2026'),
        findsOneWidget,
      );
      expect(
        find.text('Оплата по СБП: +7 900 000-00-00, 15${nb}000$nb₽'),
        findsOneWidget,
      );
      expect(find.text('Поддержка'), findsOneWidget);
      expect(
        tester
            .widget<SelectableText>(find.byKey(const Key('support-contact')))
            .data,
        '@support_example',
      );
      expect(
        find.byType(Divider),
        findsOneWidget,
      ); // разделитель между организацией и подпиской, как в макете
    });

    testWidgets(
      'статусы: активна, истекла, нет данных (не оформлена и незнакомый)',
      (tester) async {
        for (final (status, text) in [
          (SubscriptionStatus.active, 'Активна'),
          (SubscriptionStatus.expired, 'Истекла'),
          (SubscriptionStatus.none, 'Нет данных'),
          (SubscriptionStatus.unknown, 'Нет данных'),
        ]) {
          await pumpMoreWith(
            tester,
            AuthAuthenticated(profile(subscription: sub(status))),
          );
          expect(chipText(tester), text, reason: '$status');
        }
      },
    );

    testWidgets('дата следующей оплаты только у активной подписки', (
      tester,
    ) async {
      for (final status in [
        SubscriptionStatus.expired,
        SubscriptionStatus.none,
        SubscriptionStatus.unknown,
      ]) {
        await pumpMoreWith(
          tester,
          AuthAuthenticated(profile(subscription: sub(status))),
        );
        expect(
          find.byKey(const Key('next-payment')),
          findsNothing,
          reason: '$status',
        );
        expect(
          find.textContaining('Следующая оплата'),
          findsNothing,
          reason: '$status',
        );
      }
      await pumpMoreWith(
        tester,
        AuthAuthenticated(
          profile(subscription: sub(SubscriptionStatus.active, until: null)),
        ),
      );
      expect(find.byKey(const Key('next-payment')), findsNothing);
    });

    testWidgets('СБП и сумма по частям', (tester) async {
      Future<void> check(PaymentInfo payment, String? line) async {
        await pumpMoreWith(
          tester,
          AuthAuthenticated(
            profile(
              subscription: sub(SubscriptionStatus.active),
              payment: payment,
            ),
          ),
        );
        if (line == null) {
          expect(find.byKey(const Key('payment-line')), findsNothing);
        } else {
          expect(
            tester.widget<Text>(find.byKey(const Key('payment-line'))).data,
            line,
          );
        }
      }

      await check(
        const PaymentInfo(sbpPhone: '+7 900 000-00-00'),
        'Оплата по СБП: +7 900 000-00-00',
      );
      await check(
        const PaymentInfo(amountRub: 15000),
        'Сумма оплаты: 15${nb}000$nb₽',
      );
      await check(
        const PaymentInfo(sbpPhone: '+7 900 000-00-00', amountRub: 1250000),
        'Оплата по СБП: +7 900 000-00-00, 1${nb}250${nb}000$nb₽',
      );
      await check(const PaymentInfo(supportContact: '@support_example'), null);
      await check(PaymentInfo.empty, null);
    });

    testWidgets('поддержка только с контактом', (tester) async {
      await pumpMoreWith(
        tester,
        AuthAuthenticated(
          profile(
            subscription: sub(SubscriptionStatus.active),
            payment: const PaymentInfo(sbpPhone: '+7 900 000-00-00'),
          ),
        ),
      );
      expect(find.text('Поддержка'), findsNothing);
      expect(find.byKey(const Key('support-contact')), findsNothing);
    });

    testWidgets(
      'подписки нет, реквизиты есть: блок с «Нет данных» и реквизитами',
      (tester) async {
        await pumpMoreWith(
          tester,
          AuthAuthenticated(
            profile(
              payment: const PaymentInfo(
                sbpPhone: '+7 900 000-00-00',
                supportContact: '@support_example',
              ),
            ),
          ),
        );
        expect(block, findsOneWidget);
        expect(chipText(tester), 'Нет данных');
        expect(find.text('Оплата по СБП: +7 900 000-00-00'), findsOneWidget);
        expect(find.byKey(const Key('support-contact')), findsOneWidget);
      },
    );

    testWidgets(
      'подписки и номера нет, пришёл только контакт: блок с «Нет данных» и контактом',
      (tester) async {
        await pumpMoreWith(
          tester,
          AuthAuthenticated(
            profile(
              payment: const PaymentInfo(supportContact: '@support_example'),
            ),
          ),
        );
        expect(block, findsOneWidget);
        expect(chipText(tester), 'Нет данных');
        expect(find.byKey(const Key('support-contact')), findsOneWidget);
        expect(find.byKey(const Key('payment-line')), findsNothing);
      },
    );

    testWidgets(
      'цвета плашки: активна — зелёная, истекла — предупреждающая, остальное — нейтральная',
      (tester) async {
        for (final (status, background, foreground) in [
          (
            SubscriptionStatus.active,
            AppColors.calmBackground,
            AppColors.calmText,
          ),
          (
            SubscriptionStatus.expired,
            AppColors.warnBackground,
            AppColors.warnText,
          ),
          (SubscriptionStatus.none, AppColors.note, AppColors.noteText),
          (SubscriptionStatus.unknown, AppColors.note, AppColors.noteText),
        ]) {
          await pumpMoreWith(
            tester,
            AuthAuthenticated(profile(subscription: sub(status))),
          );
          final box =
              tester.widget<Container>(statusChip).decoration! as BoxDecoration;
          expect(box.color, background, reason: '$status: фон');
          final text = tester.widget<Text>(
            find.descendant(of: statusChip, matching: find.byType(Text)),
          );
          expect(text.style!.color, foreground, reason: '$status: текст');
        }
      },
    );

    testWidgets(
      '«Выйти» остаётся, «Финансов» и кнопки «Написать в поддержку» нет',
      (tester) async {
        await pumpMoreWith(
          tester,
          AuthAuthenticated(profileWith(SubscriptionStatus.active)),
        );
        expect(find.byKey(const Key('logout')), findsOneWidget);
        expect(find.text('Финансы'), findsNothing);
        expect(find.text('Написать в поддержку'), findsNothing);
      },
    );
  });

  group('пустых строк нет', () {
    final variants = <String, ClientProfile>{
      'всё': profileWith(SubscriptionStatus.active),
      'только подписка': profile(
        subscription: sub(SubscriptionStatus.active, until: null),
      ),
      'только реквизиты': profile(payment: const PaymentInfo(amountRub: 5)),
      'истекла': profile(subscription: sub(SubscriptionStatus.expired)),
    };
    variants.forEach((name, p) {
      testWidgets(name, (tester) async {
        await pumpMoreWith(tester, AuthAuthenticated(p));
        final texts = [
          for (final t in tester.widgetList<Text>(
            find.descendant(of: block, matching: find.byType(Text)),
          ))
            t.data!,
        ];
        expect(texts, isNotEmpty);
        for (final t in texts) {
          expect(t.trim(), isNotEmpty);
          expect(t, isNot(contains('null')));
          expect(t, isNot(contains('[')));
          expect(t, isNot(endsWith(': ')));
        }
        final selectable = tester.widgetList<SelectableText>(
          find.descendant(of: block, matching: find.byType(SelectableText)),
        );
        for (final s in selectable) {
          expect((s.data ?? '').trim(), isNotEmpty);
        }
      });
    });
  });

  group('раскладка: ничего не обрезается, контакт переносится по словам', () {
    for (final width in [360.0, 402.0]) {
      for (final scale in [1.0, 2.0, maxIosScale]) {
        testWidgets('ширина $width, масштаб $scale', (tester) async {
          final p = ClientProfile(
            name: 'ООО Ромашка',
            industry: 'Розница',
            subscription: sub(SubscriptionStatus.active),
            payment: const PaymentInfo(
              sbpPhone: '+7 900 000-00-00',
              amountRub: 15000,
              supportContact: longContact,
            ),
          );
          await pumpMoreWith(
            tester,
            AuthAuthenticated(p),
            width: width,
            height: 4000,
            scale: scale,
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          final fit = selectableFit(
            tester,
            find.byKey(const Key('support-contact')),
          );
          expect(
            fit.actualHeight,
            closeTo(fit.painterHeight, 0.5),
            reason: 'раскладки разошлись',
          );
          expect(fit.maxLines, isNull);
          expect(
            fit.broken.difference(fit.tooWide),
            isEmpty,
            reason: 'разорвано ${fit.broken}, шире колонки ${fit.tooWide}',
          );
          expect(fit.rect.left, greaterThanOrEqualTo(-0.5));
          expect(fit.rect.right, lessThanOrEqualTo(width + 0.5));
          final tooWide = {for (final f in wordsThatDoNotFit(tester)) f.word};
          expect(brokenWords(tester), tooWide);
          if (scale < 3) {
            expect(tooWide, isEmpty, reason: '${wordsThatDoNotFit(tester)}');
          }
          // плашка статуса не вылезает из карточки
          final card = tester.getRect(
            find.byKey(const Key('subscription-block')),
          );
          final chip = tester.getRect(statusChip);
          expect(chip.right, lessThanOrEqualTo(card.right + 0.5));
          expect(chip.left, greaterThanOrEqualTo(card.left - 0.5));
        });
      }
    }
  });

  group('доступность', () {
    testWidgets('значки плашки не читаются, статус читается текстом', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpMoreWith(
        tester,
        AuthAuthenticated(profileWith(SubscriptionStatus.active)),
      );
      // карточка читается одним блоком: название, сфера, подписка; значки в чтение не попадают
      final label = tester.getSemantics(statusChip).label;
      expect(label, contains('Подписка\nАктивна\n'));
      expect(label, isNot(contains('check')));
      expect(label, isNot(contains('error')));
      handle.dispose();
    });
  });

  testWidgets(
    'контакт на «Ещё» — отдельный узел семантики (не вливается в карточку): значение, долгое нажатие, область не меньше 48',
    (tester) async {
      final handle = tester.ensureSemantics();
      await pumpMoreWith(
        tester,
        AuthAuthenticated(profileWith(SubscriptionStatus.active)),
      );
      final node = tester.getSemantics(
        find.byKey(const Key('support-contact')),
      );
      final data = node.getSemanticsData();
      expect(data.value, contains('@support_example'));
      expect(data.hasAction(SemanticsAction.longPress), isTrue);
      expect(node.rect.height, greaterThanOrEqualTo(48));
      expect(
        data.label,
        isNot(contains('Подписка')),
        reason: 'узел контакта не слит с блоком карточки',
      );
      handle.dispose();
    },
  );

  group(
    'области нажатия на «Ещё» (экран высокий: ничего не на границе прокрутки)',
    () {
      // Проверка нажатия пропускает узлы у границ прокручиваемой области; на высоком экране весь список в кадре, и контакт
      // поддержки (выделяемый текст с «долгим нажатием») проверяется наверняка.
      for (final width in [320.0, 360.0, 402.0]) {
        for (final scale in [1.0, 2.0, maxIosScale]) {
          for (final (name, profile) in [
            ('всё', profileWith(SubscriptionStatus.active)),
            (
              'длинный контакт',
              profileWith(
                SubscriptionStatus.active,
                payment: const PaymentInfo(
                  sbpPhone: '+7 900 000-00-00',
                  amountRub: 15000,
                  supportContact: longContact,
                ),
              ),
            ),
          ]) {
            testWidgets('${width.toInt()}, масштаб $scale, $name', (
              tester,
            ) async {
              final handle = tester.ensureSemantics();
              await pumpMoreWith(
                tester,
                AuthAuthenticated(profile),
                width: width,
                height: 6000,
                scale: scale,
              );
              expect(find.byKey(const Key('support-contact')), findsOneWidget);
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
            });
          }
        }
      }
    },
  );
}
