import 'dart:convert';
import 'dart:io';

import 'package:app/core/device/device_label.dart';
import 'package:app/core/network/api_client.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:app/features/overview/bloc/overview_cubit.dart';
import 'package:app/features/overview/data/overview_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';

import '../support/capture_output.dart';

class _ThrowingStorage extends Mock implements FlutterSecureStorage {}

const code = 'K7QM-R2XD-9WPA';
const token = 'TOKEN-VALUE-5d2e8c1f';
const serverText = 'SERVER-TEXT-aa11';

void main() {
  test('активация, запросы, ошибки и хранилища ничего не выводят', () async {
    final output = await captureOutput(() async {
      for (final response in <Future<http.Response> Function(http.Request)>[
        (_) async => http.Response(
          '{"token":"$token","client_id":"c","expires_at":"x"}',
          200,
        ),
        (_) async => http.Response('{"error":"$serverText"}', 401),
        (_) async => http.Response('{"error":"$serverText"}', 429),
        (_) async => http.Response('{"error":"$serverText"}', 500),
        (_) async => http.Response(
          serverText,
          302,
          headers: {'location': 'http://x/$token'},
        ),
        (_) async => http.Response('$serverText $token', 200),
        (_) => Future.error(const SocketException('$serverText $token')),
        (_) => Future.error(http.ClientException('$serverText $token')),
      ]) {
        final client = ApiClient(
          baseUrl: Uri.parse('http://127.0.0.1:8080'),
          httpClient: MockClient(response),
          readToken: () => token,
          onUnauthorized: () {},
        );
        final overview = OverviewApi(client);
        for (final call in <Future<Object?> Function()>[
          () => client.postJson(
            activatePath,
            body: {'code': code, 'device_label': 'iOS'},
          ),
          () => client.getJson('/v1/me'),
          () => client.postJson('/v1/auth/logout'),
          overview.dailyInsight,
          overview.balance,
        ]) {
          try {
            await call();
          } on Object catch (e) {
            // ошибка штатная; печатать её тоже нельзя
            expect(e, isNotNull);
          }
        }
        // Cubit «Обзора» превращает любую ошибку в тип, ничего не печатая.
        final cubit = OverviewCubit(api: overview);
        await cubit.load();
        await cubit.close();
      }

      final storage = _ThrowingStorage();
      final failure = PlatformException(
        code: 'k',
        message: '$serverText $token',
      );
      when(() => storage.read(key: any(named: 'key'))).thenThrow(failure);
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenThrow(failure);
      when(() => storage.delete(key: any(named: 'key'))).thenThrow(failure);
      final store = SecureTokenStore(storage: storage);
      await expectLater(store.read(), throwsA(isA<TokenStoreException>()));
      await expectLater(
        store.write(token),
        throwsA(isA<TokenStoreException>()),
      );
      await expectLater(store.delete(), throwsA(isA<TokenStoreException>()));

      buildDeviceLabel(platform: 'iOS', model: token);
      await readDeviceLabel(deviceInfo: () async => throw Exception(token));
    });

    expect(output, isEmpty, reason: 'в вывод попало: $output');
  });

  // Остальные флаги несут имена контрагентов и суммы («Дебитор ООО «…» … 185 тыс. ₽»): ни читаемые, ни битые,
  // ни при отказе всей карточки они не попадают в вывод и в тексты ошибок.
  test(
    'строки others (имена, суммы) не попадают в вывод и в тексты ошибок',
    () async {
      const name = 'OTHER-NAME-7c3d';
      const sum = 'OTHER-SUM-9911';
      const line = 'Дебитор $name: $sum.';
      Map<String, Object?> card({
        Object? others = const [line],
        String main = 'Главное.',
      }) => {
        'status': 'flag',
        'variant': 'alert',
        'rule': 'receivable_overdue',
        'tone': 'alarm',
        'main': main,
        'source': 'template',
        'notes': <String>[],
        'others': others,
        'as_of': '2026-09-29',
      };

      final bodies = <String, String>{
        'читаемые строки': jsonEncode(card()),
        'битый элемент рядом со строкой': jsonEncode(
          card(
            others: [
              line,
              7,
              {'x': line},
            ],
          ),
        ),
        'others не список': jsonEncode(card(others: line)),
        'отказ всей карточки (main пуст)': jsonEncode(card(main: ' ')),
        'отказ всей карточки (тело не JSON)': '$line {',
      };

      final errors = <String>[];
      final output = await captureOutput(() async {
        for (final body in bodies.values) {
          final client = ApiClient(
            baseUrl: Uri.parse('http://127.0.0.1:8080'),
            httpClient: MockClient(
              (_) async => http.Response.bytes(utf8.encode(body), 200),
            ),
            readToken: () => token,
            onUnauthorized: () {},
          );
          final overview = OverviewApi(client);
          try {
            await overview.dailyInsight();
          } on Object catch (e) {
            errors.add('$e');
          }
          final cubit = OverviewCubit(api: overview);
          await cubit.load();
          errors.add('${cubit.state.insight.failure}');
          await cubit.close();
        }
      });

      expect(output, isEmpty, reason: 'в вывод попало: $output');
      for (final text in errors) {
        expect(text, isNot(contains(name)));
        expect(text, isNot(contains(sum)));
      }
      // Тест не вхолостую: отказ карточки действительно дал ошибки, читаемый ответ прошёл.
      expect(errors.where((e) => e.contains('ApiBadResponse')), isNotEmpty);
    },
  );

  test('сам перехват работает: print и debugPrint видны', () async {
    final output = await captureOutput(() async {
      // ignore: avoid_print
      print('line-1');
      debugPrint('line-2');
    });
    expect(output, ['line-1', 'line-2']);
  });

  group('исходники lib/', () {
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

    String code(File f) => f
        .readAsLinesSync()
        .map((l) => l.replaceFirst(RegExp(r'//.*$'), ''))
        .join('\n');

    test('найдены исходники', () {
      expect(files, isNotEmpty);
      expect(files.any((f) => f.path.endsWith('api_client.dart')), isTrue);
    });

    final forbidden = <String, RegExp>{
      'print(': RegExp(r'(?<![A-Za-z0-9_])print\s*\('),
      'debugPrint(': RegExp(r'debugPrint\s*\('),
      'dart:developer': RegExp(r'dart:developer'),
      'badCertificateCallback': RegExp(r'badCertificateCallback'),
      'HttpClient(': RegExp(r'(?<![A-Za-z0-9_])HttpClient\s*\('),
      'followRedirects = true': RegExp(r'followRedirects\s*=\s*true'),
    };

    for (final entry in forbidden.entries) {
      test('в lib/ нет ${entry.key}', () {
        final hits = [
          for (final f in files)
            if (entry.value.hasMatch(code(f))) f.path,
        ];
        expect(hits, isEmpty);
      });
    }

    test('в api_client.dart перенаправления выключены явно', () {
      final source = code(
        files.firstWhere((f) => f.path.endsWith('api_client.dart')),
      );
      expect(RegExp(r'followRedirects\s*=\s*false').hasMatch(source), isTrue);
    });
  });
}
