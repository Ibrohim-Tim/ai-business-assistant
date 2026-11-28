import 'dart:convert';
import 'dart:io';

import 'package:app/core/device/device_label.dart';
import 'package:app/core/network/api_client.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:app/core/storage/pin_store.dart';
import 'package:app/features/auth/bloc/auth_state.dart';

import 'package:app/features/overview/bloc/overview_cubit.dart';
import 'package:app/features/overview/data/overview_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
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

    // Единственное исключение: диагностический журнал заставки `[COVER]` (`lib/app/cover_log.dart`, только за флагом COVER_LOG;
    // охрана `test/app/brand_screens_guard_test.dart` держит, что печать только там).
    const printExemption = 'lib/app/cover_log.dart';
    for (final entry in forbidden.entries) {
      test('в lib/ нет ${entry.key}', () {
        final hits = [
          for (final f in files)
            if (entry.value.hasMatch(code(f)) &&
                !(entry.key == 'debugPrint(' && f.path == printExemption))
              f.path,
        ];
        expect(hits, isEmpty);
      });
    }

    // Сквозной тест на симуляторе читает код активации из файла: его вывод и сообщения проверок не должны содержать
    // ни код, ни токен. Печать запрещена целиком, секрет в reason и в поиске по тексту тоже.
    group('сквозной тест (integration_test, test_driver)', () {
      final e2e = [
        for (final dir in ['integration_test', 'test_driver'])
          if (Directory(dir).existsSync())
            ...Directory(dir)
                .listSync(recursive: true)
                .whereType<File>()
                .where((f) => f.path.endsWith('.dart')),
      ];

      test('найдены исходники', () {
        expect(e2e.any((f) => f.path.endsWith('app_flow_test.dart')), isTrue);
      });

      // Провал проверки контраста печатается подробно (текст узла, коэффициенты, цвета), но только через contrastLogLines:
      // она маскирует коды и длинные строки, обрезает записи и на экране кода не выносит тексты узлов вовсе (в узле поля
      // могло оказаться введённое). Сырое сообщение Flutter с деревом узла в журнал не идёт.
      test('журнал контраста: через contrastLogLines, тексты скрыты на экране кода', () {
        final a11y = File('integration_test/a11y_test.dart');
        expect(a11y.existsSync(), isTrue);
        final text = code(a11y);
        expect(text, contains('contrastLogLines('));
        // подробный разбор включается именно для правила контраста и идёт первым в этой ветке
        expect(
          RegExp(
            r'if \(guideline == textContrastExceptNavTabs\) \{\s*for \(final line in contrastLogLines\(',
          ).hasMatch(text),
          isTrue,
          reason: 'contrastLogLines вызывается в ветке guideline == textContrastExceptNavTabs',
        );
        expect(text, contains("hideTexts: screen.startsWith('экран кода')"));
        expect(
          RegExp(r'progress\(\s*(message|error|error\.message)\b')
              .hasMatch(text),
          isFalse,
          reason: 'сырое сообщение провала не должно идти в журнал',
        );
        // Контраст текста в слое 5: пикселями всё, кроме подписей вкладок (их считает расчёт); голая textContrastGuideline
        // вернула бы пиксельную проверку подписей вкладок, а убранный расчёт оставил бы их без проверки.
        expect(
          RegExp(r"'контраст текста',\s*textContrastExceptNavTabs\)")
              .hasMatch(text),
          isTrue,
          reason:
              'правило «контраст текста» идёт через textContrastExceptNavTabs',
        );
        expect(text, isNot(contains('textContrastGuideline')));
        expect(
          RegExp(r'if \(navBar\) auditNavLabels\(screen\);').hasMatch(text),
          isTrue,
          reason:
              'расчёт подписей вкладок запускается на каждом экране с панелью',
        );
        expect(text, contains('checkNavLabelContrast(tester)'));
        // провал расчёта попадает в итог слоя (иначе строка FAIL в журнале была бы, а прогон прошёл)
        expect(
          RegExp(
            r"failures\.add\('\$screen: контраст подписей вкладок'\);\s*progress\(\s*'FAIL",
          ).hasMatch(text),
          isTrue,
          reason: 'провал расчёта подписей вкладок записывается в failures',
        );
        expect(text, contains("navBar: false"));
        final report = code(
          File('integration_test/support/contrast_report.dart'),
        );
        expect(report, contains('maskSecrets('));
        expect(report, contains('hideTexts'));
      });

      final forbiddenE2e = <String, RegExp>{
        'print(': RegExp(r'(?<![A-Za-z0-9_])print\s*\('),
        'debugPrint(': RegExp(r'debugPrint\s*\('),
        'dart:developer': RegExp(r'dart:developer'),
        // Код или токен в тексте проверки попал бы в лог flutter drive.
        'код или токен в reason': RegExp(
          r'reason:[^;]*\$\{?(code|token|plain|typed)\b',
        ),
        'код или токен в сообщении fail': RegExp(
          r'fail\([^;]*\$\{?(code|token|plain|typed)\b',
        ),
        // Права на Face ID выдаёт запускатель командой без аргументов; в тестах нет ни SQL, ни путей к базе разрешений.
        'SQL или база разрешений в тесте': RegExp(
          r'INSERT\s+INTO|DELETE\s+FROM|sqlite|kTCCService|Library/TCC',
          caseSensitive: false,
        ),
        'поиск кода по тексту': RegExp(
          r'find\.(text|textContaining)\(\s*(code|token)\b',
        ),
      };
      // bash 3.2 (системный macOS) съедает первый байт не-ASCII символа, стоящего сразу после $имени: «$back» превращается в мусор.
      // В run_all.sh за именем переменной не-ASCII знак идти не должен (нужно ${имя}).
      test(
        'в run_all.sh нет \$имя вплотную к не-ASCII знаку (ловушка bash 3.2)',
        () {
          final text = File('integration_test/run_all.sh').readAsStringSync();
          final bad = RegExp(r'\$[A-Za-z_][A-Za-z_0-9]*[^\x00-\x7F]')
              .allMatches(text)
              .map((m) => m.group(0))
              .toList();
          expect(bad, isEmpty, reason: 'используйте \${имя}');
        },
      );

      // Эталон `01_code_empty_*` сравнивается по пикселям, поэтому перед снимком поле кода не должно быть в фокусе
      // (мигающий курсор делает сравнение нестабильным): сразу перед снимком стоит unfocusCodeField.
      test('снимку 01_code_empty_ предшествует снятие фокуса с поля кода', () {
        final flow = e2e.firstWhere(
          (f) => f.path.endsWith('app_flow_test.dart'),
        );
        final text = code(flow);
        final shots = RegExp(r"shot\('01_code_empty_")
            .allMatches(text)
            .toList();
        expect(
          shots,
          hasLength(1),
          reason: 'снимок эталона один, в цикле по масштабам',
        );
        final before = text.substring(0, shots.single.start);
        final lastCall = before.lastIndexOf('await unfocusCodeField(');
        expect(
          lastCall,
          greaterThanOrEqualTo(0),
          reason: 'нет вызова unfocusCodeField',
        );
        expect(
          before.substring(lastCall).split('\n').length,
          lessThanOrEqualTo(2),
          reason:
              'unfocusCodeField должен стоять непосредственно перед снимком',
        );
        final helper = RegExp(
          r'Future<void> unfocusCodeField\([^)]*\) async \{(.*?)\n          \}',
          dotAll: true,
        ).firstMatch(text);
        expect(helper, isNotNull, reason: 'нет определения unfocusCodeField');
        expect(helper!.group(1), contains('unfocus()'));
        expect(helper.group(1), contains('hasFocus'));
        expect(helper.group(1), contains('isFalse'));
      });

      // Поле кода при крупном шрифте: в слое 1 «код помещается целиком» — падающая проверка (а не строка INFO), на самом
      // широком коде (знак `W`); подсказка проверяется на одну строку без многоточия.
      test('слой 1 проверяет, что код помещается в поле целиком и 12 ячеек стоят в ряд', () {
        final flow = e2e.firstWhere(
          (f) => f.path.endsWith('app_flow_test.dart'),
        );
        final text = code(flow);
        expect(text, contains("const fakeCode = 'WWWW-WWWW-WWWW';"));
        final typeAt = text.indexOf('await e.typeCode(fakeCode);');
        final scrollAt = text.indexOf('.renderEditable');
        final expectMatch = RegExp(r'expect\(\s*scrollExtent,\s*0,')
            .firstMatch(text);
        expect(
          typeAt,
          greaterThanOrEqualTo(0),
          reason: 'код вводится через typeCode',
        );
        expect(
          scrollAt,
          greaterThan(typeAt),
          reason: 'прокрутка читается после ввода',
        );
        expect(
          expectMatch,
          isNotNull,
          reason: 'нет падающей проверки прокрутки == 0',
        );
        expect(expectMatch!.start, greaterThan(scrollAt));
        expect(
          RegExp(r'\.renderEditable\s*\.maxScrollExtent').hasMatch(text),
          isTrue,
          reason: 'прокрутка поля читается у renderEditable.maxScrollExtent',
        );
        // вместо подсказки поля проверяется ряд из 12 ячеек: все на экране, не уже 16 pt, в одном ряду
        final cellsAt = text.indexOf(
          'find.byType(CodeCell), findsNWidgets(12)',
        );
        final unfocusAt = text.indexOf('await unfocusCodeField(label);');
        expect(
          cellsAt,
          greaterThanOrEqualTo(0),
          reason: 'ячейки кода не проверяются',
        );
        expect(cellsAt, lessThan(unfocusAt));
        expect(text, contains('codeCellMinWidth'));
        final runAll = File('integration_test/run_all.sh').readAsStringSync();
        expect(runAll, isNot(contains('INFO поле кода.*НЕ помещается')));
      });

      // Ввод в поле кода идёт только через E2e.typeCode: он сначала нажимает на поле, вводит, проверяет длину и повторяет с WARN.
      // Голый tester.enterText после снятия фокуса (перед снимком 01_code_empty_*) на симуляторе текст не вводил: поле
      // оставалось пустым, а проверка формата в шаге 2 падала.
      test('tester.enterText только внутри E2e.typeCode', () {
        final bare = RegExp(r'tester\.enterText\(');
        for (final f in e2e) {
          final n = bare.allMatches(code(f)).length;
          if (f.path.endsWith('e2e_support.dart')) {
            expect(n, 1, reason: 'в поддержке один вызов, внутри typeCode');
          } else {
            expect(
              n,
              0,
              reason: '${f.path}: ввод в поле только через typeCode',
            );
          }
        }
        final support = code(
          e2e.firstWhere((f) => f.path.endsWith('e2e_support.dart')),
        );
        final typeCode = RegExp(
          r'Future<void> typeCode\(.*?\n  \}',
          dotAll: true,
        ).firstMatch(support);
        expect(typeCode, isNotNull);
        final body = typeCode!.group(0)!;
        expect(body, contains('tester.enterText('));
        final tap = body.indexOf('tester.tap(field');
        expect(
          tap,
          greaterThanOrEqualTo(0),
          reason: 'в typeCode нет нажатия на поле',
        );
        expect(
          tap,
          lessThan(body.indexOf('tester.enterText(')),
          reason: 'нажатие на поле раньше ввода',
        );
        expect(body, contains('попытка'));
        expect(body, contains('fieldLength() == expectedLength'));
      });

      // Все ожидания ограничены реальным временем: кадры ждутся только через E2e.pump / E2e.settle (они ставят отметку жизни
      // для сторожа), весь сценарий идёт под E2e.guarded, а запуск начинается с проверки resumed. Прямой tester.pump мог бы
      // повиснуть, если приложение не рисует кадры (висит системное окно), и сторож этого бы не заметил.
      test('ожидания идут через обёртки со сторожем реального времени', () {
        final direct = RegExp(r'tester\.(pump|pumpAndSettle)\(');
        for (final f in e2e) {
          final text = code(f);
          if (f.path.endsWith('e2e_support.dart')) {
            expect(
              direct.allMatches(text).length,
              2,
              reason: 'в поддержке tester.pump и tester.pumpAndSettle только в E2e.pump и E2e.settle',
            );
          } else {
            expect(
              direct.hasMatch(text),
              isFalse,
              reason: '${f.path}: прямой tester.pump или tester.pumpAndSettle',
            );
          }
          if (f.path.endsWith('_test.dart') &&
              f.path.contains('integration_test/')) {
            // Слой начинается с e2eLayer: он создаёт E2e, ставит сторожа и проверяет resumed; прямой guarded обошёл бы это.
            expect(
              text.contains('e2eLayer('),
              isTrue,
              reason: '${f.path}: слой не начинается с e2eLayer',
            );
            expect(
              text.contains('.guarded(') || RegExp(r'\bE2e\(').hasMatch(text),
              isFalse,
              reason: '${f.path}: прямой E2e(...) или guarded в обход e2eLayer',
            );
            // Повторный запуск приложения в процессе без разбора дерева оставляет на экране прежнюю сессию (корень того же
            // типа сохраняет состояние): `startApp(` разрешён только в лямбде-запуске (`=>`), сам запуск делают
            // startKnown и restartApp.
            for (final line in text.split('\n')) {
              if (RegExp(r'(?<![A-Za-z])startApp\(').hasMatch(line) &&
                  !line.contains('=>')) {
                fail(
                  '${f.path}: прямой запуск startApp( без restartApp: $line',
                );
              }
            }
          }
          if (f.path.endsWith('e2e_support.dart')) {
            final layerStart = text.indexOf('Future<void> e2eLayer(');
            final layer = text.substring(
              layerStart,
              text.indexOf('class E2e {', layerStart),
            );
            expect(
              layer.contains('.guarded(') && layer.contains('.requireResumed('),
              isTrue,
              reason: 'e2eLayer должен вызывать guarded и requireResumed',
            );
            expect(
              RegExp(r'launch\(\)').allMatches(text).length,
              1,
              reason: 'запуск приложения (launch()) только в restartApp',
            );
            final restartStart = text.indexOf('Future<void> restartApp(');
            final restart = text.substring(
              restartStart,
              text.indexOf('Future<void> startKnown(', restartStart),
            );
            final shrink = restart.indexOf('SizedBox.shrink()');
            expect(
              shrink >= 0 && shrink < restart.indexOf('launch()'),
              isTrue,
              reason: 'restartApp сначала разбирает дерево, потом запускает',
            );
          }
        }
      });

      // Снимок экрана симулятора через хост берётся только в E2e.hostScreenshot, и там до обращения к хосту стоит проверка
      // «код на экране» (secretVisible): иначе снимок мог бы захватить настоящий код.
      test(
        'снимок хоста только через hostScreenshot с проверкой кода на экране',
        () {
          final direct = RegExp(r"host\.call\(\s*'screenshot");
          final outside = [
            for (final f in e2e)
              if (!f.path.endsWith('e2e_support.dart') &&
                  direct.hasMatch(code(f)))
                f.path,
          ];
          expect(
            outside,
            isEmpty,
            reason: 'прямой вызов команды screenshot вне E2e.hostScreenshot',
          );
          final support = code(
            e2e.firstWhere((f) => f.path.endsWith('e2e_support.dart')),
          );
          expect(
            direct.allMatches(support).length,
            1,
            reason: 'команда screenshot должна вызываться ровно в одном месте',
          );
          final start = support.indexOf('Future<bool> hostScreenshot(');
          expect(start, greaterThan(-1), reason: 'нет E2e.hostScreenshot');
          final body = support.substring(
            start,
            support.indexOf('\n  }\n', start),
          );
          final guard = body.indexOf('if (secretVisible())');
          final call = body.indexOf("host.call('screenshot");
          expect(
            guard,
            greaterThan(-1),
            reason: 'в hostScreenshot нет проверки secretVisible()',
          );
          expect(
            body.substring(guard, call).contains('return false'),
            isTrue,
            reason: 'при коде на экране снимок должен пропускаться',
          );
          expect(
            guard < call,
            isTrue,
            reason: 'проверка должна стоять до обращения к хосту',
          );
        },
      );

      // «Face ID совпал» шлётся только из E2e.unlockWithFaceId: там повтор до трёх раз, пока окно живо, и диагностика зависшего окна.
      test('Face ID совпал только через unlockWithFaceId', () {
        final direct = RegExp(r"host\.call\(\s*'faceid_match'");
        final outside = [
          for (final f in e2e)
            if (!f.path.endsWith('e2e_support.dart') &&
                direct.hasMatch(code(f)))
              f.path,
        ];
        expect(
          outside,
          isEmpty,
          reason: 'прямой вызов faceid_match вне E2e.unlockWithFaceId',
        );
        final support = code(
          e2e.firstWhere((f) => f.path.endsWith('e2e_support.dart')),
        );
        expect(
          direct.allMatches(support).length,
          1,
          reason: 'faceid_match должен вызываться ровно в одном месте',
        );
      });

      // Каждый снимок Flutter проходит проверку «снимок пустой» (assertNotBlank): без неё белая заливка прошла бы как снимок.
      test('каждый снимок Flutter проверяется на пустоту', () {
        for (final f in e2e) {
          final text = code(f);
          final takes = RegExp(r'binding\.takeScreenshot\(')
              .allMatches(text)
              .length;
          if (takes == 0) continue;
          final checks = RegExp(r'await assertNotBlank\(')
              .allMatches(text)
              .length;
          expect(
            checks,
            greaterThanOrEqualTo(takes),
            reason: '${f.path}: снимков $takes, проверок на пустоту $checks',
          );
        }
      });

      for (final entry in forbiddenE2e.entries) {
        test('в сквозном тесте нет ${entry.key}', () {
          final hits = [
            for (final f in e2e)
              if (entry.value.hasMatch(code(f))) f.path,
          ];
          expect(hits, isEmpty);
        });
      }
    });

    test('в api_client.dart перенаправления выключены явно', () {
      final source = code(
        files.firstWhere((f) => f.path.endsWith('api_client.dart')),
      );
      expect(RegExp(r'followRedirects\s*=\s*false').hasMatch(source), isTrue);
    });
  });

  // Свой код входа (8А): ни код, ни его хеш, ни соль не попадают в вывод, в состояния и в тексты ошибок хранилища.
  test(
    'код входа, хеш и соль не попадают в вывод, состояния и ошибки',
    () async {
      const pin = '48215';
      final seen = <String>[];
      final output = await captureOutput(() async {
        final f = AuthFixture(stored: null, withPin: false);
        when(() => f.biometrics.canUseFaceId()).thenAnswer((_) async => true);
        final cubit = f.cubit();
        final sub = cubit.stream.listen(
          (s) => seen.addAll(['$s', '${s.props}']),
        );
        await cubit.start();
        await cubit.activate(code: code, deviceLabel: 'iOS');
        cubit.submitNewPin('12345');
        cubit.submitNewPin(pin);
        await cubit.confirmPin('73190');
        cubit.submitNewPin(pin);
        await cubit.confirmPin(pin);
        await cubit.skipFaceId();
        final record = f.pins.record!;
        seen.addAll([record.toString(), '${f.pins.calls}']);
        // неверные вводы и стирание
        cubit.onAppPaused();
        f.now = f.now.add(const Duration(minutes: 6));
        cubit.onAppReturning();
        for (var i = 0; i < 12; i++) {
          await cubit.submitPin('26047');
          f.now = f.now.add(const Duration(seconds: 31));
          cubit.pauseElapsed();
        }
        await sub.cancel();
        await cubit.close();

        final storage = _ThrowingStorage();
        final failure = PlatformException(
          code: 'k',
          message: '$serverText $pin',
        );
        when(() => storage.read(key: any(named: 'key'))).thenThrow(failure);
        when(
          () => storage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenThrow(failure);
        when(() => storage.delete(key: any(named: 'key'))).thenThrow(failure);
        final store = SecurePinStore(storage: storage);
        await expectLater(
          store.readRecord(),
          throwsA(isA<PinStoreException>()),
        );
        await expectLater(
          store.writeFailures(3),
          throwsA(isA<PinStoreException>()),
        );
        await expectLater(store.deleteAll(), throwsA(isA<PinStoreException>()));
      });
      expect(output, isEmpty, reason: 'в вывод попало: $output');
      for (final text in seen) {
        expect(text, isNot(contains(pin)));
        expect(text, isNot(contains('pbkdf2')));
      }
      expect(
        const PinStoreException(PinStoreOperation.read).toString(),
        isNot(contains(pin)),
      );
      expect(const AuthConfirmingPin().toString(), isNot(contains(pin)));
    },
  );
}
