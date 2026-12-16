import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/ui/chunked_column.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Колонка, которая строится по частям (`ChunkedColumn`): первые строки в первом кадре, остальные по кадру на часть; вид тот же, что у
// обычной колонки. Тесты идут на кадрах виджет-теста (часов нет: строки добавляет следующий кадр).

class _Host extends StatefulWidget {
  const _Host({super.key, required this.count, required this.built});

  final int count;
  final List<int> built;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late int count = widget.count;
  int tag = 0;

  void update({int? count, bool retag = false}) => setState(() {
    if (count != null) this.count = count;
    if (retag) tag++;
  });

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: ChunkedColumn(
          count: count,
          initial: 4,
          perFrame: 3,
          itemBuilder: (_, i) {
            widget.built.add(i);
            return Text('строка $i·$tag', key: Key('row-$i'));
          },
        ),
      ),
    ),
  );
}

void main() {
  late bool before;
  setUp(() {
    before = moneyLoaderAnimationsEnabled;
    moneyLoaderAnimationsEnabled = true;
    addTearDown(() => moneyLoaderAnimationsEnabled = before);
  });

  int rows(WidgetTester t) => find
      .byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('row-'),
      )
      .evaluate()
      .length;

  testWidgets('первый кадр: только первые строки, дальше по части за кадр', (
    t,
  ) async {
    final built = <int>[];
    await t.pumpWidget(_Host(count: 12, built: built));
    expect(rows(t), 4, reason: 'первый кадр: initial');
    await t.pump();
    expect(rows(t), 7);
    await t.pump();
    expect(rows(t), 10);
    await t.pump();
    expect(rows(t), 12, reason: 'последняя часть неполная');
    await t.pump();
    expect(rows(t), 12, reason: 'больше строк нет, кадры не нужны');
    expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets('порядок строк как у обычной колонки', (t) async {
    await t.pumpWidget(_Host(count: 12, built: []));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(find.byKey(const Key('row-11'))).dx,
      t.getTopLeft(find.byKey(const Key('row-0'))).dx,
      reason: 'строки прижаты к левому краю, как у колонки по умолчанию',
    );
    final ys = [
      for (var i = 0; i < 12; i++) t.getTopLeft(find.byKey(Key('row-$i'))).dy,
    ];
    expect([...ys]..sort(), ys, reason: 'строки идут сверху вниз по порядку');
    expect(ys.toSet().length, 12);
  });

  testWidgets('каждая строка строится один раз, пока список достраивается', (
    t,
  ) async {
    final built = <int>[];
    await t.pumpWidget(_Host(count: 12, built: built));
    await t.pumpAndSettle();
    expect(built, [
      for (var i = 0; i < 12; i++) i,
    ], reason: 'без повторных построений на каждом кадре');
  });

  testWidgets(
    'список короче первой части: все строки сразу, кадров не просит',
    (t) async {
      await t.pumpWidget(_Host(count: 3, built: []));
      expect(rows(t), 3);
      expect(t.hasRunningAnimations, isFalse);
    },
  );

  testWidgets('пустой список: ничего не строится', (t) async {
    await t.pumpWidget(_Host(count: 0, built: []));
    expect(rows(t), 0);
  });

  testWidgets(
    '«Ещё N»: число строк выросло, показанные остаются, новые достраиваются',
    (t) async {
      final key = GlobalKey<_HostState>();
      await t.pumpWidget(_Host(key: key, count: 6, built: []));
      await t.pumpAndSettle();
      expect(rows(t), 6);
      key.currentState!.update(count: 14);
      await t.pump();
      expect(
        rows(t),
        7,
        reason:
            'шесть прежних остались и одна новая: прежний показанный предел',
      );
      await t.pump();
      expect(rows(t), 10, reason: 'дальше по части за кадр');
      await t.pumpAndSettle();
      expect(rows(t), 14);
    },
  );

  testWidgets('число строк уменьшилось: лишние пропадают', (t) async {
    final key = GlobalKey<_HostState>();
    await t.pumpWidget(_Host(key: key, count: 12, built: []));
    await t.pumpAndSettle();
    key.currentState!.update(count: 5);
    await t.pumpAndSettle();
    expect(rows(t), 5);
    expect(find.byKey(const Key('row-5')), findsNothing);
  });

  testWidgets(
    'обновление снаружи перестраивает показанные строки (свежие данные)',
    (t) async {
      final key = GlobalKey<_HostState>();
      await t.pumpWidget(_Host(key: key, count: 8, built: []));
      await t.pumpAndSettle();
      expect(find.text('строка 0·0'), findsOneWidget);
      key.currentState!.update(retag: true);
      await t.pump();
      expect(
        find.text('строка 0·1'),
        findsOneWidget,
        reason: 'не остался старый виджет из кэша',
      );
      await t.pumpAndSettle();
      expect(find.text('строка 7·1'), findsOneWidget);
    },
  );

  testWidgets('без анимаций (флаг тестов) все строки сразу', (t) async {
    moneyLoaderAnimationsEnabled = false;
    await t.pumpWidget(_Host(count: 25, built: []));
    expect(rows(t), 25);
  });
}
