import 'dart:math' as math;

import 'package:flutter/animation.dart' show Curves;

// Набор цифр плитки от нуля до строки сервера. Строки приходят готовыми, по-русски («1 234 567 ₽», «2,4 млн ₽», «−15 %», «+12,5 %»):
// приложение их не форматирует заново, а лишь набирает первое число в строке с теми же знаками после запятой, тем же разделителем
// разрядов и с тем же знаком и суффиксом. Последний кадр равен строке сервера побайтно; если число не разобрать, строка показывается
// как есть с первого кадра.

/// Разобранная строка: что до числа, само число, что после.
class CountUpTemplate {
  const CountUpTemplate._({
    required this.prefix,
    required this.suffix,
    required this.value,
    required this.decimals,
    required this.groupSeparator,
    required this.decimalSeparator,
    required this.source,
  });

  final String prefix;
  final String suffix;
  final double value;
  final int decimals;

  /// Разделитель разрядов в исходной строке (пустая, если в ней разрядов не разделяют).
  final String groupSeparator;
  final String decimalSeparator;
  final String source;

  static final RegExp _number = RegExp(
    '(\\d{1,3}(?:[\\u00a0\\u202f\\u2009 ]\\d{3})+|\\d+)([,.]\\d+)?',
  );

  /// `null`, если в строке нет числа.
  static CountUpTemplate? parse(String source) {
    final m = _number.firstMatch(source);
    if (m == null) return null;
    final integer = m.group(1)!;
    final fraction = m.group(2);
    final sepMatch = RegExp('[\\u00a0\\u202f\\u2009 ]').firstMatch(integer);
    final digits = integer.replaceAll(RegExp('[\\u00a0\\u202f\\u2009 ]'), '');
    final decimals = fraction == null ? 0 : fraction.length - 1;
    final value = double.tryParse(
      fraction == null ? digits : '$digits.${fraction.substring(1)}',
    );
    if (value == null) return null;
    return CountUpTemplate._(
      prefix: source.substring(0, m.start),
      suffix: source.substring(m.end),
      value: value,
      decimals: decimals,
      groupSeparator: sepMatch?.group(0) ?? '',
      decimalSeparator: fraction == null ? ',' : fraction.substring(0, 1),
      source: source,
    );
  }

  /// Строка на доле [progress] (0…1): число растёт по кубической кривой замедления; на 1 ровно строка сервера.
  String at(double progress) {
    if (progress >= 1) return source;
    final eased = Curves.easeOutCubic.transform(progress.clamp(0.0, 1.0));
    final scale = math.pow(10, decimals).toDouble();
    final shown = (value * eased * scale).floorToDouble() / scale;
    return '$prefix${_format(shown)}$suffix';
  }

  /// Строка на доле [t] (0…1) перехода от уже показанной [from] к новой [to] (значение плитки обновилось): число плавно идёт от
  /// прежнего к новому в оформлении [to]; на 1 ровно [to], на 0 ровно [from]. Если одна из строк не разбирается или у них разные
  /// знак и суффикс (число было в другой единице), переход без промежуточных чисел: [from] до половины, потом [to].
  static String between(String from, String to, double t) {
    if (t >= 1 || from == to) return to;
    if (t <= 0) return from;
    final a = parse(from);
    final b = parse(to);
    if (a == null ||
        b == null ||
        a.prefix != b.prefix ||
        a.suffix != b.suffix) {
      return t < 0.5 ? from : to;
    }
    final eased = Curves.easeOutCubic.transform(t);
    final scale = math.pow(10, b.decimals).toDouble();
    final shown =
        ((a.value + (b.value - a.value) * eased) * scale).floorToDouble() /
        scale;
    return '${b.prefix}${b._format(shown)}${b.suffix}';
  }

  String _format(double v) {
    final fixed = v.toStringAsFixed(decimals);
    final parts = fixed.split('.');
    var integer = parts[0];
    if (groupSeparator.isNotEmpty) {
      final buffer = StringBuffer();
      for (var i = 0; i < integer.length; i++) {
        if (i > 0 && (integer.length - i) % 3 == 0) {
          buffer.write(groupSeparator);
        }
        buffer.write(integer[i]);
      }
      integer = buffer.toString();
    }
    return decimals == 0 ? integer : '$integer$decimalSeparator${parts[1]}';
  }
}

/// Строка [source] на доле [progress]; не разбирается — как есть.
String countUpText(String source, double progress) {
  final template = CountUpTemplate.parse(source);
  return template == null ? source : template.at(progress);
}
