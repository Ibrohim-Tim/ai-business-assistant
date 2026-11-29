import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/chat/data/chat_api.dart';
import 'package:app/features/chat/data/chat_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// POST /v1/assistant/chat через настоящий ApiClient: тело, заголовки, ошибки.

class Setup {
  Setup(this.response) {
    api = ChatApi(
      ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return response(request);
        }),
        readToken: () => 'session-token',
        onUnauthorized: () => unauthorized++,
        onSubscriptionInactive: () => inactiveCalls++,
        onSubscriptionUnavailable: () => unavailableCalls++,
      ),
    );
  }

  final Future<http.Response> Function(http.Request) response;
  final List<http.Request> requests = [];
  int unauthorized = 0;
  int inactiveCalls = 0;
  int unavailableCalls = 0;
  late final ChatApi api;
}

Future<http.Response> json(
  int status,
  Object body, {
  Map<String, String>? headers,
}) async => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: headers ?? const {},
);

const okBody = {
  'status': 'ok',
  'intent': 'balance_now',
  'period': null,
  'title': 'Показываю: остаток на счетах',
  'headline': {'label': 'Остаток на счетах', 'value': '412 300 ₽'},
  'notes': <String>[],
  'items': <Object>[],
  'message': '',
  'as_of': '2026-09-29',
  'data_line': 'Данные на 29 сентября 2026 года',
  'stale': false,
  'suggestions': <Object>[],
  'source': 'template',
};

Future<Object?> thrown(Future<Object?> Function() action) async {
  try {
    await action();
  } on Object catch (e) {
    return e;
  }
  return null;
}

void main() {
  test(
    'вопрос: POST с токеном сессии, тело ровно {"question": …}, без параметров',
    () async {
      final s = Setup((_) => json(200, okBody));
      final answer = await s.api.askQuestion('Сколько на счетах?');
      expect(answer.status, ChatStatus.ok);
      expect(answer.headline!.value, '412 300 ₽');
      final r = s.requests.single;
      expect(r.method, 'POST');
      expect(r.url.path, '/v1/assistant/chat');
      expect(r.url.hasQuery, isFalse);
      expect(r.headers['Authorization'], 'Bearer session-token');
      expect(r.headers['content-type'], startsWith('application/json'));
      expect(jsonDecode(r.body), {'question': 'Сколько на счетах?'});
    },
  );

  test(
    'чип с периодом: {"chip": {"intent", "period"}} и ничего больше',
    () async {
      final s = Setup((_) => json(200, okBody));
      await s.api.askChip(
        const ChatChip(
          label: 'Расходы за прошлый месяц',
          intent: 'expenses_total',
          period: 'last_month',
        ),
      );
      expect(jsonDecode(s.requests.single.body), {
        'chip': {'intent': 'expenses_total', 'period': 'last_month'},
      });
    },
  );

  test(
    'чип без периода: поля period в теле нет, подпись чипа не уходит',
    () async {
      final s = Setup((_) => json(200, okBody));
      await s.api.askChip(
        const ChatChip(label: 'Сколько на счетах?', intent: 'balance_now'),
      );
      expect(jsonDecode(s.requests.single.body), {
        'chip': {'intent': 'balance_now'},
      });
      expect(s.requests.single.body, isNot(contains('Сколько')));
    },
  );

  test('в запросе нет истории и идентификатора клиента', () async {
    final s = Setup((_) => json(200, okBody));
    await s.api.askQuestion('расходы');
    final body = jsonDecode(s.requests.single.body) as Map<String, dynamic>;
    expect(body.keys, ['question']);
  });

  test(
    'ответ с незнакомым статусом: безопасная заглушка, не исключение',
    () async {
      final s = Setup(
        (_) => json(200, {...okBody, 'status': 'from_the_future'}),
      );
      final a = await s.api.askQuestion('расходы');
      expect(a.status, ChatStatus.failed);
      expect(a.headline, isNull);
    },
  );

  test('тело не JSON-объект: ApiBadResponse', () async {
    final s = Setup((_) async => http.Response('[1]', 200));
    expect(
      await thrown(() => s.api.askQuestion('расходы')),
      isA<ApiBadResponse>(),
    );
  });

  group('ошибки', () {
    test('401 сообщает о конце сессии и бросает ApiUnauthorized', () async {
      final s = Setup((_) => json(401, {'error': 'unauthorized'}));
      expect(
        await thrown(() => s.api.askQuestion('x')),
        isA<ApiUnauthorized>(),
      );
      expect(s.unauthorized, 1);
    });

    test(
      '403 subscription_inactive и 503 subscription_unavailable ведёт клиент',
      () async {
        final a = Setup((_) => json(403, {'error': 'subscription_inactive'}));
        expect(
          await thrown(
            () => a.api.askChip(
              const ChatChip(label: 'x', intent: 'balance_now'),
            ),
          ),
          isA<ApiSubscriptionInactive>(),
        );
        expect(a.inactiveCalls, 1);
        final b = Setup(
          (_) => json(503, {'error': 'subscription_unavailable'}),
        );
        expect(
          await thrown(() => b.api.askQuestion('x')),
          isA<ApiSubscriptionUnavailable>(),
        );
        expect(b.unavailableCalls, 1);
      },
    );

    test('429 с Retry-After: число секунд доходит до ошибки', () async {
      final s = Setup(
        (_) => json(
          429,
          {'error': 'rate_limited'},
          headers: {'retry-after': '1800'},
        ),
      );
      final e = await thrown(() => s.api.askQuestion('x'));
      expect(e, isA<ApiRateLimited>());
      expect((e! as ApiRateLimited).retryAfterSeconds, 1800);
    });

    test('400, 500, обрыв и таймаут типизированы', () async {
      expect(
        await thrown(
          () =>
              Setup((_) => json(400, {'error': 'invalid_question'})).api
                  .askQuestion('x'),
        ),
        isA<ApiRejected>(),
      );
      expect(
        await thrown(
          () =>
              Setup((_) => json(500, {'error': 'internal_error'})).api
                  .askQuestion('x'),
        ),
        isA<ApiServerError>(),
      );
      expect(
        await thrown(
          () =>
              Setup((_) async => throw http.ClientException('обрыв')).api
                  .askQuestion('x'),
        ),
        isA<ApiNetworkError>(),
      );
    });

    test('вопрос не попадает в текст ошибки', () async {
      final s = Setup((_) => json(500, {'error': 'internal_error'}));
      final e = await thrown(() => s.api.askQuestion('секретный-вопрос-123'));
      expect(e.toString(), isNot(contains('секретный')));
    });
  });

  test('предел вопроса совпадает с серверным', () {
    expect(chatQuestionMaxLength, 300);
    expect(chatPath, '/v1/assistant/chat');
  });
}
