import 'package:app/core/config/api_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

ApiConfig debug(String url, {TargetPlatform platform = TargetPlatform.iOS}) =>
    ApiConfig.resolve(
      definedBaseUrl: url,
      isRelease: false,
      platform: platform,
    );

ApiConfig release(String url) => ApiConfig.resolve(
  definedBaseUrl: url,
  isRelease: true,
  platform: TargetPlatform.iOS,
);

ApiConfig profile(String url, {TargetPlatform platform = TargetPlatform.iOS}) =>
    ApiConfig.resolve(
      definedBaseUrl: url,
      isRelease: false,
      isProfile: true,
      platform: platform,
    );

void expectProblem(void Function() body, ApiConfigProblem problem) {
  expect(
    body,
    throwsA(
      isA<ApiConfigException>().having((e) => e.problem, 'problem', problem),
    ),
  );
}

void main() {
  group('умолчания debug', () {
    test('iOS-симулятор: http://127.0.0.1:8080', () {
      expect(debug('').baseUrl.toString(), 'http://127.0.0.1:8080');
      expect(debug('   ').baseUrl.toString(), 'http://127.0.0.1:8080');
    });

    test('Android-эмулятор: http://10.0.2.2:8080', () {
      expect(
        debug('', platform: TargetPlatform.android).baseUrl.toString(),
        'http://10.0.2.2:8080',
      );
    });

    test('прочие платформы: 127.0.0.1', () {
      expect(
        debug('', platform: TargetPlatform.macOS).baseUrl.toString(),
        'http://127.0.0.1:8080',
      );
    });
  });

  group('release', () {
    test('без адреса приложение не стартует', () {
      expectProblem(() => release(''), ApiConfigProblem.missingInRelease);
      expectProblem(() => release('  '), ApiConfigProblem.missingInRelease);
    });

    test('http отвергается, в том числе для localhost', () {
      expectProblem(
        () => release('http://api.example.com'),
        ApiConfigProblem.notHttpsInRelease,
      );
      expectProblem(
        () => release('http://127.0.0.1:8080'),
        ApiConfigProblem.notHttpsInRelease,
      );
    });

    test('https принимается, порт сохраняется', () {
      expect(
        release('https://api.example.com').baseUrl.toString(),
        'https://api.example.com',
      );
      expect(
        release('https://api.example.com:8443').baseUrl.toString(),
        'https://api.example.com:8443',
      );
    });

    test('умолчаний нет: на Android тоже нужен адрес', () {
      expectProblem(
        () => ApiConfig.resolve(
          definedBaseUrl: '',
          isRelease: true,
          platform: TargetPlatform.android,
        ),
        ApiConfigProblem.missingInRelease,
      );
    });
  });

  group('profile', () {
    test('без адреса — ошибка, а не 127.0.0.1', () {
      expectProblem(() => profile(''), ApiConfigProblem.missingInProfile);
      expectProblem(() => profile('  \n'), ApiConfigProblem.missingInProfile);
    });

    test('на Android тоже: умолчания 10.0.2.2 нет', () {
      expectProblem(
        () => profile('', platform: TargetPlatform.android),
        ApiConfigProblem.missingInProfile,
      );
    });

    test('с адресом правила debug: http в частной сети и https', () {
      expect(
        profile('http://192.168.1.207:8080').baseUrl.toString(),
        'http://192.168.1.207:8080',
      );
      expect(
        profile('https://api.example.com').baseUrl.toString(),
        'https://api.example.com',
      );
    });

    test('http во внешнюю сеть и мусор отвергаются, как в debug', () {
      expectProblem(
        () => profile('http://example.com'),
        ApiConfigProblem.cleartextNotAllowed,
      );
      expectProblem(
        () => profile('http://192.168.1.207:8080/api'),
        ApiConfigProblem.invalid,
      );
    });

    test('release важнее profile: https обязателен', () {
      expectProblem(
        () => ApiConfig.resolve(
          definedBaseUrl: '',
          isRelease: true,
          isProfile: true,
          platform: TargetPlatform.iOS,
        ),
        ApiConfigProblem.missingInRelease,
      );
      expectProblem(
        () => ApiConfig.resolve(
          definedBaseUrl: 'http://192.168.1.207:8080',
          isRelease: true,
          isProfile: true,
          platform: TargetPlatform.iOS,
        ),
        ApiConfigProblem.notHttpsInRelease,
      );
    });
  });

  group('debug: http только для локальных адресов', () {
    for (final url in [
      'http://localhost:8080',
      'http://LOCALHOST:8080',
      'http://127.0.0.1:8080',
      'http://127.1.2.3:8080',
      'http://[::1]:8080',
      'http://10.0.0.5:8080',
      'http://10.255.255.255',
      'http://172.16.0.1:8080',
      'http://172.31.255.255:8080',
      'http://192.168.1.20:8080',
      'http://[fd12:3456::1]:8080',
      'http://[fc00::1]:8080',
    ]) {
      test('разрешён $url', () {
        expect(debug(url).baseUrl.scheme, 'http');
      });
    }

    for (final url in [
      'http://example.com',
      'http://8.8.8.8',
      'http://172.15.255.255',
      'http://172.32.0.1',
      'http://192.169.1.1',
      'http://192.167.1.1',
      'http://11.0.0.1',
      'http://9.255.255.255',
      'http://100.64.0.1',
      'http://[2001:db8::1]',
      'http://[fe00::1]',
      'http://[::ffff:8.8.8.8]',
      'http://localhost.evil.com',
      'http://evil.localhost',
    ]) {
      test('запрещён $url', () {
        expectProblem(() => debug(url), ApiConfigProblem.cleartextNotAllowed);
      });
    }

    test('https разрешён для любого хоста', () {
      expect(
        debug('https://example.com').baseUrl.toString(),
        'https://example.com',
      );
    });
  });

  group('разбор адреса', () {
    for (final url in [
      'ftp://127.0.0.1',
      'localhost:8080',
      'http://',
      'не адрес',
      'http://user:pass@127.0.0.1:8080',
      'http://127.0.0.1:8080/api',
      'http://127.0.0.1:8080?x=1',
      'http://127.0.0.1:8080#f',
      'https://example.com/v1',
    ]) {
      test('отвергается "$url"', () {
        expectProblem(() => debug(url), ApiConfigProblem.invalid);
        expectProblem(() => release(url), ApiConfigProblem.invalid);
      });
    }

    test('завершающий слэш убирается', () {
      expect(
        debug('http://127.0.0.1:8080/').baseUrl.toString(),
        'http://127.0.0.1:8080',
      );
    });

    test('пробелы вокруг адреса игнорируются', () {
      expect(
        debug('  http://127.0.0.1:8080 \n').baseUrl.toString(),
        'http://127.0.0.1:8080',
      );
    });
  });

  test('исключение не содержит адрес', () {
    try {
      debug('http://secret-host.example.com');
      fail('ожидалось исключение');
    } on ApiConfigException catch (e) {
      expect(e.toString(), isNot(contains('secret-host')));
    }
  });
}
