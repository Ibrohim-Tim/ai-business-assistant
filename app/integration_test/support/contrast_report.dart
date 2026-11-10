// Разбор сообщения провала проверки контраста текста (`textContrastGuideline`) в короткие строки для журнала прогона.
// Само сообщение Flutter длинное и многострочное (дерево узла семантики целиком); здесь из него берутся только текст узла,
// найденный и требуемый коэффициент, размер шрифта, вычисленные цвета и прямоугольник. Чистая функция без обращений к
// приложению: проверяется обычным виджет-тестом (`test/integration_support/contrast_report_test.dart`).

/// Одно замечание по контрасту, разобранное из сообщения.
class ContrastFinding {
  const ContrastFinding({
    required this.text,
    required this.found,
    required this.required,
    required this.fontSize,
    required this.light,
    required this.dark,
    required this.rect,
  });

  /// Текст узла (метка), уже очищенный от кодов и токенов; `null`, если тексты скрыты или узел без метки.
  final String? text;
  final String? found;
  final String? required;
  final String? fontSize;

  /// Вычисленные проверкой цвета: самый частый светлый и самый частый тёмный в прямоугольнике текста (+4 pt вокруг).
  final String? light;
  final String? dark;

  /// Прямоугольник узла на экране (левый, верхний, правый, нижний), если он есть в сообщении.
  final String? rect;

  /// Одна строка для журнала.
  String describe({int maxLength = 240}) {
    final parts = <String>[
      text == null ? '(текст скрыт или без метки)' : '«$text»',
      if (found != null || required != null)
        'найдено ${found ?? '?'}, нужно ${required ?? '?'}',
      if (fontSize != null) 'шрифт $fontSize',
      if (light != null || dark != null)
        'светлый ${light ?? '?'}, тёмный ${dark ?? '?'}',
      if (rect != null) 'прямоугольник $rect',
    ];
    final line = parts.join('; ');
    return line.length > maxLength ? '${line.substring(0, maxLength)}…' : line;
  }
}

/// Знаки, которые нельзя выносить в журнал: код активации (`XXXX-XXXX-XXXX` и 12 знаков подряд) и длинные строки, похожие на
/// токен (24 знака и больше из букв, цифр, `_`, `-`). Текст экрана этого содержать не должен; маска — вторая линия защиты.
String maskSecrets(String input) => input
    .replaceAll(
      RegExp(
        r'\b[2-9A-HJ-NP-Za-hj-np-z]{4}(?:-?[2-9A-HJ-NP-Za-hj-np-z]{4}){2}\b',
      ),
      '‹код скрыт›',
    )
    .replaceAll(RegExp(r'[A-Za-z0-9_\-]{24,}'), '‹длинная строка скрыта›');

String _hex(String? r, String? g, String? b) {
  if (r == null || g == null || b == null) return '?';
  String h(String v) {
    final d = double.tryParse(v);
    if (d == null) return '??';
    return (d * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  }

  return '#${h(r)}${h(g)}${h(b)}';
}

final RegExp _colorPair = RegExp(
  r'light - Color\(alpha: [0-9.]+, red: ([0-9.]+), green: ([0-9.]+), blue: ([0-9.]+)[^)]*\), '
  r'dark - Color\(alpha: [0-9.]+, red: ([0-9.]+), green: ([0-9.]+), blue: ([0-9.]+)',
);

/// Разбирает сообщение провала. [hideTexts] — не выносить тексты узлов вообще (экран с полем ввода кода: в метке или
/// значении узла поля может оказаться введённое). Пустой список, если в сообщении нет ни одного узкого замечания.
List<ContrastFinding> parseContrastFailure(
  String message, {
  bool hideTexts = false,
}) {
  const marker = 'See also:';
  final findings = <ContrastFinding>[];
  for (final raw in message.split(marker)) {
    if (!raw.contains('Expected contrast ratio')) continue;
    // после последнего «See also» остаётся адрес ссылки, а не замечание: такой блок без «Expected» отброшен выше
    final foundM = RegExp(r'but found ([0-9]+(?:\.[0-9]+)?)').firstMatch(raw);
    final needM = RegExp(r'at least ([0-9]+(?:\.[0-9]+)?)').firstMatch(raw);
    final sizeM = RegExp(r'font size of ([0-9]+(?:\.[0-9]+)?|null)')
        .firstMatch(raw);
    final colors = _colorPair.firstMatch(raw);
    final rectM = RegExp(r'Rect\.fromLTRB\(([^)]*)\)').firstMatch(raw);
    String? text;
    if (!hideTexts) {
      final labelM = RegExp(r'label: "([^"]*)"').firstMatch(raw);
      final label = labelM
          ?.group(1)
          ?.replaceAll(RegExp(r'\s+|\\n'), ' ')
          .trim();
      if (label != null && label.isNotEmpty) text = maskSecrets(label);
    }
    findings.add(
      ContrastFinding(
        text: text,
        found: foundM?.group(1),
        required: needM?.group(1),
        fontSize: sizeM?.group(1),
        light: colors == null
            ? null
            : _hex(colors.group(1), colors.group(2), colors.group(3)),
        dark: colors == null
            ? null
            : _hex(colors.group(4), colors.group(5), colors.group(6)),
        rect: rectM?.group(1),
      ),
    );
  }
  return findings;
}

/// Строки журнала для провала проверки контраста: по одной строке `INFO` на замечание (не больше [maxEntries]) и счётчик.
/// Последней строкой в журнал идёт `FAIL`, поэтому итог запускателя показывает именно её.
List<String> contrastLogLines(
  String screen,
  String rule,
  String message, {
  bool hideTexts = false,
  int maxEntries = 12,
  int maxLength = 240,
}) {
  final findings = parseContrastFailure(message, hideTexts: hideTexts);
  final lines = <String>[];
  for (final f in findings.take(maxEntries)) {
    lines.add('INFO $screen: $rule: ${f.describe(maxLength: maxLength)}');
  }
  if (findings.length > maxEntries) {
    lines.add(
      'INFO $screen: $rule: и ещё ${findings.length - maxEntries} замечаний',
    );
  }
  final flat = hideTexts
      ? '(текст скрыт)'
      : maskSecrets(message.replaceAll(RegExp(r'\s+'), ' '));
  final first = findings.isEmpty
      ? 'сообщение не разобрано: ${flat.length > 120 ? flat.substring(0, 120) : flat}'
      : findings.first.describe(maxLength: 120);
  lines.add(
    'FAIL $screen: $rule: ${findings.length} замечаний, первое: $first',
  );
  return lines;
}
