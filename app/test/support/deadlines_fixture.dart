import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/deadlines/data/deadlines_api.dart';
import 'package:app/features/deadlines/data/deadlines_models.dart';
import 'package:mocktail/mocktail.dart';

class MockDeadlinesApi extends Mock implements DeadlinesApi {}

final CalendarDate deadlinesAsOf = CalendarDate(2026, 9, 29);

DeadlineItem deadline({
  String title = 'Платежи контрагентам',
  CalendarDate? dueDate,
  int? amount = 38000000,
  int? days = 7,
  bool nearest = false,
}) => DeadlineItem(
  title: title,
  dueDate: dueDate ?? CalendarDate(2026, 10, 6),
  amountKopecks: amount,
  daysUntilDue: days,
  isNearest: nearest,
);

/// Два срока, как в макете: ближайший с суммой и следующий с неизвестной суммой.
DeadlinesReport sampleDeadlines() => DeadlinesReport(
  asOf: deadlinesAsOf,
  items: [
    deadline(nearest: true),
    deadline(
      title: 'РСВ и 6-НДФЛ за 9 месяцев',
      dueDate: CalendarDate(2026, 10, 26),
      amount: null,
      days: 27,
    ),
  ],
);

/// Фальшивый `DeadlinesApi`: по умолчанию отвечает [sampleDeadlines].
class DeadlinesFixture {
  DeadlinesFixture({DeadlinesReport? report}) {
    returns(report ?? sampleDeadlines());
  }

  final MockDeadlinesApi api = MockDeadlinesApi();

  void returns(DeadlinesReport value) =>
      when(api.deadlines).thenAnswer((_) async => value);

  void throws(Object error) =>
      when(api.deadlines).thenAnswer((_) async => throw error);

  int get calls => verify(api.deadlines).callCount;
}
