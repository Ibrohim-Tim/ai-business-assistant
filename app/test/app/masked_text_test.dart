import 'package:app/app/masked_text.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// `Text` приложения: суммы скрываются только при включённой настройке, ключ и подпись для диктора ведут себя как у обычного `Text`.

const String nb = '\u00A0';
final String money = '1${nb}529${nb}482$nb₽';

Widget host({required bool hidden, required Widget child}) => MaterialApp(
  home: app.AmountMaskScope(
    hidden: hidden,
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  testWidgets('настройка выключена: текст как есть', (tester) async {
    await tester.pumpWidget(
      host(hidden: false, child: app.Text('Остаток $money')),
    );
    expect(find.text('Остаток $money'), findsOneWidget);
  });

  testWidgets('настройка включена: сумма заменена, остальной текст цел', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(hidden: true, child: app.Text('Остаток $money на 29 сентября')),
    );
    expect(find.text('Остаток ••• на 29 сентября'), findsOneWidget);
    expect(find.textContaining('1'), findsNothing);
  });

  testWidgets('вне области действия суммы не скрываются', (tester) async {
    await tester.pumpWidget(MaterialApp(home: app.Text(money)));
    expect(find.text(money), findsOneWidget);
  });

  testWidgets(
    'ключ стоит на настоящем Text: поиск по ключу и widget<Text> работают',
    (tester) async {
      await tester.pumpWidget(
        host(hidden: true, child: app.Text(money, key: const Key('t'))),
      );
      final text = tester.widget<Text>(find.byKey(const Key('t')));
      expect(text.data, '•••');
    },
  );

  testWidgets('подпись для диктора маскируется тоже', (tester) async {
    await tester.pumpWidget(
      host(hidden: true, child: app.Text('x', semanticsLabel: 'Сумма $money')),
    );
    final text = tester.widget<Text>(find.text('x'));
    expect(text.semanticsLabel, 'Сумма •••');
  });

  testWidgets('mask: false оставляет постоянную подпись интерфейса', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        hidden: true,
        child: app.Text('Крупные, от 100$nbтыс.$nb₽', mask: false),
      ),
    );
    expect(find.text('Крупные, от 100$nbтыс.$nb₽'), findsOneWidget);
  });

  testWidgets(
    'Text.rich: суммы во фрагментах и их подписях скрываются, стили сохраняются',
    (tester) async {
      const bold = TextStyle(fontWeight: FontWeight.bold);
      await tester.pumpWidget(
        host(
          hidden: true,
          child: app.Text.rich(
            TextSpan(
              text: 'Итого ',
              children: [
                TextSpan(
                  text: money,
                  style: bold,
                  semanticsLabel: 'сумма $money',
                ),
                const TextSpan(text: ' за месяц'),
              ],
            ),
          ),
        ),
      );
      final rich = tester.widget<Text>(find.byType(Text));
      final span = rich.textSpan! as TextSpan;
      expect(
        span.toPlainText(includeSemanticsLabels: false),
        'Итого ••• за месяц',
      );
      final child = span.children![0] as TextSpan;
      expect(child.style, bold);
      expect(child.semanticsLabel, 'сумма •••');
    },
  );

  testWidgets('переключение настройки пересобирает уже показанный текст', (
    tester,
  ) async {
    final hidden = ValueNotifier(false);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: hidden,
          builder: (_, value, _) => app.AmountMaskScope(
            hidden: value,
            child: Scaffold(body: app.Text(money)),
          ),
        ),
      ),
    );
    expect(find.text(money), findsOneWidget);
    hidden.value = true;
    await tester.pump();
    expect(find.text(money), findsNothing);
    expect(find.text('•••'), findsOneWidget);
    hidden.value = false;
    await tester.pump();
    expect(find.text(money), findsOneWidget);
  });

  testWidgets('context.masked следует за настройкой', (tester) async {
    late String shown;
    await tester.pumpWidget(
      host(
        hidden: true,
        child: Builder(
          builder: (context) {
            shown = context.masked('Платёж $money');
            return const SizedBox();
          },
        ),
      ),
    );
    expect(shown, 'Платёж •••');
  });
}
