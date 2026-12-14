import 'package:app/features/control/data/control_models.dart' show Importance;
import 'package:app/features/messages/data/messages_api.dart';
import 'package:app/features/messages/data/messages_models.dart';
import 'package:mocktail/mocktail.dart';

import 'deadlines_fixture.dart';

class MockMessagesApi extends Mock implements MessagesApi {}

/// Реестр сообщений для напоминаний: сообщения с датой строятся из сроков прежней фикстуры «Сроков» (названия, дни и суммы те же), а
/// ошибки и счётчик вызовов остаются у неё. Так проверки расписания не зависят от того, откуда оно получает сроки.
class ReminderMessagesFixture {
  ReminderMessagesFixture(this.deadlines) {
    when(
      () => api.screen(
        any(),
        period: any(named: 'period'),
        all: any(named: 'all'),
      ),
    ).thenAnswer((call) async {
      screens.add((
        call.positionalArguments.single as String,
        call.namedArguments[#all] as bool,
      ));
      final report = await deadlines.api.deadlines();
      return ScreenMessages(
        items: [
          for (final it in report.items)
            ScreenMessage(
              id: 'deadline.due',
              key: 'deadline.due|${it.title}|${it.dueDate}',
              importance: Importance.info,
              text: it.title,
              amountKopecks: it.amountKopecks,
              title: it.title,
              dueDate: it.dueDate,
            ),
        ],
        more: 0,
      );
    });
  }

  final DeadlinesFixture deadlines;
  final MockMessagesApi api = MockMessagesApi();
  final screens = <(String, bool)>[];
}
