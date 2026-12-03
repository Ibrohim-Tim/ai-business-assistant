import 'package:app/app/theme.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/overview/ui/withdrawals_line.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';

// Строка «Изъято из кассы» (docs/design/cash-withdrawals.md): разбор ответа, вид при масштабах 1,0 / 2,0 / 3,1 в обеих темах,
// цель нажатия не меньше 44 pt, нажатие и подпись для читалки. Тексты выдуманные.

const String headline = 'Изъято из кассы за 3 месяца: 550 тыс. ₽';
const String explanation =
    'Прибыль и остаток различаются: часть выручки поступила в кассу и в остаток на счетах не вошла.';
const WithdrawalsLine line = WithdrawalsLine(
  headline: headline,
  explanation: explanation,
);

Future<void> pumpLine(
  WidgetTester tester, {
  double scale = 1,
  double width = 390,
  Brightness brightness = Brightness.light,
  VoidCallback? onOpen,
}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: WithdrawalsLineCard(line: line, onOpen: onOpen),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(loadRoboto);

  group('разбор ответа', () {
    test('строка из тела', () {
      expect(
        WithdrawalsLine.parse({
          'headline': headline,
          'explanation': explanation,
        }),
        line,
      );
    });
    test(
      'нет ключа, не объект, пустой или нетекстовый заголовок: строки нет',
      () {
        expect(WithdrawalsLine.parse(null), isNull);
        expect(WithdrawalsLine.parse('x'), isNull);
        expect(WithdrawalsLine.parse({'explanation': explanation}), isNull);
        expect(
          WithdrawalsLine.parse({'headline': ' ', 'explanation': ''}),
          isNull,
        );
        expect(
          WithdrawalsLine.parse({'headline': 5, 'explanation': ''}),
          isNull,
        );
        expect(WithdrawalsLine.parse({'headline': headline}), isNull);
      },
    );
    test(
      'ответ без withdrawals даёт Highlights без строки, с ней со строкой',
      () {
        final base = {'as_of': '2026-11-14', 'tiles': <Object>[]};
        expect(Highlights.fromJson(base).withdrawals, isNull);
        final with_ = Highlights.fromJson({
          ...base,
          'withdrawals': {'headline': headline, 'explanation': explanation},
        });
        expect(with_.withdrawals, line);
        expect(with_ == Highlights.fromJson(base), isFalse);
      },
    );
  });

  for (final b in Brightness.values) {
    for (final scale in [1.0, 2.0, 3.1176]) {
      testWidgets('вид: тема $b, масштаб $scale, узкий экран', (tester) async {
        await pumpLine(
          tester,
          scale: scale,
          width: 320,
          brightness: b,
          onOpen: () {},
        );
        expect(tester.takeException(), isNull);
        expect(find.text(headline), findsOneWidget);
        expect(find.text(explanation), findsOneWidget);
        final box = tester.getRect(find.byKey(const Key('withdrawals-line')));
        expect(box.height, greaterThanOrEqualTo(44));
        expect(box.right, lessThanOrEqualTo(320));
      });
    }
  }

  testWidgets('нажатие вызывает переход, подпись читалки целая', (
    tester,
  ) async {
    var opened = 0;
    final handle = tester.ensureSemantics();
    await pumpLine(tester, onOpen: () => opened++);
    await tester.tap(find.byKey(const Key('withdrawals-line')));
    expect(opened, 1);
    // обе строки склеены в подпись одной кнопки
    expect(
      find.bySemanticsLabel(
        RegExp('Изъято из кассы.*Прибыль и остаток различаются', dotAll: true),
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('без обработчика строка не нажимается', (tester) async {
    await pumpLine(tester);
    expect(find.byType(InkWell), findsNothing);
  });
}
