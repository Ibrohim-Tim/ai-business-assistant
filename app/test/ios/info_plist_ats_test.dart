import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// HTTP по локальной сети разрешён только в debug-сборке iOS: исключение App Transport Security (NSAllowsLocalNetworking) и
// строка про доступ к локальной сети лежат в Runner/Info-Debug.plist, который берёт ТОЛЬКО конфигурация Debug цели Runner;
// Release и Profile берут Runner/Info.plist без исключений. Проверка статическая (по исходникам проекта): готовую сборку она не
// открывает, поэтому итоговый Info.plist собранного release-приложения проверяется вручную (`plutil -p`), см. app/README.md.

const List<String> exceptionKeys = [
  'NSAppTransportSecurity',
  'NSAllowsLocalNetworking',
  'NSAllowsArbitraryLoads',
  'NSAllowsArbitraryLoadsInWebContent',
  'NSAllowsArbitraryLoadsForMedia',
  'NSExceptionDomains',
  'NSLocalNetworkUsageDescription',
  'NSBonjourServices',
];

/// Конфигурации цели Runner: имя → файл `INFOPLIST_FILE` (только те, где он задан: у RunnerTests плист генерируется).
Map<String, String> runnerPlists(String pbxproj) {
  final section = RegExp(
    r'/\* Begin XCBuildConfiguration section \*/(.*?)/\* End XCBuildConfiguration section \*/',
    dotAll: true,
  ).firstMatch(pbxproj)!.group(1)!;
  final entries = section.split(RegExp(r'\n\t\t[0-9A-F]{24} /\* \w+ \*/ = \{'));
  final out = <String, String>{};
  for (final entry in entries) {
    final plist = RegExp(r'\n\t+INFOPLIST_FILE = ([^;]+);').firstMatch(entry);
    final name = RegExp(r'\n\t\t\tname = (\w+);').firstMatch(entry);
    if (plist == null || name == null) continue;
    if (out.containsKey(name.group(1))) {
      throw StateError('конфигурация ${name.group(1)} встретилась дважды');
    }
    out[name.group(1)!] = plist.group(1)!.trim();
  }
  return out;
}

List<String> exceptionsIn(String plist) => [
  for (final key in exceptionKeys)
    if (plist.contains('<key>$key</key>')) key,
];

String debugBlocks(String plist) => plist
    .replaceAll(
      RegExp(
        r'\t<key>NSAppTransportSecurity</key>\n\t<dict>.*?\n\t</dict>\n',
        dotAll: true,
      ),
      '',
    )
    .replaceAll(
      RegExp(
        r'\t<key>NSLocalNetworkUsageDescription</key>\n\t<string>[^\n]*</string>\n',
      ),
      '',
    );

void main() {
  final pbxproj = File('ios/Runner.xcodeproj/project.pbxproj')
      .readAsStringSync();
  final plists = runnerPlists(pbxproj);
  String read(String name) => File('ios/${plists[name]}').readAsStringSync();

  test('у цели Runner три конфигурации: Debug, Release, Profile', () {
    expect(plists.keys.toSet(), {'Debug', 'Release', 'Profile'});
  });

  test('Debug берёт Info-Debug.plist, Release и Profile — Info.plist', () {
    expect(plists['Debug'], 'Runner/Info-Debug.plist');
    expect(plists['Release'], 'Runner/Info.plist');
    expect(plists['Profile'], 'Runner/Info.plist');
  });

  test('release и profile: исключений App Transport Security и строки про локальную сеть нет', () {
    for (final name in ['Release', 'Profile']) {
      expect(exceptionsIn(read(name)), isEmpty, reason: name);
    }
  });

  test('debug: разрешена только локальная сеть (без NSAllowsArbitraryLoads) и есть строка про доступ', () {
    final debug = read('Debug');
    expect(
      RegExp(
        r'<key>NSAppTransportSecurity</key>\s*<dict>\s*<key>NSAllowsLocalNetworking</key>\s*<true/>\s*</dict>',
      ).hasMatch(debug),
      isTrue,
    );
    expect(
      RegExp(
        r'<key>NSLocalNetworkUsageDescription</key>\s*<string>[^<]{10,}</string>',
      ).hasMatch(debug),
      isTrue,
    );
    for (final key in [
      'NSAllowsArbitraryLoads',
      'NSAllowsArbitraryLoadsInWebContent',
      'NSAllowsArbitraryLoadsForMedia',
      'NSExceptionDomains',
    ]) {
      expect(debug.contains('<key>$key</key>'), isFalse, reason: key);
    }
  });

  test('два файла различаются только этими двумя ключами (остальное не разъехалось)', () {
    expect(debugBlocks(read('Debug')), read('Release'));
  });

  test('исключений нет ни в настройках сборки проекта, ни в xcconfig', () {
    final texts = {
      'project.pbxproj': pbxproj,
      'Debug.xcconfig': File('ios/Flutter/Debug.xcconfig').readAsStringSync(),
      'Release.xcconfig': File('ios/Flutter/Release.xcconfig')
          .readAsStringSync(),
    };
    for (final entry in texts.entries) {
      for (final key in exceptionKeys) {
        expect(
          entry.value.contains(key),
          isFalse,
          reason: '${entry.key}: $key',
        );
      }
    }
  });

  group('сами проверки ловят нарушения', () {
    test('release-плист с исключением замечен', () {
      final bad = read('Debug');
      expect(
        exceptionsIn(bad),
        containsAll([
          'NSAppTransportSecurity',
          'NSAllowsLocalNetworking',
          'NSLocalNetworkUsageDescription',
        ]),
      );
      expect(exceptionsIn('<key>NSAllowsArbitraryLoads</key>'), [
        'NSAllowsArbitraryLoads',
      ]);
      expect(exceptionsIn(read('Release')), isEmpty);
    });

    test(
      'разбор проекта: если Release переключить на debug-плист, это видно',
      () {
        final mapped = runnerPlists(
          pbxproj.replaceAll(
            'INFOPLIST_FILE = Runner/Info.plist;',
            'INFOPLIST_FILE = Runner/Info-Debug.plist;',
          ),
        );
        expect(mapped['Release'], 'Runner/Info-Debug.plist');
        expect(mapped['Debug'], 'Runner/Info-Debug.plist');
      },
    );

    test('вырезание блоков debug действительно убирает оба ключа', () {
      expect(exceptionsIn(debugBlocks(read('Debug'))), isEmpty);
    });
  });
}
