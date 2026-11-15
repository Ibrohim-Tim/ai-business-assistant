import 'package:app/app/money_loader.dart';
import 'package:app/app/skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/loader_preview.dart';

// Экран предпросмотра индикатора (tool/loader_preview.dart): крупный индикатор, три размера из приложения, статичный ₽ и пять
// кнопок заморозки знака (по одной на знак набора). Анимация в тестах выключена общей настройкой, поэтому экран можно листать `pumpAndSettle`.

Future<void> pumpPreview(WidgetTester tester, {double scale = 1.0}) async {
  tester.view.physicalSize = const Size(402, 3600);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(const LoaderPreviewApp());
  await tester.pumpAndSettle();
}

Size sizeOf(WidgetTester tester, Finder loader) => tester.getSize(
  find.descendant(of: loader, matching: find.byType(CustomPaint)).first,
);

void main() {
  testWidgets(
    'крупный индикатор 160 pt, четыре размера приложения (28, 32, 40, 72) и статичный ₽ ниже',
    (tester) async {
      await pumpPreview(tester);
      final loaders = find.byType(MoneyLoader);
      expect(loaders, findsNWidgets(6));
      final sizes = [160.0, 28.0, 32.0, 40.0, 72.0, 72.0];
      for (var i = 0; i < sizes.length; i++) {
        expect(
          sizeOf(tester, loaders.at(i)).width,
          sizes[i],
          reason: 'индикатор $i',
        );
      }
      for (final label in [
        '28 pt: внутри кнопки («Войти»)',
        '32 pt: кружок «потяни для обновления»',
        '40 pt: на месте кнопки («Проверить оплату»)',
        '72 pt: заставка и блокировка',
        'Уменьшить движение (72 pt)',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
    },
  );

  testWidgets(
    'заглушки загрузки: четыре примера с полосой и один без неё («Уменьшить движение»), индикатора в них нет',
    (tester) async {
      await pumpPreview(tester);
      expect(find.byType(Skeleton), findsNWidgets(5));
      expect(
        find.text('Заглушки загрузки (серые блоки с полосой)'),
        findsOneWidget,
      );
      expect(
        find.text('Уменьшить движение: те же блоки без полосы'),
        findsOneWidget,
      );
      final last = find.byType(Skeleton).at(4);
      expect(MediaQuery.disableAnimationsOf(tester.element(last)), isTrue);
      expect(
        MediaQuery.disableAnimationsOf(
          tester.element(find.byType(Skeleton).at(0)),
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'последний индикатор в режиме «Уменьшить движение»: MediaQuery.disableAnimations',
    (tester) async {
      await pumpPreview(tester);
      final last = find.byType(MoneyLoader).at(5);
      expect(MediaQuery.disableAnimationsOf(tester.element(last)), isTrue);
      expect(
        MediaQuery.disableAnimationsOf(
          tester.element(find.byType(MoneyLoader).at(0)),
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'пять кнопок замораживают крупный индикатор на знаке целиком, по одной на знак набора, «Снова» запускает цикл',
    (tester) async {
      await pumpPreview(tester);
      expect(find.text('Идёт цикл: все знаки по очереди'), findsOneWidget);
      expect(find.byType(MoneyLoader), findsNWidgets(6));
      expect(moneyLoaderGlyphCount, 5);
      // подписи записаны отдельно от кода экрана
      const names = ['₽', 'диаграмма', 'AI', 'календарь', 'щит'];
      for (var i = 0; i < moneyLoaderGlyphCount; i++) {
        expect(find.byKey(Key('freeze-$i')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(Key('freeze-$i')),
            matching: find.text(names[i]),
          ),
          findsOneWidget,
        );
      }
      expect(find.byKey(Key('freeze-$moneyLoaderGlyphCount')), findsNothing);
      for (var i = 0; i < moneyLoaderGlyphCount; i++) {
        await tester.tap(find.byKey(Key('freeze-$i')));
        await tester.pumpAndSettle();
        expect(
          find.text('Знак ${names[i]} целиком'),
          findsOneWidget,
          reason: 'знак $i',
        );
        // крупный заменён замороженным рисунком (тот же размер), остальные пять индикаторов на месте
        expect(find.byType(MoneyLoader), findsNWidgets(5));
        final frozen = find.byKey(const Key('preview-big'));
        expect(tester.getSize(frozen), const Size.square(160));
        final painter =
            tester
                    .widget<CustomPaint>(
                      find.descendant(
                        of: frozen,
                        matching: find.byType(CustomPaint),
                      ),
                    )
                    .painter!
                as MoneyLoaderPainter;
        expect(painter.frame(), MoneyLoaderFrame(i, 1));
        // крупный индикатор (160 pt) выше порога букв «AI»: тонкие буквы, число контуров по знакам: 2, 4, 4, 3, 2
        expect(
          tester.renderObject<RenderBox>(
            find.descendant(of: frozen, matching: find.byType(CustomPaint)),
          ),
          paintsExactlyCountTimes(#drawPath, [2, 4, 4, 3, 2][i]),
          reason: 'знак $i на 160 pt',
        );
      }
      await tester.tap(find.byKey(const Key('resume')));
      await tester.pumpAndSettle();
      expect(find.text('Идёт цикл: все знаки по очереди'), findsOneWidget);
      expect(find.byType(MoneyLoader), findsNWidgets(6));
    },
  );

  testWidgets('для чтения с экрана замороженный индикатор тоже «Загрузка»', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpPreview(tester);
    await tester.tap(find.byKey(const Key('freeze-2')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(moneyLoaderLabel), findsWidgets);
    handle.dispose();
  });

  testWidgets('подписи крупным шрифтом, крупный шрифт ничего не ломает', (
    tester,
  ) async {
    await pumpPreview(tester, scale: 2.0);
    expect(tester.takeException(), isNull);
    expect(find.text('MoneyLoader'), findsOneWidget);
  });
}
