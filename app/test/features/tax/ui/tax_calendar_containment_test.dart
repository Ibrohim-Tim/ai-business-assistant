import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/core/format/month_grid.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';
import '../../../support/theme_audit.dart' show setSystemBrightness;
import 'tax_calendar_screen_test.dart' show open;

// Календарь налогов: соседний месяц не выходит за карточку. Серии свайпов, броски, жест посреди сдвига, граница диапазона, жест с вертикальной
// составляющей. После каждого кадра: ни один пиксель вне внутренней области карточки (по горизонтали) не отличается от покоя; в покое ровно
// одна сетка, смещение нулевое, ни один текст сетки не лежит вне внутренней области.

const swipe = Key('cal-swipe');
const card = Key('cal-card');

// внутренние отступы DetailCard
const pad = 16.0;

/// Пиксельный контроль кадров; `--dart-define=PIXELS=false` оставляет только инварианты покоя (для разбора причины на старом коде).
const pixels = bool.fromEnvironment('PIXELS', defaultValue: true);

Finder get texts => find.descendant(
  of: find.byKey(swipe),
  matching: find.byType(material.Text),
);

Finder get grids => find.descendant(
  of: find.byKey(swipe),
  // и неотрисованная вторая сетка в покое считается: её не должно быть в дереве вовсе
  matching: find.byWidgetPredicate(
    (w) => w is KeyedSubtree && w.key is ValueKey<YearMonth>,
    skipOffstage: false,
  ),
  skipOffstage: false,
);

Rect inner(WidgetTester t) => t.getRect(find.byKey(card)).deflate(pad);

String title(WidgetTester t) =>
    t.widget<material.Text>(find.byKey(const Key('cal-month-title'))).data!;

RenderRepaintBoundary boundaryOf(WidgetTester t) {
  RenderObject? o = t.renderObject(find.byKey(card));
  while (o != null && o is! RenderRepaintBoundary) {
    o = o.parent;
  }
  return o! as RenderRepaintBoundary;
}

/// Пиксели полос слева и справа от внутренней области карточки на высоте сетки (по границам карточки и страницы: фон карточки и экрана).
Future<Uint8List> bands(WidgetTester t) async {
  final boundary = boundaryOf(t);
  final origin = boundary.localToGlobal(Offset.zero);
  final r = inner(t).shift(-origin);
  final top = (t.getTopLeft(find.byKey(swipe)).dy - origin.dy).round() + 4;
  const height = 150;
  late Uint8List data;
  late int width;
  await t.runAsync(() async {
    final image = await boundary.toImage();
    width = image.width;
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    data = bytes!.buffer.asUint8List();
    image.dispose();
  });
  final out = <int>[];
  for (var y = top; y < top + height; y++) {
    for (var x = 0; x < width; x++) {
      if (x >= r.left.floor() && x < r.right.ceil()) continue;
      final i = (y * width + x) * 4;
      out.addAll(data.sublist(i, i + 4));
    }
  }
  return Uint8List.fromList(out);
}

/// Число отличающихся пикселей полос (байты сравниваются по четвёркам RGBA).
int differ(Uint8List a, Uint8List b) {
  if (!pixels) return 0;
  if (a.length != b.length) return -1;
  var n = 0;
  for (var i = 0; i < a.length; i += 4) {
    if (a[i] != b[i] ||
        a[i + 1] != b[i + 1] ||
        a[i + 2] != b[i + 2] ||
        a[i + 3] != b[i + 3]) {
      n++;
    }
  }
  return n;
}

void expectRest(WidgetTester t, {String where = ''}) {
  expect(grids, findsOneWidget, reason: '$where: в покое ровно одна сетка');
  final area = inner(t);
  expect(
    t.getTopLeft(grids).dx,
    closeTo(t.getTopLeft(find.byKey(swipe)).dx, 1e-6),
    reason: '$where: смещение сетки в покое равно нулю',
  );
  for (final e in texts.evaluate()) {
    final r = t.getRect(find.byElementPredicate((x) => x == e));
    expect(
      area.inflate(0.5).contains(r.topLeft) &&
          area.inflate(0.5).contains(r.bottomRight),
      isTrue,
      reason:
          '$where: текст «${(e.widget as material.Text).data}» $r вне $area',
    );
  }
}

/// Кадры до остановки анимации; на каждом: полосы вне внутренней области равны покою и сеток не больше трёх.
Future<int> frames(
  WidgetTester t,
  Uint8List rest, {
  String where = '',
  int max = 60,
}) async {
  var most = 1;
  for (var i = 0; i < max; i++) {
    await t.pump(const Duration(milliseconds: 16));
    final count = grids.evaluate().length;
    expect(count, lessThanOrEqualTo(3), reason: where);
    if (count > most) most = count;
    final now = await bands(t);
    expect(
      differ(now, rest),
      0,
      reason: '$where: кадр $i: что-то лежит вне внутренней области карточки',
    );
    if (!t.binding.hasScheduledFrame) break;
  }
  await t.pumpAndSettle();
  expectRest(t, where: where);
  return most;
}

Future<int> go(
  WidgetTester t,
  Uint8List rest,
  Offset by, {
  double? velocity,
  String where = '',
}) async {
  await t.ensureVisible(find.byKey(swipe));
  await t.pumpAndSettle();
  final from = t.getCenter(find.byKey(swipe));
  if (velocity != null) {
    await t.flingFrom(from, by, velocity);
  } else {
    await t.dragFrom(from, by);
  }
  return frames(t, rest, where: where);
}

/// Жест без ожидания остановки: кадры идут вперемешку с жестами.
Future<void> fire(WidgetTester t, Offset by, {double? velocity}) async {
  final from = t.getCenter(find.byKey(swipe));
  if (velocity != null) {
    await t.flingFrom(from, by, velocity);
  } else {
    await t.dragFrom(from, by);
  }
}

Future<Uint8List> setUp(
  WidgetTester t, {
  double width = 402,
  Brightness brightness = Brightness.light,
  bool reduce = false,
}) async {
  if (reduce) {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await open(t, size: Size(width, 874));
  await setSystemBrightness(t, brightness);
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
  await t.ensureVisible(find.byKey(swipe));
  await t.pumpAndSettle();
  // прогрев: флаг включён после первой сборки, стрелкой туда и обратно сетка пересобирается уже с движением
  await t.ensureVisible(find.byKey(const Key('cal-next')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('cal-next')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('cal-prev')));
  await t.pumpAndSettle();
  await t.ensureVisible(find.byKey(swipe));
  await t.pumpAndSettle();
  expectRest(t, where: 'старт');
  return bands(t);
}

void main() {
  setUpAll(loadRoboto);

  testWidgets('двенадцать свайпов вперемешку', (t) async {
    final rest = await setUp(t);
    var most = 0;
    for (var i = 0; i < 12; i++) {
      final left = i % 3 != 2;
      final seen = await go(
        t,
        rest,
        Offset(left ? -140 : 140, 0),
        where: 'свайп $i',
      );
      if (seen > most) most = seen;
    }
    expect(
      most,
      2,
      reason: 'сдвиг шёл: в какой-то кадр рядом лежали две сетки',
    );
  });

  testWidgets('двенадцать свайпов влево подряд до границы и дальше', (t) async {
    final rest = await setUp(t);
    for (var i = 0; i < 12; i++) {
      await go(t, rest, const Offset(-140, 0), where: 'влево $i');
    }
    expect(title(t), isNotEmpty);
  });

  testWidgets('быстрые броски', (t) async {
    final rest = await setUp(t);
    for (var i = 0; i < 12; i++) {
      await go(
        t,
        rest,
        Offset(i.isEven ? -60 : 60, 0),
        velocity: 1800,
        where: 'бросок $i',
      );
    }
  });

  testWidgets('жест посреди сдвига предыдущего', (t) async {
    final rest = await setUp(t);
    for (final gap in [16, 50, 100, 160, 230, 260]) {
      await fire(t, const Offset(-140, 0));
      await t.pump(Duration(milliseconds: gap));
      expect(
        differ(await bands(t), rest),
        0,
        reason: 'до второго жеста, пауза $gap',
      );
      await fire(t, Offset(gap.isEven ? 140 : -140, 0));
      await frames(t, rest, where: 'после второго жеста, пауза $gap');
    }
  });

  testWidgets('серия жестов без пауз, кадры по 16 мс', (t) async {
    final rest = await setUp(t);
    for (var i = 0; i < 14; i++) {
      await fire(
        t,
        Offset(i % 4 == 3 ? 140 : -140, 0),
        velocity: i.isOdd ? 1500 : null,
      );
      await t.pump(const Duration(milliseconds: 16));
      expect(differ(await bands(t), rest), 0, reason: 'серия $i');
    }
    await frames(t, rest, where: 'серия');
  });

  testWidgets('жест на границе диапазона', (t) async {
    final rest = await setUp(t);
    for (var i = 0; i < 8; i++) {
      await go(t, rest, const Offset(150, 0), where: 'назад $i');
    }
    for (var i = 0; i < 3; i++) {
      await go(t, rest, const Offset(150, 0), where: 'у начала $i');
    }
    for (var i = 0; i < 10; i++) {
      await go(t, rest, const Offset(-150, 0), where: 'вперёд $i');
    }
    for (var i = 0; i < 3; i++) {
      await go(t, rest, const Offset(-150, 0), where: 'у конца $i');
    }
  });

  testWidgets('жест с вертикальной составляющей', (t) async {
    final rest = await setUp(t);
    for (final by in const [
      Offset(-150, -40),
      Offset(150, 30),
      Offset(-120, 90),
      Offset(120, -90),
      Offset(-150, 10),
    ]) {
      await go(t, rest, by, where: 'смещение $by');
    }
  });

  for (final width in [320.0, 390.0, 430.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('ширина $width, $brightness: серия', (t) async {
        final rest = await setUp(t, width: width, brightness: brightness);
        for (var i = 0; i < 8; i++) {
          await go(
            t,
            rest,
            Offset(i % 3 == 2 ? 140 : -140, 0),
            velocity: i.isOdd ? 1500 : null,
            where: 'ширина $width, свайп $i',
          );
        }
        await fire(t, const Offset(-140, 0));
        await t.pump(const Duration(milliseconds: 120));
        await fire(t, const Offset(140, 0));
        await frames(t, rest, where: 'ширина $width, прерванный');
      });
    }
  }

  testWidgets('«Уменьшить движение»: серия и граница', (t) async {
    final rest = await setUp(t, reduce: true);
    for (var i = 0; i < 12; i++) {
      await go(
        t,
        rest,
        Offset(i % 3 == 2 ? 140 : -140, 0),
        where: 'без движения $i',
      );
      expect(grids, findsOneWidget);
    }
  });

  testWidgets('стрелки и свайпы вперемешку', (t) async {
    final rest = await setUp(t);
    for (var i = 0; i < 6; i++) {
      await t.tap(find.byKey(const Key('cal-next')));
      await t.pump(const Duration(milliseconds: 80));
      await fire(t, const Offset(140, 0));
      await frames(t, rest, where: 'стрелка и свайп $i');
    }
  });

  test('константы сдвига', () {
    expect(calendarSwipeDuration, const Duration(milliseconds: 250));
  });
}
