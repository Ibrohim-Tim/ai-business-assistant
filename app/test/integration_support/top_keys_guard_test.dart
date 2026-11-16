import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Охрана слоёв integration_test: плашка устаревших данных и подпись свежести стоят в НАЧАЛЕ ленивых списков («Обзор», «Сроки»).
// После прокрутки вниз они не построены, и `find` их не видит: слой 1 так упал на `stale-notice`. Проверки этих ключей идут только
// через помощники `E2e` (`expectStaleNotice`, `expectFreshnessLabel`, `staleNoticeSemanticsLabel`, `expectNoticeAbove`), которые
// сначала возвращают список к началу (`scrollTop`). Карточка «Главное сегодня» (`insight-card`) проверяется через
// `expectOverviewCard`, ожидается через `pumpUntilCard`. Здесь по исходникам проверяется, что никто не ищет их в обход.

const _owner = 'integration_test/support/e2e_support.dart';

String _code(String text) => text
    .split('\n')
    .map(
      (l) => l.trimLeft().startsWith('//')
          ? ''
          : l.replaceFirst(RegExp(r'\s//.*$'), ''),
    )
    .join('\n');

final _rules = <String, RegExp>{
  'плашка по ключу stale-notice в обход помощника': RegExp(
    r"""Key\(\s*['"]stale-notice['"]""",
  ),
  'подпись свежести по ключу freshness в обход помощника': RegExp(
    r"""Key\(\s*['"]freshness['"]""",
  ),
  'текст плашки staleDataText( в поиске по тексту': RegExp(
    r'find\s*\.\s*text\(\s*staleDataText\(',
  ),
  'проверка наличия insight-card через expect( без возврата к началу (findsNothing допустим)':
      RegExp(
        r"""expect\(\s*find\s*\.\s*byKey\(\s*(const\s+)?Key\(\s*['"]insight-card['"]\s*\)\s*\)\s*,\s*(findsOneWidget|findsWidgets)""",
      ),
};

List<String> violations(String text) => [
  for (final e in _rules.entries)
    if (e.value.hasMatch(_code(text))) e.key,
];

void main() {
  final files = Directory('integration_test')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  test('исходники слоёв найдены', () {
    expect(files.length, greaterThanOrEqualTo(5));
    expect(files.any((f) => f.path == _owner), isTrue);
  });

  test('ключи верха списка ищутся только в помощниках E2e', () {
    for (final f in files) {
      if (f.path == _owner) continue;
      expect(violations(f.readAsStringSync()), isEmpty, reason: f.path);
    }
  });

  test('помощники сначала возвращают список к началу', () {
    final text = _code(File(_owner).readAsStringSync());
    for (final name in [
      'expectStaleNotice',
      'expectFreshnessLabel',
      'staleNoticeSemanticsLabel',
      'expectNoticeAbove',
      'expectOverviewCard',
      'revealInList',
    ]) {
      final start = text.indexOf('Future<');
      expect(start, isNonNegative);
      final m = RegExp(
        'Future<[^>]*> $name\\([^)]*\\)[^{]*\\{([\\s\\S]*?)\\n  \\}',
      ).firstMatch(text);
      expect(m, isNotNull, reason: 'помощник $name не найден');
      expect(m!.group(1)!, contains('await scrollTop();'), reason: name);
    }
  });

  test('слои 1 и 5 пользуются помощниками', () {
    final flow = File('integration_test/app_flow_test.dart').readAsStringSync();
    expect(flow, contains('e.expectStaleNotice('));
    expect(flow, contains('e.expectNoticeAbove('));
    expect(flow, contains('e.pumpUntilCard('));
    expect(flow, contains('e.expectOverviewCard('));
    final a11y = File('integration_test/a11y_test.dart').readAsStringSync();
    expect(a11y, contains('e.staleNoticeSemanticsLabel()'));
  });

  group('положительный контроль: охрана ловит обход', () {
    final bad = {
      "find.byKey(const Key('stale-notice'))": 'плашка',
      "find.byKey(Key('freshness'))": 'свежесть',
      'find.text(staleDataText(date))': 'текст плашки',
      "expect(find.byKey(const Key('insight-card')), findsOneWidget)":
          'карточка',
    };
    for (final e in bad.entries) {
      test('${e.value}: ${e.key}', () {
        expect(violations(e.key), isNotEmpty);
      });
    }

    test('комментарии и разрешённые формы не считаются', () {
      expect(violations("// find.byKey(const Key('stale-notice'))"), isEmpty);
      expect(
        violations("await e.expectStaleNotice(stale: true, screen: 'x');"),
        isEmpty,
      );
      expect(
        violations("find.byKey(const Key('insight-card')).evaluate()"),
        isEmpty,
      );
    });

    test('помощники-владелец сами содержат эти образцы: правила не пустые', () {
      expect(
        violations(File(_owner).readAsStringSync()).length,
        greaterThanOrEqualTo(2),
      );
    });
  });
}
