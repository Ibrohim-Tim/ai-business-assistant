import 'package:app/app/detail_top_bar.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/roboto.dart';

// Панель «назад» (этап Б1): подпись кнопки и заголовок одного размера, подпись в одну строку; если полное название не влезает в
// четверть ширины, кнопка называется «Назад»; заголовок по центру экрана в одну строку, многоточие только когда он не помещается.

class _Page extends StatefulWidget {
  const _Page({required this.back, required this.title});
  final String back;
  final String title;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final controller = ScrollController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          DetailTopBar(
            backLabel: widget.back,
            backSemanticLabel: 'Назад к ${widget.back}',
            onBack: () {},
            title: widget.title,
            controller: controller,
          ),
          Expanded(
            child: ListView.builder(
              controller: controller,
              itemCount: 40,
              itemBuilder: (_, i) => SizedBox(height: 60, child: Text('$i')),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> pumpBar(
  WidgetTester t, {
  required double width,
  required String back,
  required String title,
}) async {
  t.view.physicalSize = Size(width, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: _Page(back: back, title: title),
    ),
  );
  t.state<_PageState>(find.byType(_Page)).controller.jumpTo(300);
  await t.pumpAndSettle();
}

double textWidthOf(WidgetTester t, Key key) => t.getSize(find.byKey(key)).width;

void main() {
  setUpAll(loadRoboto);

  group('detailBackLabelFor: четверть ширины', () {
    test('граница: ровно четверть остаётся полной подписью', () {
      expect(
        detailBackLabelFor('Расходы', labelWidth: 100, barWidth: 400),
        'Расходы',
      );
    });
    test('чуть больше четверти даёт «Назад»', () {
      expect(
        detailBackLabelFor('Расходы', labelWidth: 100.5, barWidth: 400),
        detailBackShortLabel,
      );
    });
    test('узкая панель сокращает раньше', () {
      expect(
        detailBackLabelFor('Расходы', labelWidth: 60, barWidth: 200),
        detailBackShortLabel,
      );
    });
  });

  for (final width in [320.0, 390.0, 430.0]) {
    group('ширина ${width.toInt()}', () {
      testWidgets('короткое название: полная подпись в одну строку', (t) async {
        await pumpBar(t, width: width, back: 'Ещё', title: 'Налоги');
        expect(
          t.widget<Text>(find.byKey(const Key('detail-back-label'))).data,
          'Ещё',
        );
        expect(
          t.getSize(find.byKey(const Key('detail-back-label'))).height,
          lessThan(24),
          reason: 'одна строка',
        );
      });

      testWidgets(
        'длинное название: кнопка «Назад», заголовок целиком по центру',
        (t) async {
          await pumpBar(
            t,
            width: width,
            back: 'Налоговый календарь и сроки',
            title: 'Движение денег',
          );
          expect(
            t.widget<Text>(find.byKey(const Key('detail-back-label'))).data,
            detailBackShortLabel,
          );
          final bar = t.getRect(find.byKey(const Key('detail-top-bar')));
          final title = find.byKey(const Key('detail-bar-title'));
          expect(t.getRect(title).center.dx, closeTo(bar.center.dx, 1.0));
          final rendered = t.renderObject<RenderParagraph>(title);
          expect(rendered.didExceedMaxLines, isFalse, reason: 'без многоточия');
          expect(
            t.getSize(find.byKey(const Key('detail-back-label'))).height,
            lessThan(24),
            reason: 'подпись в одну строку',
          );
        },
      );

      testWidgets('сверхдлинное название кнопки и заголовка: центр на месте', (
        t,
      ) async {
        await pumpBar(
          t,
          width: width,
          back: 'Налоговый календарь и сроки платежей компании',
          title:
              'Очень длинное название экрана, которое не помещается в панель',
        );
        final bar = t.getRect(find.byKey(const Key('detail-top-bar')));
        final title = find.byKey(const Key('detail-bar-title'));
        expect(t.getRect(title).center.dx, closeTo(bar.center.dx, 1.0));
        expect(
          t.getRect(title).left,
          greaterThanOrEqualTo(
            t.getRect(find.byKey(const Key('detail-back'))).right - 0.5,
          ),
        );
        expect(
          t.renderObject<RenderParagraph>(title).didExceedMaxLines,
          isTrue,
          reason: 'настоящее многоточие только когда заголовок не помещается',
        );
        expect(t.takeException(), isNull);
      });

      testWidgets('размер шрифта подписи равен размеру заголовка', (t) async {
        await pumpBar(t, width: width, back: 'Ещё', title: 'Налоги');
        final label = t.widget<Text>(
          find.byKey(const Key('detail-back-label')),
        );
        final title = t.widget<Text>(find.byKey(const Key('detail-bar-title')));
        expect(label.style!.fontSize, isNotNull);
        expect(label.style!.fontSize, title.style!.fontSize);
      });
    });
  }

  // «Деньги на счёте» занимает около 92 pt: на 320 и 390 это больше четверти ширины, на 430 меньше.
  for (final (width, expected) in [
    (320.0, detailBackShortLabel),
    (390.0, detailBackShortLabel),
    (430.0, 'Деньги на счёте'),
  ]) {
    testWidgets(
      '«Деньги на счёте» на ширине ${width.toInt()} читается как «$expected»',
      (t) async {
        await pumpBar(
          t,
          width: width,
          back: 'Деньги на счёте',
          title: 'Движение денег',
        );
        expect(
          t.widget<Text>(find.byKey(const Key('detail-back-label'))).data,
          expected,
        );
        final bar = t.getRect(find.byKey(const Key('detail-top-bar')));
        final title = find.byKey(const Key('detail-bar-title'));
        expect(t.getRect(title).center.dx, closeTo(bar.center.dx, 1.0));
        expect(
          t.renderObject<RenderParagraph>(title).didExceedMaxLines,
          isFalse,
          reason: 'заголовок «Движение денег» помещается без многоточия',
        );
      },
    );
  }

  testWidgets('подпись для чтения с экрана называет полный экран при «Назад»', (
    t,
  ) async {
    await pumpBar(
      t,
      width: 390,
      back: 'Деньги на счёте',
      title: 'Движение денег',
    );
    final semantics = t.getSemantics(find.byKey(const Key('detail-back')));
    expect(semantics.label, 'Назад к Деньги на счёте');
  });
}
