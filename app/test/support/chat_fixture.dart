import 'package:app/features/chat/data/chat_api.dart';
import 'package:app/features/chat/data/chat_models.dart';
import 'package:mocktail/mocktail.dart';

class MockChatApi extends Mock implements ChatApi {}

/// Ответ `ok` с главной цифрой и датой данных (вымышленные значения).
ChatAnswer okAnswer({
  String title = 'Показываю: остаток на счетах',
  String label = 'Остаток на счетах',
  String value = '412 300 ₽',
  List<ChatChip> suggestions = const [
    ChatChip(label: 'На сколько хватит денег?', intent: 'balance_runway'),
  ],
}) => ChatAnswer(
  status: ChatStatus.ok,
  intent: 'balance_now',
  title: title,
  headline: ChatHeadline(label: label, value: value),
  asOf: '2026-09-29',
  dataLine: 'Данные на 29 сентября 2026 года',
  suggestions: suggestions,
);

/// Фальшивый `ChatApi`: по умолчанию на любой вопрос и чип отвечает [okAnswer]. Список [asked] хранит вопросы в порядке запросов
/// (текст вопроса или подпись чипа).
class ChatFixture {
  ChatFixture() {
    registerFallbackValue(const ChatChip(label: '', intent: ''));
    returns(okAnswer());
  }

  final MockChatApi api = MockChatApi();
  final List<String> asked = [];

  void returns(ChatAnswer value) {
    when(() => api.askQuestion(any())).thenAnswer((i) async {
      asked.add(i.positionalArguments.first as String);
      return value;
    });
    when(() => api.askChip(any())).thenAnswer((i) async {
      asked.add((i.positionalArguments.first as ChatChip).label);
      return value;
    });
  }

  /// Ответ зависит от вопроса: [answer] получает текст вопроса или подпись чипа (как сервер, который отвечает по смыслу).
  void respond(ChatAnswer Function(String asked) answer) {
    when(() => api.askQuestion(any())).thenAnswer((i) async {
      final q = i.positionalArguments.first as String;
      asked.add(q);
      return answer(q);
    });
    when(() => api.askChip(any())).thenAnswer((i) async {
      final q = (i.positionalArguments.first as ChatChip).label;
      asked.add(q);
      return answer(q);
    });
  }

  void throws(Object error) {
    when(() => api.askQuestion(any())).thenAnswer((i) async {
      asked.add(i.positionalArguments.first as String);
      throw error;
    });
    when(() => api.askChip(any())).thenAnswer((i) async {
      asked.add((i.positionalArguments.first as ChatChip).label);
      throw error;
    });
  }

  int get questionCalls => verify(() => api.askQuestion(any())).callCount;
  int get chipCalls => verify(() => api.askChip(any())).callCount;
}
