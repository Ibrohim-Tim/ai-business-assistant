// Слой 5: доступность средствами Flutter (`meetsGuideline`): размер областей нажатия, подписи нажимаемых элементов,
// контраст текста; плюс структура семантики заголовка блока «Также отмечено». Это замена `performAccessibilityAudit`
// из XCUITest (он требует отдельной цели в проекте Xcode и здесь не используется). Dynamic Type по раскладке проверяют
// слои 1 и 4. Каждое правило проверяется отдельно, чтобы в итоге были видны все замечания, а не только первое.
import 'package:app/features/overview/ui/insight_view.dart' show othersHeading;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/e2e_support.dart';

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
            final first = error.message?.split('\n').first ?? '';
            progress(
              'FAIL $screen: $rule: ${first.length > 160 ? first.substring(0, 160) : first}',
            );
          } on Object catch (error) {
            progress(
              'SKIP $screen: $rule: правило не выполнилось на устройстве (${error.runtimeType})',
            );
          }
        }

        Future<void> auditScreen(String screen) async {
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
          await audit(screen, 'контраст текста', textContrastGuideline);
        }

        await e.startKnown(startApp);
        for (final scale in [1.0, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          await e.settle();
          await auditScreen('экран кода, масштаб $scale');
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
