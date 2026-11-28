import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/overview/data/overview_api.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:mocktail/mocktail.dart';

class MockOverviewApi extends Mock implements OverviewApi {}

final CalendarDate sampleDate = CalendarDate(2026, 9, 29);
final CalendarDate sampleDayBefore = CalendarDate(2026, 9, 28);

CalendarDate dateOf(String text) => CalendarDate.tryParse(text)!;

const String sampleMain = 'Всё стабильно: ничего тревожного не найдено.';

InsightCard card({
  InsightStatus status = InsightStatus.allClear,
  InsightVariant variant = InsightVariant.calm,
  String main = sampleMain,
  List<String> notes = const [],
  List<String> others = const [],
  bool othersUnreadable = false,
  InsightRule rule = InsightRule.unknown,
  CalendarDate? asOf,
}) => InsightCard(
  rule: rule,
  status: status,
  variant: variant,
  main: main,
  notes: notes,
  others: others,
  othersUnreadable: othersUnreadable,
  asOf: status == InsightStatus.noData ? null : (asOf ?? sampleDate),
);

BalanceSummary balance({
  int kopecks = 150012345,
  int? change = 2500000,
  CalendarDate? asOf,
}) => BalanceSummary(
  asOf: asOf ?? sampleDate,
  balanceKopecks: kopecks,
  change30dKopecks: change,
);

/// Фальшивый `OverviewApi` с разумными умолчаниями: оба запроса удаются. Счётчики запросов — в `verify`.
class OverviewFixture {
  OverviewFixture({
    InsightCard? insight,
    BalanceSummary? balanceValue,
    Highlights? highlightsValue,
  }) {
    insightReturns(insight ?? card());
    balanceReturns(balanceValue ?? balance());
    highlightsReturns(highlightsValue ?? Highlights.none);
  }

  final MockOverviewApi api = MockOverviewApi();

  void insightReturns(InsightCard value) =>
      when(api.dailyInsight).thenAnswer((_) async => value);

  void balanceReturns(BalanceSummary value) =>
      when(api.balance).thenAnswer((_) async => value);

  void highlightsReturns(Highlights value) =>
      when(api.highlights).thenAnswer((_) async => value);

  void highlightsThrows(Object error) =>
      when(api.highlights).thenAnswer((_) async => throw error);

  void insightThrows(Object error) =>
      when(api.dailyInsight).thenAnswer((_) async => throw error);

  void balanceThrows(Object error) =>
      when(api.balance).thenAnswer((_) async => throw error);

  int get insightCalls => verify(api.dailyInsight).callCount;
  int get balanceCalls => verify(api.balance).callCount;
  int get highlightsCalls => verify(api.highlights).callCount;
}
