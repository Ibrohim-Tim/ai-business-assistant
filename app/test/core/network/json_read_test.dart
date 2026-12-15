import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/core/network/json_read.dart';
import 'package:flutter_test/flutter_test.dart';

Matcher get _bad => throwsA(isA<ApiBadResponse>());

void main() {
  group('asMap, asList, mapList', () {
    test('объект и список проходят, остальное — ApiBadResponse', () {
      expect(asMap(<String, dynamic>{'a': 1}), {'a': 1});
      expect(() => asMap(null), _bad);
      expect(() => asMap([1]), _bad);
      expect(asList([1, 2]), [1, 2]);
      expect(() => asList(null), _bad);
      expect(() => asList({'a': 1}), _bad);
    });

    test(
      'mapList: список объектов; нет ключа, не список, не объект — ошибка',
      () {
        expect(
          mapList({
            'k': [
              {'a': 1},
            ],
          }, 'k'),
          [
            {'a': 1},
          ],
        );
        expect(mapList({'k': <Object>[]}, 'k'), isEmpty);
        expect(() => mapList({}, 'k'), _bad);
        expect(() => mapList({'k': 'x'}, 'k'), _bad);
        expect(
          () => mapList({
            'k': [1],
          }, 'k'),
          _bad,
        );
      },
    );
  });

  group('числа, булево, строки', () {
    test('readInt: только целое', () {
      expect(readInt({'a': 3}, 'a'), 3);
      expect(() => readInt({}, 'a'), _bad);
      expect(() => readInt({'a': null}, 'a'), _bad);
      expect(() => readInt({'a': 1.5}, 'a'), _bad);
      expect(() => readInt({'a': '1'}, 'a'), _bad);
    });

    test('readIntOrNull: null допустим, ключ по требованию', () {
      expect(readIntOrNull({'a': 3}, 'a'), 3);
      expect(readIntOrNull({'a': null}, 'a'), isNull);
      expect(readIntOrNull({}, 'a'), isNull);
      expect(readIntOrNull({'a': null}, 'a', keyRequired: true), isNull);
      expect(() => readIntOrNull({}, 'a', keyRequired: true), _bad);
      expect(() => readIntOrNull({'a': '3'}, 'a'), _bad);
    });

    test('readBool: только булево', () {
      expect(readBool({'a': false}, 'a'), isFalse);
      expect(() => readBool({'a': 0}, 'a'), _bad);
      expect(() => readBool({}, 'a'), _bad);
    });

    test('readString допускает пустую строку, readText нет', () {
      expect(readString({'a': ''}, 'a'), '');
      expect(() => readString({'a': 1}, 'a'), _bad);
      expect(() => readString({}, 'a'), _bad);
      expect(readText({'a': ' x '}, 'a'), ' x ');
      expect(() => readText({'a': ''}, 'a'), _bad);
      expect(() => readText({'a': '  '}, 'a'), _bad);
      expect(() => readText({'a': null}, 'a'), _bad);
    });
  });

  group('даты', () {
    test('dateOf: строка-дата, остальное — ошибка', () {
      expect(dateOf('2026-12-14'), CalendarDate(2026, 12, 14));
      expect(() => dateOf(null), _bad);
      expect(() => dateOf(5), _bad);
      expect(() => dateOf('вчера'), _bad);
      expect(() => dateOf('2026-13-40'), _bad);
    });

    test('dateOrNullOf: null — null, плохое присутствующее — ошибка', () {
      expect(dateOrNullOf(null), isNull);
      expect(dateOrNullOf('2026-01-02'), CalendarDate(2026, 1, 2));
      expect(() => dateOrNullOf('x'), _bad);
      expect(() => dateOrNullOf(3), _bad);
    });

    test('readDate и readDateOrNull по ключу, keyRequired', () {
      expect(readDate({'d': '2026-01-02'}, 'd'), CalendarDate(2026, 1, 2));
      expect(() => readDate({}, 'd'), _bad);
      expect(readDateOrNull({}, 'd'), isNull);
      expect(readDateOrNull({'d': null}, 'd', keyRequired: true), isNull);
      expect(() => readDateOrNull({}, 'd', keyRequired: true), _bad);
      expect(() => readDateOrNull({'d': 'x'}, 'd'), _bad);
    });

    test('softDate: ошибки нет, плохое — null', () {
      expect(softDate({'d': '2026-01-02'}, 'd'), CalendarDate(2026, 1, 2));
      expect(softDate({'d': 'x'}, 'd'), isNull);
      expect(softDate({'d': 3}, 'd'), isNull);
      expect(softDate({}, 'd'), isNull);
    });

    test(
      'castDate: null — null, не строка — TypeError, плохая — FormatException',
      () {
        expect(castDate(null), isNull);
        expect(castDate('2026-01-02'), CalendarDate(2026, 1, 2));
        expect(() => castDate(5), throwsA(isA<TypeError>()));
        expect(() => castDate('x'), throwsFormatException);
      },
    );
  });

  group('списки с разбором', () {
    int parse(Map<String, dynamic> m) => m['n'] as int;

    test('castList: null — пусто, не список — TypeError', () {
      expect(castList(null, parse), isEmpty);
      expect(
        castList([
          {'n': 1},
          {'n': 2},
        ], parse),
        [1, 2],
      );
      expect(() => castList('x', parse), throwsA(isA<TypeError>()));
      expect(() => castList([1], parse), throwsA(isA<TypeError>()));
    });

    test('readList: строго, неизменяемый, null — ошибка', () {
      final list = readList(
        {
          'k': [
            {'n': 1},
          ],
        },
        'k',
        parse,
      );
      expect(list, [1]);
      expect(() => list.add(2), throwsUnsupportedError);
      expect(() => readList({'k': null}, 'k', parse), _bad);
      expect(() => readList({}, 'k', parse), _bad);
      expect(
        () => readList(
          {
            'k': [1],
          },
          'k',
          parse,
        ),
        _bad,
      );
    });
  });
}
