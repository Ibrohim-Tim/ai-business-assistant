import 'package:app/app/section_problem.dart';
import 'package:app/app/section_view.dart';
import 'package:app/app/skeleton_layouts.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/state/section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<int> _pump(
  WidgetTester tester,
  Section<int> section, {
  Widget skeleton = const DetailSkeleton(),
}) async {
  var retries = 0;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SectionView<int>(
            section: section,
            onRetry: () => retries++,
            skeleton: skeleton,
            builder: (n) => Text('данные $n', key: const Key('body')),
          ),
        ),
      ),
    ),
  );
  return retries;
}

void main() {
  testWidgets('данные: тело без ошибки', (tester) async {
    await _pump(tester, const Section<int>(data: 5));
    expect(find.text('данные 5'), findsOneWidget);
    expect(find.byType(SectionProblem), findsNothing);
    expect(find.byType(DetailSkeleton), findsNothing);
  });

  testWidgets('данные и сбой обновления: тело и строка «устарело»', (
    tester,
  ) async {
    await _pump(
      tester,
      const Section<int>(data: 5, failure: SectionFailure.network),
    );
    expect(find.text('данные 5'), findsOneWidget);
    final problem = tester.widget<SectionProblem>(find.byType(SectionProblem));
    expect(problem.stale, isTrue);
    expect(problem.failure, SectionFailure.network);
  });

  testWidgets('сбой без данных: ошибка с «Повторить», не устаревшая', (
    tester,
  ) async {
    await _pump(tester, const Section<int>(failure: SectionFailure.server));
    expect(find.byKey(const Key('body')), findsNothing);
    final problem = tester.widget<SectionProblem>(find.byType(SectionProblem));
    expect(problem.stale, isFalse);
  });

  testWidgets('«Повторить» вызывает onRetry', (tester) async {
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SectionView<int>(
            section: const Section<int>(failure: SectionFailure.server),
            onRetry: () => retries++,
            builder: (n) => Text('$n'),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(OutlinedButton));
    expect(retries, 1);
  });

  testWidgets('загрузка: скелетон по умолчанию и свой', (tester) async {
    await _pump(tester, const Section<int>.loading());
    expect(find.byType(DetailSkeleton), findsOneWidget);
    await _pump(
      tester,
      const Section<int>.loading(),
      skeleton: const SizedBox(key: Key('own'), height: 10),
    );
    expect(find.byKey(const Key('own')), findsOneWidget);
    expect(find.byType(DetailSkeleton), findsNothing);
  });

  testWidgets('секция остановлена: ничего не рисуется', (tester) async {
    await _pump(tester, const Section<int>());
    expect(find.byKey(const Key('body')), findsNothing);
    expect(find.byType(SectionProblem), findsNothing);
    expect(find.byType(DetailSkeleton), findsNothing);
  });

  testWidgets('загрузка при уже имеющихся данных показывает данные', (
    tester,
  ) async {
    await _pump(tester, const Section<int>(data: 3, loading: true));
    expect(find.text('данные 3'), findsOneWidget);
    expect(find.byType(DetailSkeleton), findsNothing);
  });
}
