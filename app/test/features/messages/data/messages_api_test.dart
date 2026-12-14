import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/features/messages/data/messages_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Rig {
  _Rig() {
    api = MessagesApi(
      ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response.bytes(
            utf8.encode(jsonEncode({'screen': 'tax', 'items': [], 'more': 0})),
            200,
          );
        }),
        readToken: () => 'token-1',
        onUnauthorized: () {},
      ),
    );
  }

  final requests = <http.Request>[];
  late final MessagesApi api;
}

void main() {
  test('путь один и он в списке защищённых', () {
    expect(messagesApiPath, '/v1/messages');
  });

  test(
    'экран без периода и без «все»: только screen, токен в заголовке',
    () async {
      final r = _Rig();
      await r.api.screen('tax');
      expect(r.requests.single.url.path, '/v1/messages');
      expect(r.requests.single.url.queryParameters, {'screen': 'tax'});
      expect(r.requests.single.headers['Authorization'], 'Bearer token-1');
    },
  );

  test('период и «все» передаются, когда заданы', () async {
    final r = _Rig();
    await r.api.screen('tax_usn', period: 'q1');
    await r.api.screen('tax_usn', period: 'h1', all: true);
    expect(r.requests[0].url.queryParameters, {
      'screen': 'tax_usn',
      'period': 'q1',
    });
    expect(r.requests[1].url.queryParameters, {
      'screen': 'tax_usn',
      'period': 'h1',
      'all': '1',
    });
  });
}
