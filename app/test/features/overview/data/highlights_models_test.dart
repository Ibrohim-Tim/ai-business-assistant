import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:flutter_test/flutter_test.dart';

// Разбор ответа плиток: контракт (docs/tz-ai-assistent-mvp.md, «highlights»), терпимость к незнакомым значениям и повреждённым
// плиткам. Строки не форматируются и не пересчитываются. Названия и суммы выдуманные.

Map<String, dynamic> tile({
  Object? id = 'balance',
  Object? value = '1 200 000 ₽',
  Object? caption = 'на счёте',
  Object? tone = 'neutral',
  Object? target = 'balance',
  Object? trend = _absent,
}) => {
  'id': id,
  'value': value,
  'caption': caption,
  'tone': tone,
  'target': target,
  if (!identical(trend, _absent)) 'trend': trend,
};

const Object _absent = Object();

Map<String, dynamic> body(List<Object?> tiles, {Object? asOf = '2026-11-14'}) =>
    {'tiles': tiles, 'as_of': asOf};

void main() {
  group('нормальный ответ', () {
    test('четыре плитки: поля, тон, цель, изменение и дата данных', () {
      final h = Highlights.fromJson(
        body([
          tile(trend: {'direction': 'up', 'text': '+8% за 30 дн.'}),
          tile(
            id: 'overdue_receivables',
            value: '340 000 ₽',
            caption: 'просрочено',
            tone: 'alert',
            target: 'receivables',
          ),
          tile(
            id: 'next_deadline',
            value: '5 дней',
            caption: 'до платежа',
            tone: 'attention',
            target: 'deadlines',
          ),
          tile(id: 'profit_month', target: 'profit'),
        ]),
      );
      expect(h.tiles, hasLength(4));
      expect(h.asOf, CalendarDate(2026, 11, 14));
      final first = h.tiles.first;
      expect(first.id, 'balance');
      expect(first.value, '1 200 000 ₽');
      expect(first.caption, 'на счёте');
      expect(first.tone, HighlightTone.neutral);
      expect(first.target, HighlightTarget.balance);
      expect(first.trend!.direction, HighlightDirection.up);
      expect(first.trend!.text, '+8% за 30 дн.');
      expect(h.tiles[1].tone, HighlightTone.alert);
      expect(h.tiles[1].needsAttention, isTrue);
      expect(h.tiles[2].tone, HighlightTone.attention);
      expect(h.tiles[2].target, HighlightTarget.deadlines);
      expect(h.tiles[3].needsAttention, isFalse);
      expect(h.visibleTiles, hasLength(4));
      expect(h.hasTiles, isTrue);
    });

    test('все известные цели читаются', () {
      for (final t in [
        'balance',
        'receivables',
        'payables',
        'deadlines',
        'expenses',
        'profit',
        'payments',
      ]) {
        expect(HighlightTarget.parse(t).wire, t);
        expect(HighlightTarget.parse(t), isNot(HighlightTarget.unknown));
      }
    });

    test(
      'строки показываются как есть: пробелы, символы и регистр не трогаются',
      () {
        final h = Highlights.fromJson(
          body([
            tile(
              value: '\u2212120\u00a0000\u00a0₽',
              caption: 'Расходы  за месяц',
            ),
            tile(id: 'x'),
          ]),
        );
        expect(h.tiles.first.value, '\u2212120\u00a0000\u00a0₽');
        expect(h.tiles.first.caption, 'Расходы  за месяц');
      },
    );
  });

  group('«без плиток»', () {
    test('пустой список и дата null', () {
      final h = Highlights.fromJson(body(const [], asOf: null));
      expect(h.tiles, isEmpty);
      expect(h.asOf, isNull);
      expect(h.hasTiles, isFalse);
      expect(h.visibleTiles, isEmpty);
    });

    test('одна плитка не показывается: меньше двух — без плиток', () {
      final h = Highlights.fromJson(body([tile()]));
      expect(h.tiles, hasLength(1));
      expect(h.visibleTiles, isEmpty);
      expect(h.hasTiles, isFalse);
    });

    test('две плитки показываются', () {
      final h = Highlights.fromJson(body([tile(), tile(id: 'x')]));
      expect(h.visibleTiles, hasLength(2));
    });

    test('после пропуска повреждённых осталась одна: без плиток', () {
      final h = Highlights.fromJson(body([tile(), 'мусор']));
      expect(h.tiles, hasLength(1));
      expect(h.hasTiles, isFalse);
    });

    test('Highlights.none — только шапка', () {
      expect(Highlights.none.hasTiles, isFalse);
      expect(Highlights.none.asOf, isNull);
    });
  });

  group('незнакомое переживается', () {
    test('незнакомый id: плитка остаётся с серверными текстами', () {
      final h = Highlights.fromJson(
        body([
          tile(id: 'new_metric_2027', value: '7', caption: 'что-то новое'),
          tile(),
        ]),
      );
      expect(h.tiles.first.id, 'new_metric_2027');
      expect(h.tiles.first.value, '7');
      expect(h.tiles.first.caption, 'что-то новое');
    });

    test(
      'незнакомый и отсутствующий target → unknown (плитка без нажатия)',
      () {
        final h = Highlights.fromJson(
          body([
            tile(target: 'warehouse'),
            tile(target: null),
            tile(target: 7),
          ]),
        );
        for (final t in h.tiles) {
          expect(t.target, HighlightTarget.unknown);
        }
        final raw = tile()..remove('target');
        expect(
          Highlights.fromJson(body([raw, tile()])).tiles.first.target,
          HighlightTarget.unknown,
        );
      },
    );

    test('незнакомый tone → neutral (без полоски)', () {
      final h = Highlights.fromJson(
        body([tile(tone: 'critical'), tile(tone: null), tile(tone: 3)]),
      );
      for (final t in h.tiles) {
        expect(t.tone, HighlightTone.neutral);
        expect(t.needsAttention, isFalse);
      }
    });

    test('незнакомое direction → flat, текст остаётся', () {
      final h = Highlights.fromJson(
        body([
          tile(trend: {'direction': 'sideways', 'text': 'без изменений'}),
          tile(trend: {'text': 'нет направления'}),
        ]),
      );
      expect(h.tiles[0].trend!.direction, HighlightDirection.flat);
      expect(h.tiles[0].trend!.text, 'без изменений');
      expect(h.tiles[1].trend!.direction, HighlightDirection.flat);
    });

    test('trend без текста, не объект или отсутствует → без изменения', () {
      final h = Highlights.fromJson(
        body([
          tile(trend: {'direction': 'up'}),
          tile(trend: {'direction': 'up', 'text': '  '}),
          tile(trend: 'вверх'),
          tile(trend: null),
          tile(),
        ]),
      );
      expect(h.tiles.length, 4, reason: 'не больше четырёх');
      for (final t in h.tiles) {
        expect(t.trend, isNull);
      }
    });

    test('лишние поля в плитке и в ответе не мешают', () {
      final raw = tile()..['future'] = {'a': 1};
      final h = Highlights.fromJson({
        ...body([raw, tile()]),
        'extra': 1,
      });
      expect(h.tiles, hasLength(2));
    });
  });

  group('повреждённая плитка пропускается, ответ не падает', () {
    final broken = <String, Object?>{
      'не объект': 'строка',
      'null': null,
      'список': [1, 2],
      'id не строка': tile(id: 5),
      'пустой id': tile(id: ''),
      'нет value': tile(value: null),
      'value не строка': tile(value: 100),
      'пустой value': tile(value: '   '),
      'нет caption': tile(caption: null),
      'caption не строка': tile(caption: 1),
      'пустой caption': tile(caption: ''),
    };
    broken.forEach((name, bad) {
      test(name, () {
        final h = Highlights.fromJson(body([tile(), bad, tile(id: 'x')]));
        expect(h.tiles.map((t) => t.id), ['balance', 'x']);
      });
    });
  });

  group('форма ответа', () {
    test('нет ключа tiles или он не список → ошибка секции', () {
      for (final bad in <Map<String, dynamic>>[
        {'as_of': '2026-11-14'},
        {'tiles': null},
        {'tiles': 'нет'},
        {
          'tiles': {'a': 1},
        },
        <String, dynamic>{},
      ]) {
        expect(() => Highlights.fromJson(bad), throwsA(isA<ApiBadResponse>()));
      }
    });

    test('больше четырёх плиток: лишние отбрасываются', () {
      final h = Highlights.fromJson(
        body([for (var i = 0; i < 7; i++) tile(id: 'p$i')]),
      );
      expect(h.tiles.map((t) => t.id), ['p0', 'p1', 'p2', 'p3']);
    });

    test('нечитаемая дата → null, плитки целы', () {
      for (final bad in <Object?>['вчера', '2026-13-40', 5, null]) {
        final h = Highlights.fromJson(body([tile(), tile(id: 'x')], asOf: bad));
        expect(h.asOf, isNull, reason: '$bad');
        expect(h.tiles, hasLength(2));
      }
    });

    test('список плиток неизменяем', () {
      final h = Highlights.fromJson(body([tile(), tile(id: 'x')]));
      expect(() => h.tiles.add(h.tiles.first), throwsUnsupportedError);
    });

    test('равенство по значению', () {
      expect(
        Highlights.fromJson(body([tile(), tile(id: 'x')])),
        Highlights.fromJson(body([tile(), tile(id: 'x')])),
      );
      expect(
        Highlights.fromJson(body([tile(), tile(id: 'x')])),
        isNot(Highlights.fromJson(body([tile(), tile(id: 'y')]))),
      );
    });
  });
}
