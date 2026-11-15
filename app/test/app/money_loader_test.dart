import 'package:app/app/money_loader.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/wcag.dart';

// Индикатор загрузки (₽, диаграмма, «AI» в квадрате, календарь, щит): цикл по времени (чистая функция), рисование штрихом, режимы без анимации (настройка тестов и
// «Уменьшить движение»), семантика, тикер (экран не виден, удаление виджета), размер при крупном шрифте.

// одна тема на все кадры теста: новая ThemeData при каждой пересборке запускала бы анимацию смены темы, и это считалось бы тикером
final ThemeData testTheme = buildAppTheme();

Duration ms(num v) => Duration(microseconds: (v * 1000).round());

MoneyLoaderFrame at(num milliseconds) => moneyLoaderFrameAt(ms(milliseconds));

Widget host(
  Widget child, {
  bool disableAnimations = false,
  double scale = 1.0,
  bool tickers = true,
}) => MaterialApp(
  theme: testTheme,
  home: MediaQuery(
    data: MediaQueryData(
      disableAnimations: disableAnimations,
      textScaler: TextScaler.linear(scale),
    ),
    child: TickerMode(
      enabled: tickers,
      child: Scaffold(body: Center(child: child)),
    ),
  ),
);

/// Включает анимацию индикатора на время теста (во всех тестах она выключена общей настройкой) и возвращает как было.
void animationsOn() {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
}

RenderBox paintBox(WidgetTester tester) => tester.renderObject<RenderBox>(
  find
      .descendant(
        of: find.byType(MoneyLoader),
        matching: find.byType(CustomPaint),
      )
      .first,
);

/// Холст, который записывает вызовы рисования (для проверок толщины, концов и стыков, «точек»).
class Rec implements Canvas {
  final List<String> calls = [];
  final List<Paint> paints = [];
  final List<Path> paths = [];
  double? factor;

  @override
  void scale(double sx, [double? sy]) {
    calls.add('scale');
    factor = sx;
  }

  @override
  void save() => calls.add('save');

  @override
  void restore() => calls.add('restore');

  @override
  void drawPath(Path path, Paint paint) {
    calls.add('drawPath');
    paths.add(path);
    paints.add(paint);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation.memberName.toString());
    return null;
  }
}

void main() {
  group('время → кадр: границы цикла', () {
    test('набор из пяти знаков, 2,0 с на знак: рисование 0,8, пауза 0,4, стирание 0,8; цикл 10 с (значения записаны отдельно от кода)', () {
      expect(moneyLoaderGlyphCount, 5);
      expect(moneyLoaderDrawMs, 800);
      expect(moneyLoaderHoldMs, 400);
      expect(moneyLoaderEraseMs, 800);
      expect(moneyLoaderGlyphMs, 2000);
      expect(moneyLoaderCycle, const Duration(milliseconds: 10000));
      expect(moneyLoaderContourCounts, hasLength(moneyLoaderGlyphCount));
    });

    test('начало цикла: ₽, штрих только начался', () {
      expect(at(0), const MoneyLoaderFrame(0, 0));
    });

    test('смена знака ровно каждые 2000 мс, прогресс нового знака с нуля', () {
      for (var k = 1; k < 5; k++) {
        expect(at(k * 2000 - 0.001).glyph, k - 1, reason: 'до границы $k');
        expect(at(k * 2000), MoneyLoaderFrame(k, 0), reason: 'граница $k');
      }
      expect(at(9999.999).glyph, 4);
    });

    test(
      'конец цикла возвращает ₽ с нуля; время по модулю, отрицательное тоже',
      () {
        expect(at(10000), at(0));
        expect(at(10000 + 1300), at(1300));
        expect(at(10000 * 7 + 50), at(50));
        expect(at(-1).glyph, 4);
        expect(at(-1), at(9999));
        expect(at(-10000), at(0));
        expect(at(-2000), at(8000));
        expect(at(-0.001), at(9999.999));
      },
    );

    test('рисование заканчивается на 800 мс знака, пауза до 1200 мс, стирание начинается с полного знака', () {
      expect(at(799.999).progress, lessThan(1));
      expect(at(800).progress, 1);
      expect(at(1000).progress, 1);
      expect(at(1200).progress, 1);
      expect(at(1200.001).progress, lessThan(1));
      expect(at(1999.999).progress, lessThan(1e-6));
    });

    test('у всех знаков одно и то же время: те же прогресс и фазы на тех же сдвигах', () {
      for (var k = 0; k < 5; k++) {
        for (final off in [
          0,
          1,
          100,
          400,
          799,
          800,
          1000,
          1200,
          1201,
          1600,
          1999,
        ]) {
          final f = at(k * 2000 + off);
          expect(f.glyph, k);
          expect(f.progress, at(off).progress, reason: 'знак $k, сдвиг $off');
        }
      }
      // каждый знак показан 2000 мс, полным стоит одно и то же число кадров (800…1200 мс, кадры по миллисекунде)
      final shown = List.filled(5, 0);
      final whole = List.filled(5, 0);
      for (var t = 0; t < 10000; t++) {
        final f = at(t);
        shown[f.glyph]++;
        if (f.progress == 1) whole[f.glyph]++;
      }
      expect(shown, [2000, 2000, 2000, 2000, 2000]);
      expect(whole, [401, 401, 401, 401, 401]);
    });

    test('рисование: прогресс не убывает; пауза: ровно 1; стирание: прогресс монотонно убывает; всё в 0…1', () {
      for (var k = 0; k < 5; k++) {
        var last = -1.0;
        for (var off = 0; off < 2000; off++) {
          final p = at(k * 2000 + off).progress;
          expect(p, inInclusiveRange(0, 1), reason: 'знак $k, $off мс');
          if (off < 800) {
            expect(p, greaterThanOrEqualTo(last), reason: 'рисование, $off мс');
          } else if (off <= 1200) {
            expect(p, 1, reason: 'пауза, $off мс');
          } else {
            expect(
              p,
              lessThanOrEqualTo(last),
              reason: 'стирание идёт в обратную сторону, $off мс',
            );
          }
          last = p;
        }
        expect(last, lessThan(1e-3), reason: 'к концу знака стёрт почти весь');
      }
    });

    test('стирание — рисование наоборот: прогресс на x мс после паузы равен прогрессу на (800 − x) мс рисования', () {
      for (var x = 0.0; x <= 800; x += 25) {
        expect(
          at(1200 + x).progress,
          closeTo(at(800 - x).progress, 1e-9),
          reason: 'x = $x',
        );
      }
    });

    test(
      'в середине рисования и стирания прогресс 0,5 (кривая симметрична)',
      () {
        expect(at(400).progress, closeTo(0.5, 1e-9));
        expect(at(1600).progress, closeTo(0.5, 1e-9));
        expect(at(2000 + 400).progress, closeTo(0.5, 1e-9));
      },
    );

    test('на стыке знаков нет пустого кадра и скачка: нуль только в самый момент стыка, рядом оба знака почти с нуля', () {
      var zeros = 0;
      var last = at(-1).progress;
      for (var t = 0; t < 20000; t++) {
        final f = at(t);
        if (f.progress == 0) {
          zeros++;
          expect(t % 2000, 0, reason: 'нуль не на стыке: $t мс');
        }
        expect(
          (f.progress - last).abs(),
          lessThan(0.01),
          reason: 'скачок прогресса на $t мс',
        );
        last = f.progress;
      }
      expect(zeros, 10, reason: 'два цикла по пять стыков');
      for (var k = 1; k < 5; k++) {
        expect(at(k * 2000 - 0.001).progress, lessThan(1e-6));
        expect(at(k * 2000 + 0.001).progress, lessThan(1e-6));
        expect(at(k * 2000 + 0.001).progress, greaterThan(0));
      }
    });
  });

  group('штрих идёт по длине контуров', () {
    test('прогресс 0 — нулевая длина, 1 — полная, 0,5 — половина, дальше только растёт', () {
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        final total = moneyLoaderGlyphLength(g);
        expect(total, greaterThan(20), reason: 'у знака $g есть длина');
        expect(moneyLoaderDrawnLength(g, 0), 0);
        expect(moneyLoaderDrawnLength(g, 1), closeTo(total, 1e-6));
        expect(
          moneyLoaderDrawnLength(g, 0.5),
          closeTo(total / 2, total * 0.01),
        );
        expect(
          moneyLoaderDrawnLength(g, 0.25),
          closeTo(total / 4, total * 0.01),
        );
        var last = -1.0;
        for (var p = 0.0; p <= 1.0; p += 0.05) {
          final len = moneyLoaderDrawnLength(g, p);
          expect(
            len,
            greaterThanOrEqualTo(last),
            reason: 'знак $g, прогресс $p',
          );
          last = len;
        }
      }
    });

    test(
      'при стирании длина дорисованного убывает вместе с прогрессом до нуля',
      () {
        for (var g = 0; g < moneyLoaderGlyphCount; g++) {
          final total = moneyLoaderGlyphLength(g);
          var last = double.infinity;
          for (var off = 1200; off < 2000; off += 10) {
            final len = moneyLoaderDrawnLength(g, at(g * 2000 + off).progress);
            expect(len, lessThanOrEqualTo(last), reason: 'знак $g, $off мс');
            last = len;
          }
          expect(
            moneyLoaderDrawnLength(g, at(g * 2000 + 1200).progress),
            closeTo(total, 1e-6),
          );
          expect(last, lessThan(total * 0.01));
        }
      },
    );

    test('«точка» вместо штриха (штрих короче своей толщины, круглый конец) бывает только в начале рисования и в конце стирания и не дольше пятой части времени знака: это не дефект', () {
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        var dotMs = 0;
        var firstLine = -1;
        for (var off = 0; off < 2000; off += 5) {
          final progress = at(g * 2000 + off).progress;
          final length = moneyLoaderDrawnLength(g, progress);
          final dot = length > 0 && length < moneyLoaderStrokeUnits;
          if (dot) {
            dotMs += 5;
            expect(
              off < 400 || off > 1600,
              isTrue,
              reason: 'знак $g: точка посреди показа, $off мс',
            );
          }
          if (firstLine < 0 && length >= moneyLoaderStrokeUnits) {
            firstLine = off;
          }
        }
        expect(
          dotMs,
          lessThanOrEqualTo(400),
          reason: 'знак $g: точка дольше пятой части времени знака',
        );
        expect(
          firstLine,
          inInclusiveRange(1, 399),
          reason: 'знак $g: штрих длиннее точки с этого мс рисования',
        );
      }
    });

    test('прогресс за пределами 0…1 прижимается к краям', () {
      expect(moneyLoaderDrawnLength(0, -1), 0);
      expect(
        moneyLoaderDrawnLength(0, 2),
        closeTo(moneyLoaderGlyphLength(0), 1e-6),
      );
    });
  });

  group('кривая рисования и стирания', () {
    test('начало рисования медленное (замедление): четверть времени — меньше четверти длины, конец тоже замедляется', () {
      expect(at(200).progress, lessThan(0.25));
      expect(at(200).progress, closeTo(Curves.easeInOut.transform(0.25), 1e-9));
      expect(at(600).progress, greaterThan(0.75));
    });

    test('стирание тоже плавное: сначала медленно, в конце замедляется', () {
      expect(at(1200 + 200).progress, greaterThan(0.75));
      expect(
        at(1200 + 200).progress,
        closeTo(1 - Curves.easeInOut.transform(0.25), 1e-9),
      );
      expect(at(1200 + 600).progress, lessThan(0.25));
    });
  });

  group('рисование знаков', () {
    Future<void> pumpPainter(
      WidgetTester tester,
      MoneyLoaderFrame frame, {
      double side = 24,
      Color color = const Color(0xFF0F5E6E),
    }) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: CustomPaint(
            size: Size.square(side),
            painter: MoneyLoaderPainter(frame: () => frame, color: color),
          ),
        ),
      ),
    );

    RenderBox box(WidgetTester tester) =>
        tester.renderObject<RenderBox>(find.byType(CustomPaint).last);

    test('число контуров: ₽ — 2, диаграмма — 4 (оси и три столбика), «AI» в квадрате — 4 (квадрат и три буквы), календарь — 3, щит — 2; не зависит от размера', () {
      expect(moneyLoaderContourCounts, [2, 4, 4, 3, 2]);
      for (final side in [20.0, 24.0, 27.99, 28.0, 36.0, 160.0]) {
        expect(moneyLoaderContourCountsAt(side), [
          2,
          4,
          4,
          3,
          2,
        ], reason: '$side pt');
      }
    });

    test('толщины и порог букв «AI» записаны отдельно от кода: тонкие 1,5 от 28 pt, толстые 2,0 ниже', () {
      expect(moneyLoaderStrokeUnits, 2.5);
      expect(moneyLoaderBarStrokeUnits, 3.2);
      expect(moneyLoaderLetterStrokeUnits, 1.5);
      expect(moneyLoaderLetterThickStrokeUnits, 2.0);
      expect(moneyLoaderLetterThinMinSide, 28);
      expect(moneyLoaderCheckStrokeUnits, 1.8);
      // у каждой отдельной линии толщина меньше основной, кроме столбиков (они шире)
      expect(
        moneyLoaderLetterStrokeUnits,
        lessThan(moneyLoaderLetterThickStrokeUnits),
      );
      expect(
        moneyLoaderLetterThickStrokeUnits,
        lessThan(moneyLoaderStrokeUnits),
      );
      expect(moneyLoaderCheckStrokeUnits, lessThan(moneyLoaderStrokeUnits));
      expect(moneyLoaderBarStrokeUnits, greaterThan(moneyLoaderStrokeUnits));
      // размеры в приложении: 20 (кнопка) — толстые буквы, 32 и 36 (блокировка, заставка) и 160 (предпросмотр) — тонкие
      expect(20.0, lessThan(moneyLoaderLetterThinMinSide));
      for (final side in [32.0, 36.0, 160.0]) {
        expect(side, greaterThanOrEqualTo(moneyLoaderLetterThinMinSide));
      }
    });

    test('длины контуров каждого знака записаны литералами: случайная правка координат (форма подобрана вручную) не пройдёт молча', () {
      const expected = [
        [41.754, 8.5],
        [30.0, 3.2, 9.6, 7.2], // оси «L» одним контуром, три столбика
        // квадрат, затем буквы: «A» ногами, перекладина, «I»
        [54.461, 15.154, 4.06, 7.0],
        [72.974, 5.0, 5.0],
        // щит, галочка
        [47.053, 9.892],
      ];
      for (final side in [20.0, 160.0]) {
        for (var g = 0; g < moneyLoaderGlyphCount; g++) {
          final lengths = moneyLoaderContourLengths(g, side: side);
          expect(lengths, hasLength(expected[g].length), reason: 'знак $g');
          for (var i = 0; i < lengths.length; i++) {
            expect(
              lengths[i],
              closeTo(expected[g][i], 0.01),
              reason: 'знак $g, контур $i, $side pt',
            );
          }
        }
      }
    });

    for (var g = 0; g < 5; g++) {
      testWidgets('знак $g: прогресс 0 ничего не рисует', (tester) async {
        await pumpPainter(tester, MoneyLoaderFrame(g, 0));
        expect(box(tester), paintsExactlyCountTimes(#drawPath, 0));
      });

      testWidgets(
        'знак $g: прогресс 1 на размере 24 рисует знак целиком, все контуры',
        (tester) async {
          await pumpPainter(tester, MoneyLoaderFrame(g, 1));
          expect(
            box(tester),
            paintsExactlyCountTimes(#drawPath, [2, 4, 4, 3, 2][g]),
          );
        },
      );
    }

    testWidgets(
      '«AI» в квадрате рисует четыре контура и ниже порога букв, и выше',
      (tester) async {
        for (final side in [20.0, 27.5, 28.0, 48.0]) {
          await pumpPainter(tester, const MoneyLoaderFrame(2, 1), side: side);
          expect(
            box(tester),
            paintsExactlyCountTimes(#drawPath, 4),
            reason: '$side pt',
          );
        }
      },
    );

    testWidgets(
      'середина штриха: дорисован только первый контур ₽ или его часть, не все',
      (tester) async {
        await pumpPainter(tester, const MoneyLoaderFrame(0, 0.3));
        expect(box(tester), paintsExactlyCountTimes(#drawPath, 1));
        await pumpPainter(tester, const MoneyLoaderFrame(0, 0.99));
        expect(box(tester), paintsExactlyCountTimes(#drawPath, 2));
      },
    );

    testWidgets(
      'цвет штриха тот же на любом прогрессе: прозрачности нет, ни при рисовании, ни при стирании',
      (tester) async {
        const color = Color(0xFF0F5E6E);
        for (final p in [0.2, 0.6, 1.0]) {
          await pumpPainter(tester, MoneyLoaderFrame(1, p));
          expect(
            box(tester),
            paints..path(color: color),
            reason: 'прогресс $p',
          );
        }
        // холст растянут на размер, контур нарисован; толщина проверяется в группе «линия» (Paint хранит float32)
        await pumpPainter(tester, const MoneyLoaderFrame(1, 1), side: 48);
        expect(
          box(tester),
          paints
            ..save()
            ..scale()
            ..path()
            ..restore(),
        );
      },
    );

    test('знаки целиком лежат в квадрате 24 × 24 вместе с половиной толщины каждой линии', () {
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        final canvas = Rec();
        MoneyLoaderPainter(
          frame: () => MoneyLoaderFrame(g, 1),
          color: const Color(0xFF0F5E6E),
        ).paint(canvas, const Size.square(24));
        for (var k = 0; k < canvas.paths.length; k++) {
          final path = canvas.paths[k];
          final half =
              canvas.paints[k].strokeWidth / 2; // у каждой линии своя толщина
          for (final m in path.computeMetrics()) {
            for (var d = 0.0; d <= m.length; d += 0.25) {
              final p = m.getTangentForOffset(d)!.position;
              expect(
                p.dx,
                inInclusiveRange(half - 1e-6, 24 - half + 1e-6),
                reason: 'знак $g, x=${p.dx}',
              );
              expect(
                p.dy,
                inInclusiveRange(half - 1e-6, 24 - half + 1e-6),
                reason: 'знак $g, y=${p.dy}',
              );
            }
          }
        }
      }
    });

    test('стирание идёт с конца: начало первого контура остаётся до последнего, последний контур исчезает первым', () {
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        Rec at(double p) {
          final canvas = Rec();
          MoneyLoaderPainter(
            frame: () => MoneyLoaderFrame(g, p),
            color: const Color(0xFF0F5E6E),
          ).paint(canvas, const Size.square(24));
          return canvas;
        }

        final full = at(1);
        final start = full.paths.first
            .computeMetrics()
            .first
            .getTangentForOffset(0)!
            .position;
        final n = full.paths.length;
        final total = moneyLoaderGlyphLength(g, side: 24);
        final lastLength = moneyLoaderContourLengths(g, side: 24).last;
        // стёрто полконтура с конца: последний контур ещё есть, но короче; стёрт целиком контур: его нет
        expect(at(1 - lastLength / 2 / total).paths, hasLength(n));
        expect(at(1 - (lastLength + 0.5) / total).paths, hasLength(n - 1));
        for (final p in [0.9, 0.5, 0.2, 0.05]) {
          final partial = at(p);
          final first = partial.paths.first
              .computeMetrics()
              .first
              .getTangentForOffset(0)!
              .position;
          expect(
            (first - start).distance,
            lessThan(1e-6),
            reason: 'знак $g, прогресс $p: начало на месте',
          );
        }
      }
    });
  });

  group('линия: толщина как доля размера, круглые концы и стыки, никаких «точек»', () {
    Rec record(MoneyLoaderFrame frame, double side) {
      final canvas = Rec();
      MoneyLoaderPainter(
        frame: () => frame,
        color: const Color(0xFF0F5E6E),
      ).paint(canvas, Size.square(side));
      return canvas;
    }

    const sizes = [
      20.0,
      27.99,
      28.0,
      32.0,
      36.0,
      160.0,
    ]; // размеры из приложения, порог букв «AI» и крупный предпросмотр

    // толщины по контурам (единицы квадрата) на размере от порога букв и на мелком размере; записаны отдельно от кода
    const widthsLarge = [
      [2.5, 2.5],
      [2.5, 3.2, 3.2, 3.2],
      [2.5, 1.5, 1.5, 1.5],
      [2.5, 2.5, 2.5],
      [2.5, 1.8],
    ];
    const widthsSmall = [
      [2.5, 2.5],
      [2.5, 3.2, 3.2, 3.2],
      [2.5, 2.0, 2.0, 2.0],
      [2.5, 2.5, 2.5],
      [2.5, 1.8],
    ];

    test('толщина по контурам: основная 2,5, столбики 3,2, буквы «AI» 1,5 (от 28 pt) и 2,0 (ниже), галочка 1,8; доля размера одна на всех размерах', () {
      expect(moneyLoaderStrokeUnits, 2.5);
      for (final side in sizes) {
        final expected = side >= 28 ? widthsLarge : widthsSmall;
        for (var g = 0; g < moneyLoaderGlyphCount; g++) {
          final c = record(MoneyLoaderFrame(g, 1), side);
          expect(
            c.factor,
            closeTo(side / 24, 1e-12),
            reason: 'холст растянут на размер $side',
          );
          expect(c.paints, hasLength(expected[g].length), reason: 'знак $g');
          for (var i = 0; i < c.paints.length; i++) {
            expect(
              c.paints[i].strokeWidth,
              closeTo(expected[g][i], 1e-6),
              reason: 'знак $g, контур $i, $side pt',
            ); // Paint хранит float32
            expect(
              c.paints[i].strokeWidth * c.factor! / side,
              closeTo(expected[g][i] / 24, 1e-6),
              reason: 'доля размера: знак $g, контур $i, $side pt',
            );
          }
        }
      }
    });

    test(
      'толщина букв «AI» меняется ровно на пороге 28 pt: 27,99 — 2,0, 28 — 1,5',
      () {
        for (final (side, width) in [
          (27.99, 2.0),
          (28.0, 1.5),
          (20.0, 2.0),
          (36.0, 1.5),
        ]) {
          final c = record(const MoneyLoaderFrame(2, 1), side);
          expect(
            c.paints[0].strokeWidth,
            closeTo(2.5, 1e-6),
            reason: 'квадрат $side pt',
          );
          for (var i = 1; i < 4; i++) {
            expect(
              c.paints[i].strokeWidth,
              closeTo(width, 1e-6),
              reason: 'буква $i, $side pt',
            );
          }
        }
      },
    );

    test('на размерах из приложения линии в пикселях: ₽ 2,08 / 3,33 / 3,75 px, столбик 2,67 / 4,27 / 4,8 px (20, 32, 36 pt)', () {
      for (final (side, line, bar) in [
        (20.0, 2.0833, 2.6667),
        (32.0, 3.3333, 4.2667),
        (36.0, 3.75, 4.8),
      ]) {
        final r = record(const MoneyLoaderFrame(0, 1), side);
        expect(
          r.paints.first.strokeWidth * r.factor!,
          closeTo(line, 1e-3),
          reason: '₽ $side pt',
        );
        final b = record(const MoneyLoaderFrame(1, 1), side);
        expect(
          b.paints[1].strokeWidth * b.factor!,
          closeTo(bar, 1e-3),
          reason: 'столбик $side pt',
        );
      }
    });

    test('толщина на 10% меньше прежних 2,8 (между 0,88 и 0,92 от неё) и тоньше предела слипания (3 единицы)', () {
      expect(moneyLoaderStrokeUnits / 2.8, inInclusiveRange(0.88, 0.92));
      expect(moneyLoaderStrokeUnits, lessThan(3.0));
    });

    test('линии не слипаются: расстояния между осями минус сумма половин толщин дают зазор не меньше 0,7 px на размере, где они видны', () {
      // (название, расстояние между осями по холсту, сумма половин толщин, размер)
      for (final (name, spacing, halves, size) in [
        ('₽: перекладина и чаша', 3.5, 2.5, 20.0),
        ('столбики между собой', 4.6, 3.2, 20.0),
        ('столбик и ось', 4.25, 2.85, 20.0),
        ('квадрат и «A» (толстые буквы)', 3.24, 2.25, 20.0),
        ('квадрат и «I» (толстые буквы)', 3.24, 2.25, 20.0),
        ('«A» и «I» (толстые буквы)', 4.08, 2.0, 20.0),
        ('квадрат и «A» (тонкие буквы)', 3.24, 2.0, 28.0),
        ('щит и галочка', 3.26, 2.15, 20.0),
      ]) {
        final gapUnits = spacing - halves;
        expect(gapUnits, greaterThanOrEqualTo(0.5), reason: name);
        expect(
          gapUnits * size / 24,
          greaterThanOrEqualTo(0.7),
          reason: '$name на $size pt',
        );
      }
      // при толщине 3,0 зазор ₽ упал бы до 0,5 единицы: это и есть предел слипания
      expect(3.5 - 3.0, closeTo(0.5, 1e-12));
      expect(3.5 - moneyLoaderStrokeUnits, closeTo(1.0, 1e-12));
    });

    test('расстояния между контурами каждого знака измерены по холсту и записаны литералами: стыки (0) и зазоры (не меньше суммы половин толщин и 0,5)', () {
      // пары контуров (i, j): минимальное расстояние между их осями; 0 — намеренный стык (перекладина на ногах «A», кольца на
      // корпусе календаря, перекладина ₽ на ножке)
      const expected = <int, Map<(int, int), double>>{
        0: {(0, 1): 0},
        // диаграмма: 0 оси «L», 1–3 столбики слева направо
        1: {
          (0, 1): 4.25,
          (0, 2): 4.25,
          (0, 3): 4.25,
          (1, 2): 4.6,
          (1, 3): 9.2,
          (2, 3): 4.6,
        },
        // «AI»: 0 квадрат, 1 «A» ногами, 2 перекладина (концы на ногах), 3 «I»
        2: {
          (0, 1): 3.24,
          (0, 2): 4.12,
          (0, 3): 3.24,
          (1, 2): 0,
          (1, 3): 3.2,
          (2, 3): 4.08,
        },
        3: {(0, 1): 0, (0, 2): 0, (1, 2): 8.0},
        // щит и галочка
        4: {(0, 1): 3.26},
      };
      for (final side in [20.0, 48.0]) {
        final widths = side >= 28 ? widthsLarge : widthsSmall;
        for (var g = 0; g < moneyLoaderGlyphCount; g++) {
          final canvas = record(MoneyLoaderFrame(g, 1), side);
          final points = [
            for (final path in canvas.paths)
              [
                for (final m in path.computeMetrics())
                  for (var d = 0.0; d <= m.length; d += 0.05)
                    m.getTangentForOffset(d)!.position,
              ],
          ];
          for (final entry in expected[g]!.entries) {
            final (i, j) = entry.key;
            var min = double.infinity;
            for (final a in points[i]) {
              for (final b in points[j]) {
                final dist = (a - b).distance;
                if (dist < min) min = dist;
              }
            }
            if (entry.value == 0) {
              expect(
                min,
                lessThan(0.15),
                reason: 'знак $g: контуры $i и $j стыкуются',
              );
            } else {
              expect(
                min,
                closeTo(entry.value, 0.06),
                reason: 'знак $g: контуры $i и $j',
              );
              // предел слипания: сумма половин толщин двух линий и 0,5 зазора
              expect(
                min,
                greaterThanOrEqualTo((widths[g][i] + widths[g][j]) / 2 + 0.5),
                reason: 'знак $g: зазор между контурами $i и $j на $side pt',
              );
            }
          }
        }
      }
    });

    test(
      'концы и стыки круглые, линия — обводка, у каждого контура каждого знака',
      () {
        for (var g = 0; g < moneyLoaderGlyphCount; g++) {
          for (final side in sizes) {
            final c = record(MoneyLoaderFrame(g, 1), side);
            expect(c.paints, hasLength(moneyLoaderContourCountsAt(side)[g]));
            for (final paint in c.paints) {
              expect(
                paint.strokeCap,
                StrokeCap.round,
                reason: 'знак $g, $side pt',
              );
              expect(
                paint.strokeJoin,
                StrokeJoin.round,
                reason: 'знак $g, $side pt',
              );
              expect(paint.style, PaintingStyle.stroke);
            }
          }
        }
      },
    );

    test('начало и конец ключевых контуров записаны литералами (оси и столбики, квадрат и буквы «AI», щит и галочка)', () {
      // (знак, контур, начало, конец) в единицах квадрата
      const expected = [
        (
          1,
          1,
          Offset(8.75, 15.25),
          Offset(8.75, 12.05),
        ), // первый столбик: снизу вверх
        (
          1,
          2,
          Offset(13.35, 15.25),
          Offset(13.35, 5.65),
        ), // второй, самый высокий
        (1, 3, Offset(17.95, 15.25), Offset(17.95, 8.05)), // третий
        (
          1,
          0,
          Offset(4.5, 4.5),
          Offset(19.5, 19.5),
        ), // оси: сверху вниз, затем слева направо
        (
          2,
          1,
          Offset(7.5, 15.5),
          Offset(13.3, 15.5),
        ), // «A»: от левой ноги до правой через вершину (10,4; 8,5)
        (
          2,
          2,
          Offset(8.37, 13.4),
          Offset(12.43, 13.4),
        ), // перекладина «A» на 70% высоты
        (2, 3, Offset(16.5, 8.5), Offset(16.5, 15.5)), // «I»
        (4, 1, Offset(8.77, 12.29), Offset(15.42, 9.725)), // галочка
      ];
      for (final (g, i, from, to) in expected) {
        final canvas = record(MoneyLoaderFrame(g, 1), 48);
        final first = canvas.paths[i].computeMetrics().first;
        final last = canvas.paths[i].computeMetrics().last;
        final start = first.getTangentForOffset(0)!.position;
        final end = last.getTangentForOffset(last.length)!.position;
        expect(
          (start - from).distance,
          lessThan(0.02),
          reason: 'начало: знак $g, контур $i',
        );
        expect(
          (end - to).distance,
          lessThan(0.02),
          reason: 'конец: знак $g, контур $i',
        );
      }
    });

    test('диаграмма: оси «L» 17,5 × 17,5, три столбика шириной 3,2 внутри угла, видимая высота 6,4 / 12,8 / 10,4 (первый самый низкий, второй самый высокий, третий чуть ниже), зазоры 1,4', () {
      final canvas = record(const MoneyLoaderFrame(1, 1), 48);
      final axes = canvas.paths[0].computeMetrics().first;
      final axisX = axes
          .getTangentForOffset(0)!
          .position
          .dx; // вертикальная ось
      final axisY = axes
          .getTangentForOffset(axes.length)!
          .position
          .dy; // горизонтальная ось
      const bar = 3.2;
      final visible = <double>[];
      final bottoms = <double>[];
      final xs = <double>[];
      for (var i = 1; i <= 3; i++) {
        final m = canvas.paths[i].computeMetrics().first;
        final a = m.getTangentForOffset(0)!.position;
        final b = m.getTangentForOffset(m.length)!.position;
        expect(a.dx, closeTo(b.dx, 1e-6), reason: 'столбик $i вертикален');
        xs.add(a.dx);
        bottoms.add(a.dy + bar / 2); // видимый низ: низ оси плюс круглый конец
        visible.add((a.dy - b.dy) + bar);
      }
      expect(visible[0], closeTo(6.4, 0.02));
      expect(visible[1], closeTo(12.8, 0.02));
      expect(visible[2], closeTo(10.4, 0.02));
      expect(visible[0], lessThan(visible[2]));
      expect(visible[2], lessThan(visible[1]));
      for (final b in bottoms) {
        expect(b, closeTo(16.85, 1e-6), reason: 'общий видимый низ столбиков');
      }
      // зазоры между краями линий: до вертикальной оси, между столбиками, до горизонтальной оси
      expect(
        xs[0] - bar / 2 - (axisX + 1.25),
        closeTo(1.4, 1e-6),
        reason: 'до вертикальной оси',
      );
      expect(
        xs[1] - xs[0] - bar,
        closeTo(1.4, 1e-6),
        reason: 'между первым и вторым',
      );
      expect(
        xs[2] - xs[1] - bar,
        closeTo(1.4, 1e-6),
        reason: 'между вторым и третьим',
      );
      expect(
        (axisY - 1.25) - bottoms[0],
        closeTo(1.4, 1e-6),
        reason: 'до горизонтальной оси',
      );
      // самый высокий столбик не выше верха вертикальной оси
      final tallestTop =
          canvas.paths[2]
              .computeMetrics()
              .first
              .getTangentForOffset(
                canvas.paths[2].computeMetrics().first.length,
              )!
              .position
              .dy -
          bar / 2;
      expect(
        tallestTop,
        greaterThanOrEqualTo(axes.getTangentForOffset(0)!.position.dy - 1.25),
      );
    });

    test('«AI» в квадрате: квадрат 18 × 18 со скруглением 4,5, буквы высотой 8,5–9 по центру, зазор до квадрата не меньше предела слипания', () {
      for (final side in [20.0, 48.0]) {
        final canvas = record(MoneyLoaderFrame(2, 1), side);
        double x0 = double.infinity, y0 = double.infinity;
        double x1 = -double.infinity, y1 = -double.infinity;
        for (var i = 1; i < 4; i++) {
          final half = canvas.paints[i].strokeWidth / 2;
          for (final m in canvas.paths[i].computeMetrics()) {
            for (var d = 0.0; d <= m.length; d += 0.05) {
              final p = m.getTangentForOffset(d)!.position;
              if (p.dx - half < x0) x0 = p.dx - half;
              if (p.dy - half < y0) y0 = p.dy - half;
              if (p.dx + half > x1) x1 = p.dx + half;
              if (p.dy + half > y1) y1 = p.dy + half;
            }
          }
        }
        final letterHeight = y1 - y0;
        expect(
          letterHeight,
          inInclusiveRange(8.4, 9.1),
          reason: 'высота букв, $side pt',
        );
        expect(
          (x0 + x1) / 2,
          closeTo(12, 0.1),
          reason: 'буквы по центру, $side pt',
        );
        expect(
          (y0 + y1) / 2,
          closeTo(12, 0.1),
          reason: 'буквы по центру, $side pt',
        );
        // зазор между краем букв и внутренним краем квадрата (4,25 + 1,25 = 5,5 с каждой стороны)
        expect(x0 - 5.5, greaterThanOrEqualTo(0.5), reason: 'слева, $side pt');
        expect(
          18.5 - x1,
          greaterThanOrEqualTo(0.5),
          reason: 'справа, $side pt',
        );
        expect(y0 - 5.5, greaterThanOrEqualTo(0.5), reason: 'сверху, $side pt');
        expect(18.5 - y1, greaterThanOrEqualTo(0.5), reason: 'снизу, $side pt');
      }
    });

    test('габариты знаков по холсту (с линией, единицы квадрата) записаны литералами: 16–19,5 по большей стороне и по центру', () {
      // ширина × высота видимой части с половиной толщины каждой линии
      const expected = [
        (15.75, 18.5), // ₽
        (17.5, 17.5), // диаграмма
        (18.0, 18.0), // «AI» в квадрате
        (19.5, 19.5), // календарь
        (15.8, 18.27), // щит
      ];
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        final canvas = record(MoneyLoaderFrame(g, 1), 48);
        var x0 = double.infinity, y0 = double.infinity;
        var x1 = -double.infinity, y1 = -double.infinity;
        for (var i = 0; i < canvas.paths.length; i++) {
          final half = canvas.paints[i].strokeWidth / 2;
          for (final m in canvas.paths[i].computeMetrics()) {
            for (var d = 0.0; d <= m.length; d += 0.05) {
              final p = m.getTangentForOffset(d)!.position;
              if (p.dx - half < x0) x0 = p.dx - half;
              if (p.dy - half < y0) y0 = p.dy - half;
              if (p.dx + half > x1) x1 = p.dx + half;
              if (p.dy + half > y1) y1 = p.dy + half;
            }
          }
        }
        expect(
          x1 - x0,
          closeTo(expected[g].$1, 0.15),
          reason: 'ширина знака $g',
        );
        expect(
          y1 - y0,
          closeTo(expected[g].$2, 0.15),
          reason: 'высота знака $g',
        );
        expect(
          (x0 + x1) / 2,
          closeTo(12, 0.5),
          reason: 'знак $g по центру по ширине',
        );
        expect(
          (y0 + y1) / 2,
          closeTo(12, 0.5),
          reason: 'знак $g по центру по высоте',
        );
        expect(x0, greaterThanOrEqualTo(0));
        expect(y0, greaterThanOrEqualTo(0));
        expect(x1, lessThanOrEqualTo(24));
        expect(y1, lessThanOrEqualTo(24));
        final big = (x1 - x0) > (y1 - y0) ? x1 - x0 : y1 - y0;
        expect(
          big,
          inInclusiveRange(16, 19.5),
          reason: 'знак $g: большая сторона',
        );
      }
    });

    test('порядок рисования и стирания: оси раньше столбиков, столбики слева направо, квадрат раньше букв, щит раньше галочки; последняя часть стирается первой', () {
      // длины контуров по порядку на крупном размере; прогресс по длине делит знак на части в этом порядке
      for (final (g, counts) in [
        (1, [1, 2, 3, 4]), // оси, затем по контуру на каждый столбик
        (2, [1, 2, 3, 4]), // квадрат, «A», перекладина, «I»
        (4, [1, 2]), // щит, галочка
      ]) {
        final lengths = moneyLoaderContourLengths(g);
        final total = moneyLoaderGlyphLength(g);
        var done = 0.0;
        for (var k = 0; k < lengths.length; k++) {
          // только что дорисованы контуры 0…k: их ровно k + 1; середина следующего ещё не начата
          done += lengths[k];
          final c = record(MoneyLoaderFrame(g, done / total), 160);
          expect(
            c.paths,
            hasLength(counts[k]),
            reason: 'знак $g: после контура $k',
          );
          if (k + 1 < lengths.length) {
            final mid = record(
              MoneyLoaderFrame(g, (done + lengths[k + 1] / 2) / total),
              160,
            );
            expect(
              mid.paths,
              hasLength(counts[k] + 1),
              reason: 'знак $g: идёт контур ${k + 1}',
            );
          }
        }
        // стирание: прогресс уменьшается — последний контур исчезает первым
        final lastLength = lengths.last;
        expect(
          record(
            MoneyLoaderFrame(g, (total - lastLength - 0.2) / total),
            160,
          ).paths,
          hasLength(lengths.length - 1),
          reason: 'знак $g: последний контур стёрт',
        );
        expect(
          record(
            MoneyLoaderFrame(g, (total - lastLength / 2) / total),
            160,
          ).paths,
          hasLength(lengths.length),
          reason: 'знак $g: последний стирается',
        );
      }
    });

    test('прогресс 0 не рисует вообще ничего: ни контура, ни «точки» от круглого конца, ни сохранения холста', () {
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        expect(
          record(MoneyLoaderFrame(g, 0), 48).calls,
          isEmpty,
          reason: 'знак $g',
        );
      }
    });

    test('почти нулевой штрих (короче 0,001 единицы) тоже ничего не рисует: круглый конец оставил бы точку', () {
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        final total = moneyLoaderGlyphLength(g);
        for (final p in [
          1e-12,
          1e-9,
          1e-6,
          moneyLoaderMinStroke / total * 0.5,
        ]) {
          expect(
            record(MoneyLoaderFrame(g, p), 48).calls,
            isEmpty,
            reason: 'знак $g, прогресс $p',
          );
        }
        // а чуть длиннее порога штрих уже виден: один контур
        expect(
          record(
            MoneyLoaderFrame(g, moneyLoaderMinStroke / total * 2),
            36,
          ).paths,
          hasLength(1),
        );
      }
    });

    test('порог штриха 0,001 единицы записан отдельно от кода: короче не рисуется, от 0,005 и длиннее — рисуется', () {
      expect(moneyLoaderMinStroke, 0.001);
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        final total = moneyLoaderGlyphLength(g);
        expect(
          record(MoneyLoaderFrame(g, 0.0005 / total), 48).calls,
          isEmpty,
          reason: 'знак $g: 0,0005 единицы',
        );
        for (final length in [0.005, 0.01, 0.1, 1.0]) {
          expect(
            record(MoneyLoaderFrame(g, length / total), 48).paths,
            hasLength(1),
            reason: 'знак $g: $length единицы',
          );
        }
      }
    });

    test('на стыке контуров нового контура нет, пока предыдущий не дорисован: без нулевой «точки» в его начале', () {
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        final lengths = moneyLoaderContourLengths(g);
        final total = moneyLoaderGlyphLength(g);
        var done = 0.0;
        for (var i = 0; i < lengths.length - 1; i++) {
          done += lengths[i];
          final exactly = record(MoneyLoaderFrame(g, done / total), 48);
          expect(
            exactly.paths,
            hasLength(i + 1),
            reason: 'знак $g: ровно конец контура $i',
          );
          final dust = record(
            MoneyLoaderFrame(g, (done + moneyLoaderMinStroke * 0.5) / total),
            48,
          );
          expect(
            dust.paths,
            hasLength(i + 1),
            reason: 'знак $g: крошка нового контура не рисуется',
          );
          final next = record(MoneyLoaderFrame(g, (done + 0.5) / total), 48);
          expect(
            next.paths,
            hasLength(i + 2),
            reason: 'знак $g: следующий контур начался',
          );
        }
      }
    });

    test('ни один рисуемый контур не короче порога при любом прогрессе', () {
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        for (var p = 0.0; p <= 1.0; p += 0.0137) {
          final c = record(MoneyLoaderFrame(g, p), 48);
          for (final path in c.paths) {
            final len = path.computeMetrics().fold<double>(
              0,
              (a, m) => a + m.length,
            );
            expect(
              len,
              greaterThanOrEqualTo(moneyLoaderMinStroke),
              reason: 'знак $g, прогресс $p',
            );
          }
        }
      }
    });
  });

  group('режимы и тикер', () {
    /// Кадр, который сейчас рисует индикатор.
    MoneyLoaderFrame shown(WidgetTester tester) {
      final paint = tester.widget<CustomPaint>(
        find
            .descendant(
              of: find.byType(MoneyLoader),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      return (paint.painter! as MoneyLoaderPainter).frame();
    }

    testWidgets(
      'кадр идёт по времени цикла 10 с (по 2 с на знак) и повторяется, а не останавливается в конце',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(const MoneyLoader()));
        await tester.pump(); // первый кадр: тикер стартует с нуля
        await tester.pump(const Duration(milliseconds: 2300));
        expect(
          shown(tester).glyph,
          1,
          reason: 'через 2,3 с после старта виден второй знак (диаграмма)',
        );
        expect(
          shown(tester),
          moneyLoaderFrameAt(const Duration(milliseconds: 2300)),
        );
        await tester.pump(
          const Duration(milliseconds: 9000),
        ); // 11300 мс: второй круг, 1300 мс
        expect(
          tester.binding.transientCallbackCount,
          greaterThan(0),
          reason: 'цикл повторяется, тикер не останавливается',
        );
        expect(
          shown(tester),
          moneyLoaderFrameAt(const Duration(milliseconds: 1300)),
        );
      },
    );

    testWidgets(
      'статичный режим рисует ₽ целиком (кадр 0, 1), в том числе при «Уменьшить движение»',
      (tester) async {
        await tester.pumpWidget(host(const MoneyLoader()));
        expect(shown(tester), const MoneyLoaderFrame(0, 1));
        animationsOn();
        await tester.pumpWidget(
          host(const MoneyLoader(), disableAnimations: true),
        );
        expect(shown(tester), const MoneyLoaderFrame(0, 1));
      },
    );

    testWidgets(
      'перерисовка привязана к тикам: слушатель рисовальщика получает сигнал на каждом кадре цикла',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(const MoneyLoader()));
        final painter = tester
            .widget<CustomPaint>(
              find
                  .descendant(
                    of: find.byType(MoneyLoader),
                    matching: find.byType(CustomPaint),
                  )
                  .first,
            )
            .painter!;
        var signals = 0;
        painter.addListener(() => signals++);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        expect(signals, greaterThanOrEqualTo(2));
        // без анимации (статичный ₽) рисунок не перерисовывается: слушать нечего
        await tester.pumpWidget(
          host(const MoneyLoader(), disableAnimations: true),
        );
        final still = tester
            .widget<CustomPaint>(
              find
                  .descendant(
                    of: find.byType(MoneyLoader),
                    matching: find.byType(CustomPaint),
                  )
                  .first,
            )
            .painter!;
        var stillSignals = 0;
        still.addListener(() => stillSignals++);
        await tester.pump(const Duration(milliseconds: 300));
        expect(stillSignals, 0);
      },
    );

    testWidgets('рисунок в RepaintBoundary, контроллер один', (tester) async {
      animationsOn();
      await tester.pumpWidget(host(const MoneyLoader()));
      expect(
        find.descendant(
          of: find.byType(MoneyLoader),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.binding.transientCallbackCount,
        1,
        reason: 'один тикер на виджет',
      );
    });

    testWidgets('настройка включена: идёт тикер, кадры запрашиваются', (
      tester,
    ) async {
      animationsOn();
      await tester.pumpWidget(host(const MoneyLoader()));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      // знак виден и меняется со временем
      await tester.pump(const Duration(milliseconds: 1000));
      expect(paintBox(tester), paints..path());
    });

    testWidgets(
      'настройка выключена (по умолчанию в тестах): ни одного тикера, pumpAndSettle завершается, виден статичный ₽',
      (tester) async {
        expect(
          moneyLoaderAnimationsEnabled,
          isFalse,
          reason: 'flutter_test_config.dart выключает анимацию во всех тестах',
        );
        await tester.pumpWidget(host(const MoneyLoader()));
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpAndSettle();
        expect(
          paintBox(tester),
          paintsExactlyCountTimes(#drawPath, moneyLoaderContourCounts[0]),
        );
      },
    );

    testWidgets(
      '«Уменьшить движение»: анимация включена, но тикеров нет, статичный ₽, pumpAndSettle завершается',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(
          host(const MoneyLoader(), disableAnimations: true),
        );
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpAndSettle();
        expect(
          paintBox(tester),
          paintsExactlyCountTimes(#drawPath, moneyLoaderContourCounts[0]),
        );
        await tester.pump(const Duration(seconds: 3));
        expect(
          paintBox(tester),
          paintsExactlyCountTimes(#drawPath, moneyLoaderContourCounts[0]),
          reason: 'за 3 с ничего не сменилось',
        );
      },
    );

    testWidgets(
      'режим меняется на ходу: движение вернули — тикер появился, убрали — исчез и контроллер освобождён',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(
          host(const MoneyLoader(), disableAnimations: true),
        );
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpWidget(host(const MoneyLoader()));
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.binding.transientCallbackCount, greaterThan(0));
        await tester.pumpWidget(
          host(const MoneyLoader(), disableAnimations: true),
        );
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'движение выключили и снова включили на ходу (идёт, статика, снова идёт): второй тикер создаётся без ошибки, цикл с ₽',
      (tester) async {
        animationsOn();
        for (var round = 0; round < 3; round++) {
          await tester.pumpWidget(host(const MoneyLoader()));
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.binding.transientCallbackCount, greaterThan(0));
          await tester.pumpWidget(
            host(const MoneyLoader(), disableAnimations: true),
          );
          await tester.pump();
          expect(tester.binding.transientCallbackCount, 0);
        }
        await tester.pumpWidget(host(const MoneyLoader()));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        expect(tester.binding.transientCallbackCount, greaterThan(0));
      },
    );

    testWidgets(
      'экран не виден (TickerMode выключен): тикер молчит, включили — пошёл',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(const MoneyLoader(), tickers: false));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpWidget(host(const MoneyLoader()));
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.binding.transientCallbackCount, greaterThan(0));
      },
    );

    testWidgets(
      'виджет удалён: тикера не остаётся (утечка уронила бы тест при закрытии)',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(const MoneyLoader()));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(tester.binding.transientCallbackCount, 0);
      },
    );

    testWidgets(
      'контроль: с включённой анимацией pumpAndSettle на индикаторе не завершается (потому её и выключают в тестах)',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(const MoneyLoader()));
        Object? error;
        try {
          await tester.pumpAndSettle(
            const Duration(milliseconds: 100),
            EnginePhase.sendSemanticsUpdate,
            const Duration(seconds: 2),
          );
        } on FlutterError catch (e) {
          error = e;
        }
        expect(
          error,
          isNotNull,
          reason: 'pumpAndSettle должен был выйти по таймауту',
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('цикл каждого экземпляра начинается с ₽', () {
    /// Кадр, который сейчас рисует индикатор.
    MoneyLoaderFrame shownFrame(WidgetTester tester) {
      final paint = tester.widget<CustomPaint>(
        find
            .descendant(
              of: find.byType(MoneyLoader),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      return (paint.painter! as MoneyLoaderPainter).frame();
    }

    const start = MoneyLoaderFrame(0, 0); // ₽, штрих ещё не начат

    testWidgets(
      'первый кадр — ₽, как бы поздно ни появился индикатор: часы приложения не влияют',
      (tester) async {
        animationsOn();
        // приложение «работает» уже 7 с, потом на экран выходит индикатор
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpWidget(host(const MoneyLoader()));
        expect(shownFrame(tester), start);
        await tester.pump();
        expect(shownFrame(tester), start);
        await tester.pump(const Duration(milliseconds: 2300));
        expect(
          shownFrame(tester),
          moneyLoaderFrameAt(const Duration(milliseconds: 2300)),
        );
        expect(shownFrame(tester).glyph, 1);
      },
    );

    testWidgets(
      'долгий первый кадр (отсчёт тикера ушёл вперёд на 5 с) цикл не сдвигает: после первого тика снова ₽ с нуля',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(const MoneyLoader()));
        await tester.pump(
          const Duration(seconds: 5),
        ); // первый тик приходит с опозданием
        expect(
          shownFrame(tester),
          start,
          reason: 'без этого индикатор начинался бы с третьего знака',
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          shownFrame(tester),
          moneyLoaderFrameAt(const Duration(milliseconds: 100)),
        );
        expect(shownFrame(tester).glyph, 0);
      },
    );

    testWidgets(
      'перестроение родителя много раз цикл не сбрасывает и не сдвигает: время идёт от появления',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(const MoneyLoader()));
        expect(shownFrame(tester), start);
        await tester.pump();
        var elapsed = 0;
        for (var i = 0; i < 6; i++) {
          // каждый раз другой родитель (масштаб текста), тот же индикатор в том же месте дерева
          await tester.pumpWidget(
            host(const MoneyLoader(), scale: 1.0 + i * 0.1),
          );
          await tester.pump(const Duration(milliseconds: 700));
          elapsed += 700;
          expect(
            shownFrame(tester),
            moneyLoaderFrameAt(Duration(milliseconds: elapsed)),
            reason: 'после $elapsed мс и $i перестроений',
          );
        }
      },
    );

    testWidgets(
      'при повторном появлении (удалили и показали снова) снова с ₽ с нуля',
      (tester) async {
        animationsOn();
        for (var round = 0; round < 3; round++) {
          await tester.pumpWidget(host(const MoneyLoader()));
          expect(shownFrame(tester), start, reason: 'появление $round');
          await tester.pump();
          await tester.pump(
            const Duration(milliseconds: 4300),
          ); // успел показать третий знак
          expect(shownFrame(tester).glyph, 2);
          await tester.pumpWidget(const SizedBox()); // убрали
          await tester.pump(const Duration(seconds: 3));
        }
      },
    );

    testWidgets(
      'создан под выключенным тикером (скрытая вкладка), включён спустя 5 с: цикл с ₽ с нуля, а не со сдвигом',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(const MoneyLoader(), tickers: false));
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpWidget(host(const MoneyLoader()));
        await tester.pump();
        expect(
          shownFrame(tester),
          start,
          reason: 'часы тикера за 5 с в глушении не должны попасть в цикл',
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          shownFrame(tester),
          moneyLoaderFrameAt(const Duration(milliseconds: 300)),
        );
      },
    );

    testWidgets('глушение посреди цикла и возврат: цикл снова с ₽', (
      tester,
    ) async {
      animationsOn();
      await tester.pumpWidget(host(const MoneyLoader()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 3000)); // второй знак
      expect(shownFrame(tester).glyph, 1);
      await tester.pumpWidget(host(const MoneyLoader(), tickers: false));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(host(const MoneyLoader()));
      await tester.pump();
      expect(shownFrame(tester), start);
    });
  });

  group('размеры по местам: константы и предел при крупном шрифте', () {
    double sideAt(WidgetTester tester) => tester
        .getSize(
          find
              .descendant(
                of: find.byType(MoneyLoader),
                matching: find.byType(CustomPaint),
              )
              .first,
        )
        .width;

    test('константы записаны отдельно от кода: место → размер и предел', () {
      expect((moneyLoaderSizeScreen, moneyLoaderMaxScreen), (72.0, 96.0));
      expect((moneyLoaderSizeInButton, moneyLoaderMaxInButton), (28.0, 40.0));
      expect((moneyLoaderSizeSlot, moneyLoaderMaxSlot), (40.0, 52.0));
      expect((moneyLoaderSizePull, moneyLoaderMaxPull), (32.0, 40.0));
      // место кнопки крупнее значка в кнопке, заставка крупнее всех
      expect(moneyLoaderSizeSlot, greaterThan(moneyLoaderSizeInButton));
      expect(moneyLoaderSizeScreen, greaterThan(moneyLoaderSizeSlot));
      expect(
        moneyLoaderSizeInButton,
        greaterThan(20.0),
      ); // прежний размер в кнопке
    });

    test('именованные конструкторы дают размеры своих мест', () {
      expect(const MoneyLoader.screen().size, 72);
      expect(const MoneyLoader.screen().maxSize, 96);
      expect(const MoneyLoader.inButton().size, 28);
      expect(const MoneyLoader.inButton().maxSize, 40);
      expect(const MoneyLoader.slot().size, 40);
      expect(const MoneyLoader.slot().maxSize, 52);
      expect(const MoneyLoader.pull().size, 32);
      expect(const MoneyLoader.pull().maxSize, 40);
    });

    for (final (name, ctor, base, cap)
        in <(String, MoneyLoader, double, double)>[
          ('screen', const MoneyLoader.screen(), 72.0, 96.0),
          ('inButton', const MoneyLoader.inButton(), 28.0, 40.0),
          ('slot', const MoneyLoader.slot(), 40.0, 52.0),
          ('pull', const MoneyLoader.pull(), 32.0, 40.0),
        ]) {
      testWidgets(
        '$name: обычный шрифт $base, растёт с текстом, дальше $cap не растёт (масштаб 2,0 и максимум 3,12)',
        (tester) async {
          await tester.pumpWidget(host(ctor));
          expect(sideAt(tester), base);
          await tester.pumpWidget(host(ctor, scale: 1.25));
          expect(
            sideAt(tester),
            closeTo(base * 1.25 > cap ? cap : base * 1.25, 1e-9),
          );
          await tester.pumpWidget(host(ctor, scale: 2.0));
          expect(sideAt(tester), cap);
          await tester.pumpWidget(host(ctor, scale: 3.1176));
          expect(sideAt(tester), cap);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'без предела (обычный конструктор) размер растёт до масштаба 2,0, как раньше',
      (tester) async {
        await tester.pumpWidget(
          host(const MoneyLoader(size: 28), scale: 3.1176),
        );
        expect(sideAt(tester), 56);
      },
    );
  });

  group('семантика', () {
    testWidgets('одна подпись «Загрузка», без детей, рисунок вне семантики', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(host(const MoneyLoader()));
      expect(find.bySemanticsLabel(moneyLoaderLabel), findsOneWidget);
      expect(moneyLoaderLabel, 'Загрузка');
      final node = tester.getSemantics(find.byType(MoneyLoader));
      expect(node.label, 'Загрузка');
      expect(node.childrenCount, 0);
      expect(
        find.descendant(
          of: find.byType(MoneyLoader),
          matching: find.byType(ExcludeSemantics),
        ),
        findsWidgets,
      );
      handle.dispose();
    });

    testWidgets('подпись та же и в режиме «Уменьшить движение»', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      animationsOn();
      await tester.pumpWidget(
        host(const MoneyLoader(), disableAnimations: true),
      );
      expect(find.bySemanticsLabel(moneyLoaderLabel), findsOneWidget);
      handle.dispose();
    });
  });

  group('размер и цвет', () {
    Size sizeAt(WidgetTester tester, double scale, {double base = 28}) =>
        tester.getSize(
          find
              .descendant(
                of: find.byType(MoneyLoader),
                matching: find.byType(CustomPaint),
              )
              .first,
        );

    testWidgets('размер растёт вместе с шрифтом, но не дальше масштаба 2,0', (
      tester,
    ) async {
      await tester.pumpWidget(host(const MoneyLoader()));
      expect(sizeAt(tester, 1.0).width, 28);
      await tester.pumpWidget(host(const MoneyLoader(), scale: 1.5));
      expect(sizeAt(tester, 1.5).width, 42);
      await tester.pumpWidget(host(const MoneyLoader(), scale: 2.0));
      expect(sizeAt(tester, 2.0).width, 56);
      await tester.pumpWidget(host(const MoneyLoader(), scale: 3.1176));
      expect(sizeAt(tester, 3.1176).width, 56, reason: 'огромным не растёт');
      expect(sizeAt(tester, 3.1176).width, sizeAt(tester, 3.1176).height);
    });

    testWidgets('заданный размер масштабируется так же (кнопка: 20)', (
      tester,
    ) async {
      await tester.pumpWidget(host(const MoneyLoader(size: 20)));
      expect(sizeAt(tester, 1.0).width, 20);
      await tester.pumpWidget(host(const MoneyLoader(size: 20), scale: 3.1176));
      expect(sizeAt(tester, 3.1176).width, 40);
    });

    testWidgets(
      'цвет по умолчанию — цвет индикаторов темы, свой цвет заменяет его',
      (tester) async {
        await tester.pumpWidget(host(const MoneyLoader()));
        expect(paintBox(tester), paints..path(color: AppColors.accent));
        await tester.pumpWidget(
          host(const MoneyLoader(color: Color(0xFF123456))),
        );
        expect(paintBox(tester), paints..path(color: const Color(0xFF123456)));
      },
    );

    test('контраст цвета штриха не ниже 3:1 к белой карточке и к фону страницы (графический элемент, WCAG 1.4.11)', () {
      expect(
        wcagContrast(AppColors.accent, AppColors.card),
        greaterThanOrEqualTo(3),
      );
      expect(
        wcagContrast(AppColors.accent, AppColors.background),
        greaterThanOrEqualTo(3),
      );
    });
  });
}
