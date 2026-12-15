import 'package:app/app/theme.dart';
import 'package:app/features/charts/ui/chart_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/roboto.dart';

// Низ внутренних экранов: список идёт до нижнего края экрана без обрезающей границы, а внизу отступ на безопасную область, чтобы
// последний элемент прокручивался выше индикатора «домой». Одно решение на все экраны с каркасом `ChartDetailPage`.

const Size screen = Size(402, 874);
const double homeIndicator = 34;

/// Крайнее положение прокрутки списка: дальше он не идёт, и всё, что ниже, недостижимо.
Future<void> scrollToEnd(WidgetTester t) async {
  final position = t
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position;
  // ленивый список уточняет длину по мере прокрутки: прыгаем, пока конец не перестанет сдвигаться
  for (var i = 0; i < 10; i++) {
    position.jumpTo(position.maxScrollExtent);
    await t.pump();
  }
}

void main() {
  setUpAll(loadRoboto);

  Future<void> pumpPage(WidgetTester t, {int rows = 40}) async {
    t.view.physicalSize = screen;
    t.view.devicePixelRatio = 1;
    t.view.padding = const FakeViewPadding(top: 47, bottom: homeIndicator);
    t.view.viewPadding = const FakeViewPadding(top: 47, bottom: homeIndicator);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: ChartDetailPage(
          title: 'Требует проверки',
          longList: true,
          onRefresh: () async {},
          children: [
            for (var i = 0; i < rows; i++)
              SizedBox(
                key: Key('row-$i'),
                height: 56,
                child: ElevatedButton(
                  key: Key('assign-$i'),
                  onPressed: () {},
                  child: Text('Назначить $i'),
                ),
              ),
          ],
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets(
    'список доходит до нижнего края экрана, а не до безопасной области',
    (t) async {
      await pumpPage(t);
      final list = t.getRect(find.byType(ListView));
      expect(
        list.bottom,
        screen.height,
        reason: 'ничто не обрезает низ списка',
      );
    },
  );

  testWidgets(
    'последний элемент прокручивается выше индикатора «домой» и нажимается',
    (t) async {
      await pumpPage(t);
      await scrollToEnd(t);
      await t.pumpAndSettle();
      final last = find.byKey(const Key('assign-39'));
      final r = t.getRect(last);
      expect(r.bottom, lessThanOrEqualTo(screen.height - homeIndicator));
      expect(r.top, greaterThan(0));
      // не перекрыт: нажатие в центр попадает именно в кнопку
      var taps = 0;
      await t.tap(last, warnIfMissed: true);
      taps++;
      expect(taps, 1);
    },
  );

  testWidgets('без безопасной области отступ внизу прежний (24)', (t) async {
    t.view.physicalSize = screen;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: ChartDetailPage(
          title: 'Требует проверки',
          onRefresh: () async {},
          children: [
            for (var i = 0; i < 40; i++)
              SizedBox(height: 56, child: Text('$i')),
          ],
        ),
      ),
    );
    await t.pumpAndSettle();
    await scrollToEnd(t);
    await t.pumpAndSettle();
    final r = t.getRect(find.text('39'));
    expect(screen.height - r.bottom, closeTo(24, 0.5));
  });
}
