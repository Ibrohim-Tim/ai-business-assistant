import 'package:app/app/open_card.dart';
import 'package:app/app/router.dart' show DetailOrigin;
import 'package:app/app/theme.dart';
import 'package:app/features/charts/ui/chart_details.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/overview/ui/balance_view.dart';
import 'package:app/features/overview/ui/insight_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/overview_fixture.dart';
import '../support/roboto.dart';

// Карточка «Обзора», ведущая в подробности (`OpenCard`), сама по себе, без роутера и оболочки; и запасной переход кнопки
// «назад», когда под экраном подробностей нет другой страницы.

Future<void> pumpCard(WidgetTester tester, Widget card) => tester.pumpWidget(
  MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(body: Center(child: card)),
  ),
);

/// Карточка светлой темы без контекста: тест проверяет область нажатия и шеврон, а не цвета темы.
BoxDecoration _card() => BoxDecoration(
  color: AppColors.card,
  borderRadius: BorderRadius.circular(cardRadius),
  border: Border.all(color: AppColors.cardBorder),
);

void main() {
  setUpAll(loadRoboto);

  group('OpenCard', () {
    testWidgets('даже с крошечным содержимым область не меньше 48 по высоте', (
      tester,
    ) async {
      await pumpCard(
        tester,
        OpenCard(
          decoration: _card(),
          padding: EdgeInsets.zero,
          onOpen: () {},
          child: const SizedBox(height: 4),
        ),
      );
      expect(
        tester.getSize(find.byType(InkWell)).height,
        greaterThanOrEqualTo(48),
      );
    });

    testWidgets('шеврон акцентного цвета', (tester) async {
      await pumpCard(
        tester,
        OpenCard(
          decoration: _card(),
          onOpen: () {},
          child: const Text('Текст'),
        ),
      );
      final icon = tester.widget<Icon>(
        find.byIcon(Icons.chevron_right_rounded),
      );
      expect(icon.color, AppColors.accent);
      expect(icon.size, 24);
    });

    testWidgets(
      'нажатие вызывает переход, а без onOpen нет ни шеврона, ни нажатия',
      (tester) async {
        var opened = 0;
        await pumpCard(
          tester,
          OpenCard(
            decoration: _card(),
            onOpen: () => opened++,
            child: const Text('Текст'),
          ),
        );
        await tester.tap(find.text('Текст'));
        expect(opened, 1);
        await pumpCard(
          tester,
          OpenCard(decoration: _card(), child: const Text('Текст')),
        );
        expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
        expect(find.byType(InkWell), findsNothing);
      },
    );

    testWidgets(
      'карточка остатка и карточка находки без onOpen — без шеврона и нажатия',
      (tester) async {
        await pumpCard(
          tester,
          const BalanceView(balanceKopecks: 100000, change30dKopecks: null),
        );
        expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
        expect(find.byType(InkWell), findsNothing);
        await pumpCard(
          tester,
          InsightCardView(
            card: card(
              status: InsightStatus.flag,
              variant: InsightVariant.alert,
              main: 'Находка.',
            ),
          ),
        );
        expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
        expect(find.byType(InkWell), findsNothing);
      },
    );

    testWidgets('с onOpen шеврон и нажатие есть у обеих карточек', (
      tester,
    ) async {
      var opened = 0;
      await pumpCard(
        tester,
        BalanceView(
          balanceKopecks: 100000,
          change30dKopecks: null,
          onOpen: () => opened++,
        ),
      );
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
      await tester.tap(find.byKey(const Key('balance-card')));
      expect(opened, 1);
      await pumpCard(
        tester,
        InsightCardView(
          card: card(
            status: InsightStatus.flag,
            variant: InsightVariant.alert,
            main: 'Находка.',
          ),
          onOpen: () => opened++,
        ),
      );
      await tester.tap(find.byKey(const Key('insight-card')));
      expect(opened, 2);
    });
  });

  group('«назад» без страницы под подробностями', () {
    Future<GoRouter> pumpSolo(WidgetTester tester, DetailOrigin origin) async {
      final router = GoRouter(
        initialLocation: '/solo',
        routes: [
          GoRoute(
            path: '/solo',
            builder: (_, _) => DetailOriginScope(
              origin: origin,
              child: ChartDetailPage(
                title: 'Подробности',
                onRefresh: () async {},
                children: const [],
              ),
            ),
          ),
          GoRoute(path: '/home', builder: (_, _) => const Text('ОБЗОР')),
          GoRoute(path: '/charts', builder: (_, _) => const Text('ГРАФИКИ')),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(theme: buildAppTheme(), routerConfig: router),
      );
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets('открыто с «Обзора»: переход на «Обзор»', (tester) async {
      await pumpSolo(tester, DetailOrigin.overview);
      await tester.tap(find.byKey(const Key('detail-back')));
      await tester.pumpAndSettle();
      expect(find.text('ОБЗОР'), findsOneWidget);
      expect(find.text('ГРАФИКИ'), findsNothing);
    });

    testWidgets('открыто с «Графиков»: переход на вкладку «Графики»', (
      tester,
    ) async {
      await pumpSolo(tester, DetailOrigin.charts);
      await tester.tap(find.byKey(const Key('detail-back')));
      await tester.pumpAndSettle();
      expect(find.text('ГРАФИКИ'), findsOneWidget);
      expect(find.text('ОБЗОР'), findsNothing);
    });
  });
}
