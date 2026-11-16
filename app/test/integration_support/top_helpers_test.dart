import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../integration_test/support/e2e_support.dart';

// Помощники слоёв для верха ленивых списков на настоящем ленивом списке: плашка и подпись стоят в начале, после прокрутки вниз
// их нет в дереве. Помощник сначала возвращает список к началу, поэтому проверка проходит и после прокрутки; без возврата падала бы.

Widget list({
  int length = 60,
  bool stale = true,
  bool card = true,
  double noticeHeight = 120,
}) => MaterialApp(
  home: Scaffold(
    body: ListView(
      children: [
        if (stale)
          SizedBox(
            key: const Key('stale-notice'),
            height: noticeHeight,
            child: const Text('Данные на 29 сентября 2026. Они могли устареть'),
          ),
        const SizedBox(
          key: Key('freshness'),
          height: 20,
          child: Text('Данные на 29 сентября 2026'),
        ),
        for (var i = 0; i < length; i++)
          SizedBox(
            key: card && i == 40 ? const Key('insight-card') : null,
            height: 100,
            child: Text('строка $i'),
          ),
      ],
    ),
  ),
);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<E2e> start(WidgetTester tester, Widget app) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
    await tester.pumpWidget(app);
    return E2e(tester, binding, layer: 'zz');
  }

  final notice = find.byKey(const Key('stale-notice'));

  testWidgets(
    'после прокрутки вниз плашки в дереве нет, а помощник её находит (возврат к началу)',
    (tester) async {
      final e = await start(tester, list());
      expect(notice, findsOneWidget);
      e.position().jumpTo(e.position().maxScrollExtent);
      await tester.pump();
      expect(
        notice,
        findsNothing,
        reason: 'ленивый список: сверху не построено',
      );
      await e.expectStaleNotice(stale: true, screen: 'Обзор');
      expect(e.position().pixels, 0);
      expect(notice, findsOneWidget);
    },
  );

  testWidgets(
    'нет плашки: помощник проверяет отсутствие тоже после возврата к началу',
    (tester) async {
      final e = await start(tester, list(stale: false));
      e.position().jumpTo(e.position().maxScrollExtent);
      await tester.pump();
      await e.expectStaleNotice(stale: false, screen: 'Обзор');
      expect(e.position().pixels, 0);
    },
  );

  testWidgets('подпись свежести и текст плашки проверяются в начале списка', (
    tester,
  ) async {
    final e = await start(tester, list(stale: false));
    e.position().jumpTo(e.position().maxScrollExtent);
    await tester.pump();
    await e.expectFreshnessLabel(screen: 'Сроки');
    final e2 = await start(tester, list());
    e2.position().jumpTo(e2.position().maxScrollExtent);
    await tester.pump();
    await e2.expectStaleNotice(
      stale: true,
      screen: 'Сроки',
      text: 'Данные на 29 сентября 2026. Они могли устареть',
    );
  });

  testWidgets('семантическая подпись плашки читается после возврата к началу', (
    tester,
  ) async {
    final e = await start(tester, list(stale: false));
    expect(await e.staleNoticeSemanticsLabel(), isNull);
    final e2 = await start(tester, list());
    e2.position().jumpTo(e2.position().maxScrollExtent);
    await tester.pump();
    expect(await e2.staleNoticeSemanticsLabel(), isNotNull);
  });

  testWidgets(
    'revealInList: далёкий элемент не построен, помощник его показывает',
    (tester) async {
      final e = await start(tester, list());
      final far = find.text('строка 50');
      expect(far, findsNothing);
      await e.revealInList(far, name: 'строка 50');
      expect(far, findsOneWidget);
    },
  );

  testWidgets(
    'expectNoticeAbove: высокая плашка (на крупном шрифте) выше далёкого элемента, смещение прокрутки учитывается',
    (tester) async {
      final e = await start(tester, list(noticeHeight: 700));
      // без учёта смещения прокрутки верх элемента на экране (около 600) оказался бы выше низа плашки (700): ложное падение
      await e.expectNoticeAbove(find.text('строка 3'), name: 'строка 3');
    },
  );

  testWidgets(
    'pumpUntilCard: карточка за краем первого экрана показывается докруткой, потом список возвращается к началу',
    (tester) async {
      final e = await start(tester, list());
      expect(find.byKey(const Key('insight-card')), findsNothing);
      await e.pumpUntilCard();
      expect(
        find.byKey(const Key('insight-card')),
        findsNothing,
        reason: 'после находки список вернулся к началу',
      );
      expect(e.position().pixels, 0);
    },
  );

  testWidgets('expectOverviewCard: проверка идёт от начала списка', (
    tester,
  ) async {
    final e = await start(tester, list(card: false));
    e.position().jumpTo(e.position().maxScrollExtent);
    await tester.pump();
    await e.expectOverviewCard(findsNothing);
    expect(e.position().pixels, 0);
  });

  testWidgets('scrollTop возвращает к началу и проверяет, что осталось', (
    tester,
  ) async {
    final e = await start(tester, list());
    e.position().jumpTo(2000);
    await tester.pump();
    await e.scrollTop();
    expect(e.position().pixels, 0);
  });
}
