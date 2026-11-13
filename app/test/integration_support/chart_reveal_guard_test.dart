import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Охрана слоёв integration_test: список «Графики» ленивый, карточка, которую прокрутили, не построена, и чтение из неё без показа
// падает «No element» (так упали слои 1 и 5 на симуляторе). Все обращения к карточкам идут через `ChartReader` и `revealChartCard`
// (integration_test/support/chart_checks.dart), которые сначала показывают нужную карточку. Здесь по исходникам проверяется, что
// никто не читает карточки в обход: ни по ключу `chart-…`, ни по виджетам графиков, ни проверкой карточки без показа.

const _owner = 'integration_test/support/chart_checks.dart';

/// Строки кода без комментариев `//` (запрещённые образцы в комментариях и строках-пояснениях не считаются).
String _code(String text) => text
    .split('\n')
    .map(
      (l) => l.trimLeft().startsWith('//')
          ? ''
          : l.replaceFirst(RegExp(r'\s//.*$'), ''),
    )
    .join('\n');

final _rules = <String, RegExp>{
  'верх вкладки по ключу charts-…/period-… в обход ChartReader': RegExp(
    r"""Key\(\s*['"](charts-|period-)""",
  ),
  'деталь по ключу detail-…/month-… в обход DetailReader': RegExp(
    r"""Key\(\s*['"](detail|month)-""",
  ),
  'карточка по ключу chart-… в обход ChartReader': RegExp(
    r"""Key\(\s*['"]chart-""",
  ),
  'сырые chartCard(/inChart( в обход ChartReader': RegExp(
    r'\b(chartCard|inChart)\(',
  ),
  'виджет графика читается напрямую (нужен ChartReader.widget/expectIn)':
      RegExp(
        r'tester\s*\.\s*(widget\s*<\s*|(element|getRect|getSize|getTopLeft|getBottomLeft)\s*\([^;]*?)\b(LineChartView|BarChartView|ValueRows|SegmentedBar|ChartSemantics)\b',
      ),
  'checkChartCard( без показа карточки (нужен ChartReader.check)': RegExp(
    r'\bcheckChartCard\(',
  ),
  'revealChartCard( вне поддержки (нужен ChartReader)': RegExp(
    r'\brevealChartCard\(',
  ),
};

List<String> violations(String text) => [
  for (final entry in _rules.entries)
    if (entry.value.hasMatch(_code(text))) entry.key,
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

  test('карточки «Графиков» читаются только через ChartReader', () {
    for (final f in files) {
      if (f.path == _owner) continue;
      expect(violations(f.readAsStringSync()), isEmpty, reason: f.path);
    }
  });

  test('слои 1 и 5 действительно пользуются ChartReader и DetailReader', () {
    for (final name in ['app_flow_test.dart', 'a11y_test.dart']) {
      final text = File('integration_test/$name').readAsStringSync();
      expect(text.contains('ChartReader('), isTrue, reason: name);
      expect(text.contains('DetailReader('), isTrue, reason: name);
    }
  });

  group('положительный контроль: охрана ловит обход', () {
    final bad = {
      "find.byKey(Key('chart-balance'))": 'ключ',
      "find.byKey(const Key('chart-\$id'))": 'ключ',
      "inChart('balance', find.text('x'))": 'inChart',
      'chartCard(id)': 'chartCard',
      'tester.widget<LineChartView>(find.byType(LineChartView))': 'виджет',
      'tester\n  .widget<SegmentedBar>(x)': 'виджет',
      'tester.getRect(find.byType(BarChartView))': 'виджет',
      "find.byKey(const Key('detail-row-1'))": 'строка детали',
      "tester.tap(find.byKey(Key('month-last')))": 'месяц',
      "find.byKey(Key('detail-open-\$id'))": 'открытие детали',
      "find.byKey(const Key('charts-title'))": 'заголовок',
      "tester.widget<Text>(find.byKey(const Key('charts-as-of')))": 'данные на',
      "tester.tap(find.byKey(Key('period-\$months')))": 'период',
      'checkChartCard(tester, card)': 'проверка',
      'revealChartCard(tester, card, name: "x", settle: s)': 'показ',
    };
    for (final entry in bad.entries) {
      test('${entry.value}: ${entry.key}', () {
        expect(violations(entry.key), isNotEmpty);
      });
    }

    test('комментарии не считаются, чистый код проходит', () {
      expect(violations("// find.byKey(Key('chart-balance'))"), isEmpty);
      expect(violations("await chartView.show('balance');"), isEmpty);
      expect(violations("find.byKey(const Key('nav-Графики'))"), isEmpty);
    });

    test(
      'поддержка (владелец) сама содержит эти образцы: правила не пустые',
      () {
        final owner = File(_owner).readAsStringSync();
        expect(violations(owner).length, greaterThanOrEqualTo(4));
      },
    );
  });
}
