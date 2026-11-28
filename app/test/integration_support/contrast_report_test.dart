import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/contrast_report.dart';
import '../support/roboto.dart';
import '../support/wcag.dart';

// Разбор сообщения провала проверки контраста для журнала слоя 5 (integration_test/support/contrast_report.dart).
// Сообщение берётся не выдуманное, а настоящее: его даёт сама `textContrastGuideline` на экране с заведомо плохим цветом
// (9AA0A8 на белом, 2,64:1), поэтому формат, который разбирается, тот же, что на устройстве.

const Color _bad = Color(0xFF9AA0A8);

Future<String> _failureFor(WidgetTester tester, List<String> texts) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(402, 2000);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final t in texts)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  t,
                  style: const TextStyle(
                    fontFamily: 'Roboto',
                    fontSize: 13,
                    color: _bad,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
  try {
    await expectLater(tester, meetsGuideline(textContrastGuideline));
  } on TestFailure catch (e) {
    return e.message ?? '';
  }
  fail('проверка контраста должна была упасть на цвете 9AA0A8');
}

void main() {
  setUpAll(loadRoboto);

  testWidgets(
    'настоящее сообщение: текст, найденный и нужный коэффициент, размер, цвета',
    (tester) async {
      final handle = tester.ensureSemantics();
      final message = await _failureFor(tester, ['Контрольная строка']);
      final findings = parseContrastFailure(message);
      expect(findings, hasLength(1));
      final f = findings.single;
      expect(f.text, 'Контрольная строка');
      expect(f.required, '4.5');
      expect(f.fontSize, '13.0');
      expect(f.light, '#ffffff');
      expect(f.rect, isNotNull);
      // «Самый частый тёмный цвет» проверка берёт из пикселей, и у тонкого шрифта это сглаженный пиксель: на macOS у слова
      // «Контрольная строка» вышло ровно 2.64 (цвет текста 9AA0A8 на белом), в CI на Linux 1.66. Значение зависит от растеризатора,
      // поэтому проверяется то, что от него не зависит: разбор берёт из сообщения те же числа, что и независимая выборка по
      // тексту сообщения, а найденный коэффициент согласован с найденными цветами (расчёт WCAG), не выше 2.64 (дальше цвета
      // текста сглаженный пиксель на белом оказаться не может) и ниже порога.
      expect(f.found, matches(RegExp(r'^\d\.\d\d$')));
      expect(
        message,
        contains('found ${f.found} for a font size of ${f.fontSize}'),
      );
      expect(f.dark, matches(RegExp(r'^#[0-9a-f]{6}$')));
      final dark = Color(int.parse('ff${f.dark!.substring(1)}', radix: 16));
      expect(
        wcagContrast(const Color(0xFFFFFFFF), dark),
        closeTo(double.parse(f.found!), 0.02),
        reason: 'коэффициент в сообщении = контраст найденных цветов',
      );
      expect(double.parse(f.found!), inInclusiveRange(1.0, 2.65));
      // тёмный цвет лежит между цветом текста и белым: смесь с фоном даёт сглаживание, темнее текста быть не может
      expect(
        dark.r,
        inInclusiveRange(_bad.r - 0.005, 1.0),
        reason: 'красный канал',
      );
      expect(dark.g, inInclusiveRange(_bad.g - 0.005, 1.0));
      expect(dark.b, inInclusiveRange(_bad.b - 0.005, 1.0));

      final lines = contrastLogLines('«Экран»', 'контраст текста', message);
      expect(lines.length, 2);
      expect(
        lines.first,
        startsWith('INFO «Экран»: контраст текста: «Контрольная строка»'),
      );
      expect(lines.first, contains('найдено ${f.found}, нужно 4.5'));
      expect(lines.first, contains('шрифт 13.0'));
      expect(lines.first, contains('светлый #ffffff, тёмный ${f.dark}'));
      // последней идёт FAIL: итог запускателя берёт последнюю такую строку
      expect(
        lines.last,
        startsWith(
          'FAIL «Экран»: контраст текста: 1 замечаний, первое: «Контрольная строка»',
        ),
      );
      handle.dispose();
    },
  );

  testWidgets('тексты скрыты на экране кода, коэффициент и цвета остаются', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final message = await _failureFor(tester, ['Любой текст поля']);
    final lines = contrastLogLines(
      'экран кода',
      'контраст текста',
      message,
      hideTexts: true,
    );
    expect(lines.join('\n'), isNot(contains('Любой текст поля')));
    expect(lines.first, contains('(текст скрыт или без метки)'));
    expect(lines.first, matches(RegExp(r'найдено \d\.\d\d,')));
    expect(lines.last, isNot(contains('Любой текст поля')));
    handle.dispose();
  });

  testWidgets(
    'код активации и токен в тексте узла маскируются; длинные записи обрезаются',
    (tester) async {
      final handle = tester.ensureSemantics();
      const code = 'ABCD-EFGH-JKLM';
      const token = 'dGVzdHRva2VuMTIzNDU2Nzg5MDEyMzQ1Njc4OTA';
      final message = await _failureFor(tester, [
        'код $code и токен $token в тексте',
        'Очень длинный текст ${'слово ' * 80}',
      ]);
      final lines = contrastLogLines('«Экран»', 'контраст текста', message);
      final all = lines.join('\n');
      expect(all, isNot(contains(code)));
      expect(all, isNot(contains('ABCDEFGHJKLM')));
      expect(all, isNot(contains(token)));
      expect(all, contains('‹код скрыт›'));
      expect(all, contains('‹длинная строка скрыта›'));
      for (final l in lines) {
        expect(
          l.length,
          lessThan(320),
          reason: 'запись не обрезана: ${l.length} знаков',
        );
      }
      expect(
        lines.any((l) => l.endsWith('…')),
        isTrue,
        reason: 'длинная запись обрезана с многоточием',
      );
      handle.dispose();
    },
  );

  testWidgets(
    'замечаний больше предела: печатается предел и счётчик остальных',
    (tester) async {
      final handle = tester.ensureSemantics();
      final message = await _failureFor(tester, [
        for (var i = 0; i < 15; i++) 'Строка номер ${i + 1}',
      ]);
      final lines = contrastLogLines(
        '«Экран»',
        'контраст текста',
        message,
        maxEntries: 12,
      );
      expect(
        lines
            .where((l) => l.startsWith('INFO') && l.contains('найдено'))
            .length,
        12,
      );
      expect(lines.any((l) => l.contains('и ещё 3 замечаний')), isTrue);
      expect(
        lines.last,
        startsWith('FAIL «Экран»: контраст текста: 15 замечаний'),
      );
      handle.dispose();
    },
  );

  test('сообщение неизвестного вида не теряется и тоже без кодов', () {
    final lines = contrastLogLines(
      '«Экран»',
      'контраст текста',
      'что-то непонятное ABCD-EFGH-JKLM',
    );
    expect(lines.length, 1);
    expect(
      lines.single,
      startsWith('FAIL «Экран»: контраст текста: 0 замечаний'),
    );
    expect(lines.single, contains('сообщение не разобрано'));
    expect(lines.single, isNot(contains('ABCD-EFGH-JKLM')));
  });

  test(
    'маска: код с дефисами и без, длинная строка; обычный текст не трогается',
    () {
      expect(maskSecrets('ABCD-EFGH-JKLM'), '‹код скрыт›');
      expect(maskSecrets('abcdefghjklm'), '‹код скрыт›');
      expect(
        maskSecrets('Остаток денег 1 523 400 ₽'),
        'Остаток денег 1 523 400 ₽',
      );
      expect(maskSecrets('a' * 30), '‹длинная строка скрыта›');
    },
  );
}
