import 'dart:math' as math;

import 'package:app/core/format/compact_money.dart' show AxisUnit;
import 'package:app/features/charts/ui/chart_colors.dart';
import 'package:app/features/charts/ui/chart_layout.dart'
    show chartLabelFontSize;
import 'package:app/features/money/data/money_models.dart';
import 'package:app/features/money/ui/forecast_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/money_fixture.dart';
import '../../../support/roboto.dart';

const _style = TextStyle(fontSize: chartLabelFontSize, fontFamily: 'Roboto');

MoneyForecast _report(Map<String, Object?> json, {bool flatHistory = false}) {
  if (flatHistory) {
    for (final p in json['history']! as List<Object?>) {
      (p! as Map<String, Object?>)['balance_kopecks'] = json['balance_kopecks'];
    }
  }
  return MoneyForecast.fromJson(json);
}

/// Три набора: пилот (минус, с разрывом из-за просрочки), демо (положительный) и набор без разрыва и без событий.
Map<String, MoneyForecast Function(int horizon)> _sets() => {
  'пилот: минус, разрыв': (h) => _report(
    forecastJson(
      h,
      receiptsWindow: 220000000,
      events: const [
        (1, 'overdue', 'Поставщик 181', 330000000),
        (9, 'overdue', 'Поставщик 042', 290000000),
        (20, 'regular', 'Зарплата', 100000000),
      ],
    ),
  ),
  'демо: положительный': (h) =>
      _report(forecastJson(h, kind: MoneyCase.enough)),
  'без разрыва и без событий': (h) =>
      _report(forecastJson(h, kind: MoneyCase.enough, events: const [])),
};

Map<String, MoneyForecast Function(int horizon)> _edges() => {
  'все значения равны': (h) => _report(
    forecastJson(
      h,
      kind: MoneyCase.enough,
      receiptsWindow: 0,
      events: const [],
    ),
    flatHistory: true,
  ),
  'одно событие': (h) => _report(
    forecastJson(
      h,
      kind: MoneyCase.enough,
      events: const [(5, 'payable', 'Поставщик 017', 40000000)],
    ),
  ),
  'нет событий': (h) =>
      _report(forecastJson(h, kind: MoneyCase.enough, events: const [])),
  'диапазон целиком выше нуля': (h) =>
      _report(forecastJson(h, kind: MoneyCase.enough)),
  'диапазон пересекает ноль': (h) => _report(forecastJson(h)),
  'разрыв только в осторожном': (h) =>
      _report(forecastJson(h, kind: MoneyCase.cautious)),
};

ForecastChartPlan _plan(MoneyForecast r, double width, {bool hide = false}) =>
    planForecastChart(
      model: ForecastChartModel(r),
      size: Size(width, 236),
      style: _style,
      scaler: TextScaler.noScaling,
      hide: hide,
    );

/// Пересекает ли подпись какую-нибудь нарисованную линию (проверка по точкам вдоль отрезков с шагом в пиксель).
bool _hitsStroke(Rect r, ForecastChartPlan plan) {
  final box = r.inflate(1);
  for (final s in plan.strokes) {
    for (var i = 0; i + 1 < s.length; i++) {
      final a = s[i], b = s[i + 1];
      final n = math.max(1, (b - a).distance.ceil());
      for (var k = 0; k <= n; k++) {
        if (box.contains(Offset.lerp(a, b, k / n)!)) return true;
      }
    }
  }
  return false;
}

void _expectClean(ForecastChartPlan plan, String reason) {
  final labels = plan.labels;
  final canvas = Offset.zero & plan.size;
  for (var i = 0; i < labels.length; i++) {
    final a = labels[i];
    expect(
      canvas.inflate(0.5).contains(a.rect.topLeft) &&
          canvas.inflate(0.5).contains(a.rect.bottomRight),
      isTrue,
      reason: '$reason: «${a.text}» выходит за холст ${a.rect}',
    );
    for (var j = i + 1; j < labels.length; j++) {
      expect(
        a.rect.overlaps(labels[j].rect),
        isFalse,
        reason:
            '$reason: «${a.text}» ${a.rect} налезает на «${labels[j].text}» ${labels[j].rect}',
      );
    }
    if (a.kind == LabelKind.eventTitle ||
        a.kind == LabelKind.eventWho ||
        a.kind == LabelKind.minimum) {
      expect(
        _hitsStroke(a.rect, plan),
        isFalse,
        reason: '$reason: «${a.text}» лежит на линии',
      );
    }
  }
  // нулевая пунктирная линия тоже препятствие: независимо от списка линий плана ни одна из трёх подписей не лежит на ней
  if (plan.model.zeroVisible) {
    final zy = plan.y(0);
    for (final l in labels.where(
      (l) =>
          l.kind == LabelKind.eventTitle ||
          l.kind == LabelKind.eventWho ||
          l.kind == LabelKind.minimum,
    )) {
      expect(
        zy > l.rect.top - 1 && zy < l.rect.bottom + 1,
        isFalse,
        reason: '$reason: «${l.text}» лежит на нулевой линии',
      );
    }
  }
  // вертикаль «сегодня» тоже препятствие для подписей платежей и минимума
  final tx = plan.x(0);
  for (final l in labels.where(
    (l) =>
        l.kind == LabelKind.eventTitle ||
        l.kind == LabelKind.eventWho ||
        l.kind == LabelKind.minimum,
  )) {
    expect(
      tx > l.rect.left - 1 && tx < l.rect.right + 1,
      isFalse,
      reason: '$reason: «${l.text}» лежит на линии «сегодня»',
    );
  }
  // подписи концов линий: порядок сверху вниз по значениям, расстояние не меньше зазора
  final ends = labels.where((l) => l.kind == LabelKind.end).toList()
    ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
  for (var i = 1; i < ends.length; i++) {
    expect(
      ends[i].rect.center.dy - ends[i - 1].rect.center.dy,
      greaterThanOrEqualTo(forecastEndLabelGap - 0.001),
      reason: '$reason: подписи концов ближе ${forecastEndLabelGap.toInt()} px',
    );
  }
}

void main() {
  setUpAll(loadRoboto);

  group('подписи не налезают друг на друга и на линии', () {
    for (final width in [296.0, 326.0]) {
      // 296 и 326: внутренняя ширина карточки на экранах 360 и 390 pt
      for (final entry in {..._sets(), ..._edges()}.entries) {
        for (final horizon in [30, 60, 90]) {
          test('${entry.key}, $horizon дней, ширина ${width.toInt()}', () {
            final plan = _plan(entry.value(horizon), width);
            _expectClean(plan, '${entry.key}/$horizon/$width');
            // даты и «сегодня» есть всегда
            expect(plan.labels.any((l) => l.kind == LabelKind.today), isTrue);
            expect(
              plan.labels.where((l) => l.kind == LabelKind.date).length,
              greaterThanOrEqualTo(2),
            );
          });
        }
      }
    }
  });

  group('что именно подписано', () {
    test('пилот: концы линий, два крупных платежа и минимум', () {
      final plan = _plan(_sets()['пилот: минус, разрыв']!(30), 326);
      final byKind = <LabelKind, List<String>>{};
      for (final l in plan.labels) {
        byKind.putIfAbsent(l.kind, () => []).add(l.text);
      }
      expect(byKind[LabelKind.end], hasLength(3));
      expect(byKind[LabelKind.minimum], hasLength(1));
      expect(byKind[LabelKind.minimum]!.single, startsWith('Минимум −'));
      // подписаны не больше двух самых крупных платежей
      expect(byKind[LabelKind.eventTitle]?.length ?? 0, lessThanOrEqualTo(2));
      expect(
        byKind[LabelKind.eventTitle]?.length ?? 0,
        greaterThanOrEqualTo(1),
      );
      expect(
        byKind[LabelKind.eventTitle]!.every((t) => t.contains(': −')),
        isTrue,
      );
      // даты на реальных точках: начало истории, сегодня, середина, конец
      expect(byKind[LabelKind.date], hasLength(4));
    });

    test('подписи концов совпадают со значениями на конце горизонта и цветом линий', () {
      final r = _sets()['пилот: минус, разрыв']!(30);
      final m = ForecastChartModel(r);
      final plan = _plan(r, 326);
      final ends = plan.labels.where((l) => l.kind == LabelKind.end).toList();
      final byRole = {for (final l in ends) l.role: l.text};
      expect(byRole[LabelRole.high], m.shortValue(m.high.last));
      expect(byRole[LabelRole.mid], m.shortValue(m.mid.last));
      expect(byRole[LabelRole.low], m.shortValue(m.low.last));
      // сверху вниз: оптимистичный, ожидаемый, осторожный
      ends.sort((a, b) => a.rect.top.compareTo(b.rect.top));
      expect(ends.map((l) => l.role).toList(), [
        LabelRole.high,
        LabelRole.mid,
        LabelRole.low,
      ]);
    });

    test('«Скрывать суммы»: ни шкалы, ни концов, ни событий, ни минимума', () {
      for (final entry in _sets().entries) {
        final plan = _plan(entry.value(30), 326, hide: true);
        final kinds = plan.labels.map((l) => l.kind).toSet();
        expect(kinds, {LabelKind.date, LabelKind.today}, reason: entry.key);
        expect(
          plan.labels.any((l) => RegExp(r'\d,\d|₽').hasMatch(l.text)),
          isFalse,
        );
      }
    });
  });

  group('краевые случаи', () {
    test(
      'единица оси: тысячи, пока все значения меньше миллиона по модулю',
      () {
        Map<String, Object?> scaled(int divisor) {
          final j = forecastJson(30, kind: MoneyCase.enough);
          for (final p in j['history']! as List<Object?>) {
            final m = p! as Map<String, Object?>;
            m['balance_kopecks'] = (m['balance_kopecks']! as int) ~/ divisor;
          }
          for (final sc in j['scenarios']! as List<Object?>) {
            for (final p
                in (sc! as Map<String, Object?>)['series']! as List<Object?>) {
              final m = p! as Map<String, Object?>;
              m['balance_kopecks'] = (m['balance_kopecks']! as int) ~/ divisor;
            }
          }
          return j;
        }

        expect(ForecastChartModel(_report(scaled(1))).unit, AxisUnit.millions);
        // те же ряды в десять раз меньше: от ста тысяч до миллиона, единица тысячи
        final m = ForecastChartModel(_report(scaled(10)));
        expect(m.unit, AxisUnit.thousands);
      },
    );

    test('десятичные знаки оси: целые деления без знаков, дробные с ними', () {
      var fractional = 0;
      for (final divisor in [1, 2, 3, 10, 40]) {
        final j = forecastJson(60, kind: MoneyCase.enough);
        for (final p in j['history']! as List<Object?>) {
          final m = p! as Map<String, Object?>;
          m['balance_kopecks'] = (m['balance_kopecks']! as int) ~/ divisor;
        }
        for (final sc in j['scenarios']! as List<Object?>) {
          for (final p
              in (sc! as Map<String, Object?>)['series']! as List<Object?>) {
            final m = p! as Map<String, Object?>;
            m['balance_kopecks'] = (m['balance_kopecks']! as int) ~/ divisor;
          }
        }
        final m = ForecastChartModel(_report(j));
        final whole = m.ticks.every((t) => t % m.unit.kopecks == 0);
        expect(m.axisDecimals == 0, whole, reason: 'делитель $divisor');
        final labels = m.ticks.map(m.axisLabel).toList();
        expect(labels.toSet(), hasLength(labels.length), reason: '$labels');
        if (!whole) fractional++;
      }
      // узкий диапазон (все значения равны): деления с десятыми, подписи различаются
      final flat = ForecastChartModel(_edges()['все значения равны']!(30));
      final flatLabels = flat.ticks.map(flat.axisLabel).toList();
      expect(
        flatLabels.toSet(),
        hasLength(flatLabels.length),
        reason: '$flatLabels',
      );
      if (flat.axisDecimals > 0) fractional++;
      expect(
        fractional,
        greaterThan(0),
        reason: 'нет набора с дробными делениями',
      );
    });

    test('сценарии расходятся с первого дня, где различается хотя бы один', () {
      final j = forecastJson(30, kind: MoneyCase.enough);
      final sc = (j['scenarios']! as List<Object?>)
          .map((e) => (e! as Map<String, Object?>)['series']! as List<Object?>)
          .toList();
      int bal(int s, int d) =>
          (sc[s][d]! as Map<String, Object?>)['balance_kopecks']! as int;
      for (var d = 0; d <= 30; d++) {
        final mid = bal(1, d);
        (sc[0][d]! as Map<String, Object?>)['balance_kopecks'] = mid;
        (sc[2][d]! as Map<String, Object?>)['balance_kopecks'] = d <= 1
            ? mid
            : mid + 1000;
      }
      // осторожный равен ожидаемому всё время, оптимистичный отрывается со второго дня
      expect(ForecastChartModel(_report(j)).split, 1);
    });

    test(
      'выноска от подписи минимума: есть, когда подпись дальше 14 px от точки',
      () {
        var withLeader = 0;
        var without = 0;
        for (final width in [326.0, 360.0, 390.0]) {
          for (final h in [30, 60, 90]) {
            for (final make in [..._sets().values, ..._edges().values]) {
              final plan = _plan(make(h), width);
              final dot = plan.minDot;
              if (dot == null) continue;
              final label = plan.labels.where(
                (l) => l.kind == LabelKind.minimum,
              );
              if (label.isEmpty) continue;
              final far = !label.first.rect.inflate(14).contains(dot);
              expect(
                plan.minLeader != null,
                far,
                reason: 'ширина $width, горизонт $h',
              );
              far ? withLeader++ : without++;
            }
          }
        }
        expect(withLeader, greaterThan(0));
        expect(without, greaterThan(0));
      },
    );

    test('«Скрывать суммы»: строка выбранного дня только с датой', () {
      final m = ForecastChartModel(_edges()['диапазон пересекает ноль']!(30));
      final shown = selectedDayText(m, 3, hide: false);
      final hidden = selectedDayText(m, 3, hide: true);
      expect(shown, contains('оптим.'));
      expect(shown, startsWith(hidden));
      expect(hidden, isNot(contains('оптим.')));
      expect(hidden, isNot(contains(':')));
    });

    test(
      'все значения равны: общая линия, расхождения нет, подписи на месте',
      () {
        final r = _edges()['все значения равны']!(30);
        final m = ForecastChartModel(r);
        expect(m.split, m.last);
        expect(m.zeroVisible, isFalse);
        final plan = _plan(r, 326);
        expect(plan.labels.where((l) => l.kind == LabelKind.end), hasLength(3));
        expect(plan.labels.where((l) => l.kind == LabelKind.minimum), isEmpty);
      },
    );

    test(
      'диапазон целиком выше нуля: нуля и красной зоны нет, минимума нет',
      () {
        final r = _edges()['диапазон целиком выше нуля']!(30);
        final m = ForecastChartModel(r);
        expect(m.zeroVisible, isFalse);
        expect(m.minDay, isNull);
        expect(_plan(r, 326).minDot, isNull);
      },
    );

    test('диапазон пересекает ноль: ноль виден, минимум подписан', () {
      final r = _edges()['диапазон пересекает ноль']!(30);
      final m = ForecastChartModel(r);
      expect(m.zeroVisible, isTrue);
      expect(m.minDay, isNotNull);
      final plan = _plan(r, 326);
      expect(plan.minDot, isNotNull);
      expect(
        plan.labels.where((l) => l.kind == LabelKind.minimum),
        hasLength(1),
      );
    });

    test('нет событий: подписей платежей нет; одно событие: подписано', () {
      expect(
        _plan(
          _edges()['нет событий']!(30),
          326,
        ).labels.where((l) => l.kind == LabelKind.eventTitle),
        isEmpty,
      );
      expect(
        _plan(
          _edges()['одно событие']!(30),
          326,
        ).labels.where((l) => l.kind == LabelKind.eventTitle),
        hasLength(1),
      );
    });

    test('единицы оси: миллионы только когда есть значение от миллиона', () {
      expect(
        ForecastChartModel(_sets()['пилот: минус, разрыв']!(30)).inMillions,
        isTrue,
      );
      final small = forecastJson(30, kind: MoneyCase.enough, events: const []);
      // уменьшаем все остатки до сотен тысяч рублей
      for (final s in small['scenarios']! as List<Object?>) {
        for (final p
            in (s! as Map<String, Object?>)['series']! as List<Object?>) {
          final m = p! as Map<String, Object?>;
          m['balance_kopecks'] = (m['balance_kopecks']! as int) ~/ 100;
        }
        (s as Map<String, Object?>)['min_balance_kopecks'] =
            (s['min_balance_kopecks']! as int) ~/ 100;
      }
      for (final p in small['history']! as List<Object?>) {
        final m = p! as Map<String, Object?>;
        m['balance_kopecks'] = (m['balance_kopecks']! as int) ~/ 100;
      }
      final model = ForecastChartModel(MoneyForecast.fromJson(small));
      expect(model.inMillions, isFalse);
      expect(model.unit.label, 'тыс. ₽');
      expect(model.withUnit(23159400), '232 тыс. ₽');
    });

    test('общий участок до расхождения сценариев', () {
      final m = ForecastChartModel(_sets()['демо: положительный']!(30));
      // сценарии различаются поступлениями: уже со второго дня
      expect(m.split, 0);
      expect(
        m.low[m.split] == m.mid[m.split] && m.mid[m.split] == m.high[m.split],
        isTrue,
      );
      expect(m.low[m.split + 1] < m.high[m.split + 1], isTrue);
    });

    test('история: только последняя половина горизонта', () {
      for (final (h, days) in [(30, 14), (60, 30), (90, 45)]) {
        final m = ForecastChartModel(_sets()['демо: положительный']!(h));
        expect(m.historyDays, days);
        expect(m.historyPoints.length, days);
        expect(m.first, -days);
        expect(m.historyPoints.every((p) => p.$1 < 0), isTrue);
      }
    });
  });

  group('цвета сценариев', () {
    double lum(Color c) {
      double f(double v) => v <= 0.03928
          ? v / 12.92
          : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
    }

    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    test(
      'каждая линия не темнее 3:1 на карточке своей темы и цвета различны',
      () {
        for (final (palette, card) in [
          (ChartPalette.light, const Color(0xFFFFFFFF)),
          (ChartPalette.dark, ChartPalette.dark.marker),
        ]) {
          final colors = [
            palette.scenarioHigh,
            palette.scenarioMid,
            palette.scenarioLow,
          ];
          for (final c in colors) {
            expect(
              ratio(c, card),
              greaterThanOrEqualTo(3.0),
              reason: '$c на $card',
            );
          }
          expect(colors.toSet(), hasLength(3));
        }
      },
    );
  });
}
