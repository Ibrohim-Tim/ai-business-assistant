import 'package:app/app/shell.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/more/ui/more_screen.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show nav, openTab, pumpShell;
import '../../../support/auth_fixture.dart';
import '../../../support/roboto.dart';
import '../../subscription/ui/expired_screen_test.dart' show longContact;
import '../../../support/logout_helpers.dart';

// «Ещё» стала длинной (блок подписки, «Оплата по СБП», «Поддержка»), а список ленивый: при крупном шрифте «Выйти» лежит
// ниже первого экрана и не построена, пока до неё не докрутили. Здесь «Выйти» проверяется в настоящей оболочке с нижней
// панелью: достижима прокруткой, видна целиком над панелью, область нажатия не меньше 44 pt и нажатие доходит до выхода.
// Правила нажатия (iOS 44 pt, Android 48 dp, подписи) проверяются на всём экране «Ещё».

const double maxIosScale = 3.1176;

/// Размеры экранов: узкий телефон и телефон Pro; высота — как у реального экрана (первый экран «Ещё» её не вмещает).
const List<(double, double)> sizes = [(360, 640), (402, 874)];
const List<double> scales = [1.0, 2.0, maxIosScale];

ClientProfile fullProfile({String contact = '@support_example'}) => profileWith(
  SubscriptionStatus.active,
  payment: PaymentInfo(
    sbpPhone: '+7 900 000-00-00',
    amountRub: 15000,
    supportContact: contact,
  ),
);

Finder get moreList => find.descendant(
  of: find.byType(MoreScreen),
  matching: find.byType(Scrollable),
);

void main() {
  setUpAll(loadRoboto);

  group('«Выйти» достижима прокруткой, в зоне нажатия не меньше 44 pt', () {
    for (final (width, height) in sizes) {
      for (final scale in scales) {
        for (final (name, profile) in [
          ('подписка и реквизиты', fullProfile()),
          ('длинный контакт', fullProfile(contact: longContact)),
          ('без подписки', testProfile),
        ]) {
          testWidgets(
            '${width.toInt()}×${height.toInt()}, масштаб $scale, $name',
            (tester) async {
              final f = AuthFixture()..meReturns(profile);
              await pumpShell(
                tester,
                size: Size(width, height),
                textScale: scale,
                authFixture: f,
              );
              await openTab(tester, 'Ещё');
              final logout = find.byKey(const Key('logout'));
              // ленивый список: «Выйти» может быть не построена, пока не докрутили
              await tester.scrollUntilVisible(
                logout,
                120,
                scrollable: moreList.first,
              );
              await tester.pumpAndSettle();
              expect(find.text(logoutLabel), findsOneWidget);
              final row = tester.getRect(logout);
              final bar = tester.getRect(find.byType(AppNavBar));
              expect(
                row.top,
                greaterThanOrEqualTo(0),
                reason: '«Выйти» целиком под верхним краем',
              );
              expect(
                row.bottom,
                lessThanOrEqualTo(bar.top),
                reason: '«Выйти» целиком над нижней панелью, не под ней',
              );
              expect(row.left, greaterThanOrEqualTo(0));
              expect(row.right, lessThanOrEqualTo(width));
              expect(
                row.height,
                greaterThanOrEqualTo(44),
                reason: 'высота зоны',
              );
              expect(
                row.width,
                greaterThanOrEqualTo(44),
                reason: 'ширина зоны',
              );
              expect(tester.takeException(), isNull);

              // зона нажатия работает: тап по краю строки доходит до выхода
              await tester.tapAt(Offset(row.right - 4, row.center.dy));
              await confirmLogoutDialog(tester);
              await tester.pumpAndSettle();
              verify(() => f.api.logout()).called(1);
            },
          );
        }
      }
    }

    testWidgets(
      'на первом экране при крупном шрифте «Выйти» не построена: без прокрутки её нет (поэтому тесты докручивают)',
      (tester) async {
        final f = AuthFixture()..meReturns(fullProfile(contact: longContact));
        await pumpShell(
          tester,
          size: const Size(360, 640),
          textScale: maxIosScale,
          authFixture: f,
        );
        await openTab(tester, 'Ещё');
        expect(find.byKey(const Key('logout')), findsNothing);
        expect(nav('Ещё'), findsOneWidget);
      },
    );
  });

  group('правила нажатия на «Ещё» (iOS 44 pt, Android 48 dp, подписи)', () {
    for (final (width, height) in sizes) {
      for (final scale in scales) {
        for (final (name, profile) in [
          ('подписка и реквизиты', fullProfile()),
          ('длинный контакт', fullProfile(contact: longContact)),
          (
            'только контакт',
            const ClientProfile(
              name: 'ООО Ромашка',
              industry: 'Розница',
              payment: PaymentInfo(supportContact: '@support_example'),
            ),
          ),
          ('без подписки', testProfile),
        ]) {
          testWidgets(
            '${width.toInt()}×${height.toInt()}, масштаб $scale, $name',
            (tester) async {
              final semantics = tester.ensureSemantics();
              final f = AuthFixture()..meReturns(profile);
              await pumpShell(
                tester,
                size: Size(width, height),
                textScale: scale,
                authFixture: f,
              );
              await openTab(tester, 'Ещё');
              // проверка на каждой остановке прокрутки: контакт и «Выйти» попадают в разные кадры
              Future<void> check() async {
                await expectLater(
                  tester,
                  meetsGuideline(iOSTapTargetGuideline),
                );
                await expectLater(
                  tester,
                  meetsGuideline(androidTapTargetGuideline),
                );
                await expectLater(
                  tester,
                  meetsGuideline(labeledTapTargetGuideline),
                );
              }

              await check();
              final list = moreList.first;
              final position = tester.state<ScrollableState>(list).position;
              // шаг конечный: список, который не прокручивается, не должен зациклить тест
              for (var step = 0; step < 80; step++) {
                if (position.pixels >= position.maxScrollExtent) break;
                final before = position.pixels;
                await tester.drag(list, const Offset(0, -120));
                await tester.pumpAndSettle();
                await check();
                if (position.pixels == before) break;
              }
              semantics.dispose();
            },
          );
        }
      }
    }
  });
}
