import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../test_driver/golden_compare.dart' show goldenCount, goldenNames;

// Охрана слоёв симулятора по исходникам (8В): сквозные слои 1, 2, 3, 4 (эталоны) и 5 соответствуют новому входу «код активации → создать
// код → повторить → «Включить Face ID?» → приветствие → «Обзор», дальше приветствие и есть экран блокировки». Слои на симуляторе в
// `flutter test` не запускаются, поэтому здесь проверяется то, что можно проверить без запуска: в слоях нет остатков старого входа
// (заглушки 8Б), сценарии нового входа и ошибок кода на месте, снимки и эталоны согласованы с запускателем.

String read(String path) => File(path).readAsStringSync();

final layers = {
  'app_flow_test': read('integration_test/app_flow_test.dart'),
  'errors_test': read('integration_test/errors_test.dart'),
  'native_test': read('integration_test/native_test.dart'),
  'a11y_test': read('integration_test/a11y_test.dart'),
  'e2e_support': read('integration_test/support/e2e_support.dart'),
};

String code(String text) => text
    .split('\n')
    .map((l) => l.trimLeft().startsWith('//') ? '' : l)
    .join('\n');

void main() {
  group('остатков старого входа в слоях нет', () {
    for (final old in const [
      'lockedTitle', // «Приложение заблокировано»: старый экран блокировки
      'noPasscodeText', // отказ «нет код-пароля»: с 8А не показывается
      'skipWelcome', // приветствие пропускалось нажатием: теперь оно идёт само
      'skipReturningWelcome', // короткое приветствие поверх «Обзора» отменено в 8Б
      'welcomeHeld',
      'welcomePauseOverride',
      'welcomeSubtitle',
      'welcomeNameLine',
      'welcomeReturningCaption',
      'welcomeWithMotion',
      'collapseProgress() =>', // заглушки 8Б, возвращавшие null
      'welcomeSeconds() =>',
    ]) {
      test(old, () {
        for (final entry in layers.entries) {
          expect(
            code(entry.value).contains(old),
            isFalse,
            reason: '${entry.key}: остаток старого входа «$old»',
          );
        }
      });
    }
  });

  group('вход в слоях идёт по новому флоу', () {
    test('E2e.login: код активации → создание кода → предложение Face ID → приветствие → «Обзор»', () {
      final support = code(layers['e2e_support']!);
      final login = support.substring(support.indexOf('Future<void> login('));
      final body = login.substring(
        0,
        login.indexOf('Future<void> unlockWithPin'),
      );
      final order = [
        'submitCode(',
        'createPin(',
        'answerFaceIdOffer(',
        'finishFirstGreeting(',
        'pumpUntilCard(',
      ];
      var at = -1;
      for (final step in order) {
        final next = body.indexOf(step);
        expect(
          next,
          greaterThan(at),
          reason: '«$step» после предыдущего шага входа',
        );
        at = next;
      }
    });

    test('Face ID включается только слоем 3 (login(faceId: true) через Scenario.faceId), остальные слои отказываются от него', () {
      expect(code(layers['native_test']!), contains('faceId: true'));
      for (final name in ['app_flow_test', 'errors_test', 'a11y_test']) {
        expect(
          code(layers[name]!).contains('enable: true') ||
              code(layers[name]!).contains('faceId: true'),
          isFalse,
          reason: '$name: Face ID включается только в слое 3',
        );
      }
    });

    test('старт слоёв стирает токен, код и имя целиком (токен без кода ведёт на создание кода, а не на ввод кода активации)', () {
      final support = code(layers['e2e_support']!);
      expect(support, contains('wipeSessionData('));
      expect(support, contains('SecurePinStore()'));
      expect(support, contains("'создание кода'"));
      expect(support.contains('SecureTokenStore().delete()'), isFalse);
    });
  });

  group('сценарии ошибок кода и возобновления', () {
    test('слой 2: E9 пауза, E10 стирание, E11 «Забыли код?» без сети, E12 закрыто посреди создания кода', () {
      final errors = layers['errors_test']!;
      for (final id in ['E9 ', 'E10 ', 'E11 ', 'E12 ']) {
        expect(errors, contains("'$id"), reason: 'сценарий $id');
      }
      expect(errors, contains('pinAttemptsHint('));
      expect(
        errors,
        contains("requestCount('logout')"),
        reason: 'отзыв токена на сервере проверяется по журналу',
      );
      expect(
        errors,
        contains('pinCreateTitle'),
        reason: 'E12 ждёт «Придумайте код» после перезапуска',
      );
    });

    test('слой 3: N3 и N3b сняты (окно «Лицо не распознано» симулятор не закрывает), `faceid_nomatch` слой не вызывает (8Г)', () {
      final native = layers['native_test']!;
      // сценарии остаются в списке как пропущенные: итог запускателя показывает SKIP с причиной, а не молчит
      for (final id in ['N3 ', 'N3b ']) {
        final at = native.indexOf("'$id");
        expect(at, greaterThanOrEqualTo(0), reason: 'сценарий $id в списке');
        final end = native.indexOf('),\n', at);
        final scenario = native.substring(at, end);
        expect(scenario, contains('skip:'), reason: '$id пропущен с причиной');
        expect(
          scenario,
          isNot(contains('login: true')),
          reason: '$id не входит и не запускает Face ID',
        );
      }
      expect(
        code(native).contains('faceid_nomatch'),
        isFalse,
        reason: 'после нераспознанного Face ID окно висит и роняет следующие сценарии',
      );
      expect(
        code(native).contains("host.call('faceid_match')"),
        isFalse,
        reason: 'Face ID совпадает только через помощники `E2e`',
      );
      // независимость сценариев: сдвиг часов от N2 сбрасывается перед каждым
      expect(native, contains("clock_offset').writeAsStringSync('0')"));
    });

    test('слой 5: клавиши, точки, «Забыли код?», коралл, пауза', () {
      final a11y = layers['a11y_test']!;
      for (final needle in [
        'auditPinPad(',
        'auditForgotKey(',
        'auditCoral(',
        'pinKeyLabel(',
        'pinDotsLabel(',
        'пауза после пяти неверных кодов',
        'Tristate.isFalse',
        'errorCoral',
      ]) {
        expect(a11y, contains(needle), reason: needle);
      }
      expect(
        a11y,
        contains('3.4'),
        reason: 'порог коралла ≥ 3,4:1 (решено в 8К)',
      );
      // определение и два вызова: после первого неверного кода и на паузе
      expect(
        RegExp(r'auditCoral\(').allMatches(a11y).length,
        greaterThanOrEqualTo(3),
        reason: 'коралл проверяется и на ошибке, и на паузе',
      );
    });
  });

  // 8Г: на масштабах 2.0 и максимальном «Главное сегодня» лежит ниже карточки компании и плашки, за краем первого экрана, а список
  // ленивый: текст в дереве не построен и `find` его не видит (слой 1 упал на `find.text(main)`). Эти тексты и карточку ищут только
  // с докруткой.
  group('слой 1: ленивый «Обзор» (8Г)', () {
    test('главный текст и оговорки проверяются только через expectOverviewText (докрутка), не find.text(main) напрямую', () {
      final flow = code(layers['app_flow_test']!);
      expect(flow.contains('find.text(main)'), isFalse);
      expect(flow.contains('find.text(n)'), isFalse);
      expect(
        RegExp(r'expectOverviewText\(').allMatches(flow).length,
        greaterThanOrEqualTo(5),
        reason: 'определение, главный текст и оговорки в проходе, после входа, после обновления, после возврата',
      );
      final helper = flow.substring(
        flow.indexOf('Future<void> expectOverviewText('),
      );
      expect(
        helper.substring(0, helper.indexOf('}')),
        contains('revealInList('),
        reason: 'помощник докручивает до текста',
      );
    });

    test('карточка «Главное сегодня» перед нажатием докручивается и выводится на экран, положение после «назад» сверяется с ним', () {
      final flow = code(layers['app_flow_test']!);
      final open = flow.substring(
        flow.indexOf('Future<void> walkOverviewOpen('),
      );
      final head = open.substring(0, open.indexOf('final chevron'));
      expect(head, contains('revealInList('));
      expect(head, contains('Scrollable.ensureVisible'));
      expect(head, contains('atInsightCard'));
      expect(open, contains('atInsightCard,'));
    });

    test('expectOverviewCard ищет карточку по списку (findInList), а не только в начале', () {
      final support = code(layers['e2e_support']!);
      final body = support.substring(
        support.indexOf('Future<void> expectOverviewCard('),
      );
      expect(body.substring(0, body.indexOf('\n  }')), contains('findInList('));
    });

    test('число запросов слоя: три входа (A: шаги 2 и 7, B: шаг 2) и два обновления = 5, как в run_all.sh', () {
      final runAll = read('integration_test/run_all.sh');
      final m = RegExp(
        r'^LAYER1_EXPECTED=(\d+)',
        multiLine: true,
      ).firstMatch(runAll)!;
      final flow = code(layers['app_flow_test']!);
      // входы в слое 1 считаются по тексту: «первый вход» шага 2 (в обоих прогонах) и шага 7 (только в A, `_scaleMode != 'max'`)
      expect(flow, contains("e.stage('2 ввод кода и вход')"));
      expect(flow, contains("e.stage('7 первый вход, масштаб 2.0')"));
      expect(
        RegExp(r'tester\.fling\(').allMatches(flow).length,
        1,
        reason: 'одно обновление на прогон (шаг 4)',
      );
      expect(int.parse(m.group(1)!), 3 + 2);
    });
  });

  // 8Г: причины падений слоёв 2 и 5 не были видны (строка FAIL называла шаг без причины; отказ первого же кода активации ждали 25 с).
  group('диагностика слоёв (8Г)', () {
    test('строка FAIL шага содержит причину (_why)', () {
      final support = code(layers['e2e_support']!);
      expect(support, contains(r"progress('FAIL $name${_why(error)}')"));
      expect(support, contains('static String _why(Object error)'));
    });

    test('после кода активации ждут «Придумайте код» через awaitCreatePin: отказ сервера виден сразу, с причиной', () {
      final support = code(layers['e2e_support']!);
      final at = support.indexOf('Future<void> awaitCreatePin()');
      expect(at, greaterThanOrEqualTo(0));
      final body = support.substring(at, support.indexOf('\n  }', at));
      expect(body, contains('invalidCodeText'));
      expect(body, contains("lastStatus('activate')"));
      expect(body, contains('fail('));
      // отказ ловится условием по тексту ошибки: без него падение шло бы и на успешном входе, а с безусловным return — никогда
      expect(
        body,
        contains('if (find.text(invalidCodeText).evaluate().isEmpty) return;'),
      );
      expect(
        body.indexOf('isEmpty) return;'),
        lessThan(body.indexOf('fail(')),
        reason: 'сначала условие, потом падение',
      );
      expect('return;'.allMatches(body).length, 1);
      // createPin, слой 1 (шаг 2), слой 2 (E12) и слой 5 идут через него
      final create = support.substring(
        support.indexOf('Future<void> createPin('),
      );
      expect(
        create.substring(0, create.indexOf('await at?.call')),
        contains('awaitCreatePin()'),
      );
      // первый ответ на код активации: сразу после «Войти» / отправки кода идёт awaitCreatePin
      final firstAnswer = {
        'app_flow_test': r'tapLogin\(\);\s*await e\.awaitCreatePin\(\)',
        'errors_test': r"newCode\('c4'\)\);\s*await e\.awaitCreatePin\(\)",
        'a11y_test': r'submitCode\(code\);\s*await e\.awaitCreatePin\(\)',
      };
      for (final entry in firstAnswer.entries) {
        expect(
          RegExp(entry.value).hasMatch(code(layers[entry.key]!)),
          isTrue,
          reason:
              '${entry.key}: первый ответ на код активации через awaitCreatePin',
        );
      }
    });
  });

  // 8Д: заголовок диалога «Забыли код?» совпадает с подписью кнопки на клавиатуре, поэтому «ждать заголовок» выполнялось сразу, а «заголовка
  // нет» не проходило после закрытия диалога (слой 1, шаг 7a). Диалог ищут через общие помощники по тексту пояснения.
  group('«Забыли код?» в слоях (8Д)', () {
    test('диалог не ищется по заголовку, нажатия идут через помощники E2e', () {
      for (final entry in layers.entries) {
        if (entry.key == 'e2e_support') continue;
        final text = code(entry.value);
        expect(text.contains('pinForgotTitle'), isFalse, reason: entry.key);
        expect(
          text.contains('find.text(pinForgotConfirm)'),
          isFalse,
          reason: entry.key,
        );
        expect(
          text.contains('find.text(pinForgotCancel)'),
          isFalse,
          reason: entry.key,
        );
        expect(
          text.contains('find.text(pinForgotLabel)'),
          isFalse,
          reason: entry.key,
        );
      }
      for (final name in ['app_flow_test', 'errors_test', 'a11y_test']) {
        final text = code(layers[name]!);
        expect(text, contains('openForgotDialog()'), reason: name);
        expect(text, contains('confirmForgotDialog()'), reason: name);
      }
      expect(code(layers['app_flow_test']!), contains('cancelForgotDialog()'));
      expect(code(layers['a11y_test']!), contains('cancelForgotDialog()'));
    });

    test('forgotDialog ищется по пояснению, помощники проверяют и называют состояние экрана', () {
      final support = code(layers['e2e_support']!);
      expect(
        support,
        contains('Finder get forgotDialog => find.text(pinForgotBody);'),
      );
      final confirm = support.substring(
        support.indexOf('Future<void> confirmForgotDialog('),
      );
      final body = confirm.substring(0, confirm.indexOf('\n  }\n'));
      expect(body, contains('forgotDialog'));
      expect(body, contains('findsOneWidget'));
      expect(body, contains('_forgotState()'));
      expect(support, contains("'диалог на экране="));
    });
  });

  group('слой 5: семантика карточки и паузы (8Д)', () {
    test('плитки карточки читаются по подписи, а не через getSemantics(find.byWidget(плитка))', () {
      final a11y = code(layers['a11y_test']!);
      expect(a11y.contains('getSemantics(find.byWidget('), isFalse);
      expect(a11y, contains("hero-value-\$id"));
      expect(a11y, contains('RegExp.escape(value)'));
    });

    test('подпись паузы: узел без live-region (одно объявление при начале паузы, `pin_error_test.dart`)', () {
      final a11y = code(layers['a11y_test']!);
      final at = a11y.indexOf(
        "const screen = 'пауза после пяти неверных кодов';",
      );
      expect(at, greaterThanOrEqualTo(0));
      final block = a11y.substring(at, a11y.indexOf('final closed = [', at));
      expect(block, contains('!tester'));
      expect(block, contains('isLiveRegion'));
      expect(block, contains('node.evaluate().length == 1'));
    });
  });

  group('снимки и эталоны (слой 4)', () {
    test('снимки нового входа в слое 1: создание, повтор, Face ID, приветствие, клавиатура, ошибка, подтверждение', () {
      final flow = layers['app_flow_test']!;
      for (final name in [
        "'10_create_pin_",
        "'11_confirm_pin_",
        "'12_faceid_offer_",
        "'02a_greeting_",
        "'13_lock_keyboard_",
        "'14_pin_wrong_1_",
        "'15_pin_forgot_confirm_",
      ]) {
        expect(flow, contains(name), reason: 'снимок $name…');
      }
    });

    test('эталоны: число в test_driver, в run_all.sh и по именам снимков слоя 1 одно', () {
      final runAll = read('integration_test/run_all.sh');
      final m = RegExp(
        r'^GOLDEN_COUNT=(\d+)',
        multiLine: true,
      ).firstMatch(runAll)!;
      expect(int.parse(m.group(1)!), goldenCount);
      // эталоны слоя 1: 01_code_empty_* на трёх масштабах (a1.0, b2.0 в прогоне A, cmax в B), 10_, 11_, 12_ в прогонах A и B и два экрана чата в A
      final names = <String>[
        for (final label in ['a1.0', 'b2.0', 'cmax']) '01_code_empty_$label',
        for (final prefix in [
          '10_create_pin',
          '11_confirm_pin',
          '12_faceid_offer',
        ])
          for (final label in ['a1.0', 'cmax']) '${prefix}_$label',
        // чат: пустой экран и экран с ответом, только в первом прогоне на обычном шрифте
        '16_chat_empty_a1.0',
        '17_chat_answer_a1.0',
      ];
      expect(names.where(goldenNames.hasMatch).length, goldenCount);
      for (final viewOnly in [
        '02a_greeting_0.8s_a1.0',
        '13_lock_keyboard_a1.0',
        '14_pin_wrong_1_a1.0',
        '15_pin_forgot_confirm_a1.0',
      ]) {
        expect(
          goldenNames.hasMatch(viewOnly),
          isFalse,
          reason: '$viewOnly: время суток, не эталон',
        );
      }
    });

    test('в каталоге эталонов нет файлов, которых не ждёт сравнение (новые эталоны принимает владелец --update-goldens)', () {
      for (final f in Directory(
        'integration_test/goldens',
      ).listSync().whereType<File>()) {
        final name = f.uri.pathSegments.last.replaceAll('.png', '');
        expect(goldenNames.hasMatch(name), isTrue, reason: name);
      }
    });
  });

  group('запускатель', () {
    test('журнал сервера отдаёт маршрут отзыва токена (server_log_count и server_log_last)', () {
      final runAll = read('integration_test/run_all.sh');
      expect(runAll, contains("logout)   pat='/v1/auth/logout'"));
      expect(runAll, contains("logout)   lpat='/v1/auth/logout'"));
    });
  });
}
