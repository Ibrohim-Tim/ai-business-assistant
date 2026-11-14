import 'package:equatable/equatable.dart';

import '../../../core/format/calendar_date.dart';
import '../../../core/network/api_error.dart';

/// Итог расчёта карточки (`status` в `GET /v1/assistant/daily-insight`). Список закрытый, но клиент
/// переживает новое значение: оно разбирается как [unknown] и показывается нейтрально.
enum InsightStatus {
  /// Есть находка (карточка с отклонением).
  flag,

  /// Флагов нет и проверено ВСЁ применимое.
  allClear,

  /// Флагов нет, но часть правил не проверялась. Это НЕ «всё в порядке»: текст говорит только о
  /// проверенном и называет, что не проверялось.
  inconclusive,

  /// Синхронизация ещё не прошла.
  noData,

  /// Значение, которого клиент не знает.
  unknown,
}

/// Правило выбранного флага (`rule` в `GET /v1/assistant/daily-insight`). Список закрытый; пустая строка (флага нет), отсутствующий
/// ключ, не строка и любое незнакомое значение разбираются как [unknown]: карточка остаётся, перехода из неё нет.
enum InsightRule {
  receivableOverdue('receivable_overdue'),
  cashGap30d('cash_gap_30d'),
  runway('runway'),
  profitDecline('profit_decline'),
  categoryChange('category_change'),

  /// Сезонное предупреждение (прогноз): подробностей в «Графиках» у него нет.
  seasonalOutlook('seasonal_outlook'),

  /// Пусто, незнакомое значение или нечитаемое поле.
  unknown('');

  const InsightRule(this.wire);

  /// Значение в ответе сервера.
  final String wire;

  static InsightRule parse(Object? value) {
    if (value is! String) return unknown;
    for (final rule in values) {
      if (rule != unknown && rule.wire == value) return rule;
    }
    return unknown;
  }
}

/// Оформление карточки. Выводится из `status` и `variant` так, чтобы «спокойно» нельзя было получить,
/// если проверено не всё, а тревога сервера не терялась ни при каком `status` (см. [InsightCard.fromJson]).
enum InsightVariant { alert, calm, info }

/// Карточка «Обзора»: готовые тексты сервера, клиент ничего не пересчитывает.
///
/// `rule` разбирается терпимо ([InsightRule.parse]) и нужен для перехода в подробности; `tone` и `source` пока не разбираются:
/// экран их не использует.
///
/// `others` — готовые тексты остальных флагов в порядке приоритета, голые строки: вида и тона у отдельной строки
/// нет. Каждая строка — отклонение или прогноз, поэтому список показывается при любых `status` и `variant`.
/// Разбор терпимый: повреждённый `others` не роняет карточку (главная тревога остаётся), а выставляет
/// [othersUnreadable], чтобы экран честно сказал, что часть замечаний не показана.
class InsightCard extends Equatable {
  const InsightCard({
    required this.status,
    required this.variant,
    required this.main,
    required this.notes,
    required this.asOf,
    this.rule = InsightRule.unknown,
    this.others = const [],
    this.othersUnreadable = false,
  });

  final InsightStatus status;
  final InsightVariant variant;

  /// Правило выбранного флага; [InsightRule.unknown], если сервер его не прислал или клиент его не знает.
  final InsightRule rule;

  /// Главное предложение карточки (для `inconclusive` в нём же «Не проверялось: …»).
  final String main;

  /// Оговорки: что не учтено, пометка прогноза.
  final List<String> notes;

  /// Дата данных. `null` у [InsightStatus.noData] и у `flag`, `inconclusive` и неизвестного статуса, если сервер даты
  /// не прислал: такая карточка показывается без даты. У [InsightStatus.allClear] даты не бывает только в
  /// повреждённом ответе (спокойное «всё в порядке» без даты разбор отвергает).
  final CalendarDate? asOf;

  /// Тексты остальных флагов, порядок сервера; пустые строки отброшены.
  final List<String> others;

  /// В `others` было то, что приложение не смогло прочитать (нет ключа, `null`, не список, не строка).
  final bool othersUnreadable;

  /// Данных ещё нет: показывается пустое состояние, а не «всё хорошо».
  bool get isEmpty => status == InsightStatus.noData;

  /// Экран рисует вместо карточки пустое состояние «данных ещё нет»: только при [InsightStatus.noData]. Тревога
  /// сервера (`variant == alert`), любой непустой `others` и нечитаемый `others` в пустое состояние не уходят:
  /// их текст показывается карточкой, без даты. Остальные статусы без даты (`flag`, `inconclusive`, неизвестный)
  /// тоже показываются карточкой без даты.
  bool get showsAsEmpty =>
      isEmpty &&
      variant != InsightVariant.alert &&
      others.isEmpty &&
      !othersUnreadable;

  /// Проверено всё применимое. Только при [InsightStatus.allClear]: неполная проверка и неизвестный
  /// статус за полную не выдаются.
  bool get isFullyChecked => status == InsightStatus.allClear;

  @override
  List<Object?> get props => [
    status,
    variant,
    main,
    notes,
    asOf,
    rule,
    others,
    othersUnreadable,
  ];

  factory InsightCard.fromJson(Map<String, dynamic> json) {
    final status = switch (_requireString(json, 'status')) {
      'flag' => InsightStatus.flag,
      'all_clear' => InsightStatus.allClear,
      'inconclusive' => InsightStatus.inconclusive,
      'no_data' => InsightStatus.noData,
      _ => InsightStatus.unknown,
    };
    final rawVariant = _requireString(json, 'variant');
    final main = _requireString(json, 'main');
    if (main.trim().isEmpty) throw const ApiBadResponse();
    final notes = _requireStrings(json, 'notes');
    final asOf = _requireDateOrNull(json, 'as_of');
    final (others, othersUnreadable) = _readOthers(json['others']);

    // «Нет данных» не бывает с датой, а спокойное «всё в порядке» — без неё: расхождение — повреждённый ответ, а не
    // повод угадывать. Остальные статусы без даты принимаются и показываются карточкой без даты: нельзя прятать
    // тревогу и остальные флаги из-за отсутствующей подписи.
    if (status == InsightStatus.noData && asOf != null) {
      throw const ApiBadResponse();
    }
    if (status == InsightStatus.allClear && asOf == null) {
      throw const ApiBadResponse();
    }

    // Тревога не занижается: flag всегда alert, а variant=alert от сервера показывается при любом status
    // (в том числе неизвестном и inconclusive). Спокойствие не завышается: calm только при all_clear И
    // variant=calm. Остальное нейтрально.
    final variant = switch (status) {
      InsightStatus.flag => InsightVariant.alert,
      _ when rawVariant == 'alert' => InsightVariant.alert,
      InsightStatus.allClear when rawVariant == 'calm' => InsightVariant.calm,
      _ => InsightVariant.info,
    };

    return InsightCard(
      status: status,
      variant: variant,
      main: main,
      notes: notes,
      asOf: asOf,
      rule: InsightRule.parse(json['rule']),
      others: others,
      othersUnreadable: othersUnreadable,
    );
  }
}

/// Остаток денег (`GET /v1/reports/balance`): последний снимок и изменение за 30 дней.
///
/// Пока снимков нет, `as_of == null`, а сервер присылает `balance_kopecks: 0`. Нулевой остаток от
/// отсутствия данных клиент отличает по [hasData]; при [hasData] == false суммы `null`, показать
/// «0 ₽» нечем. График (`history`) пока не разбирается.
class BalanceSummary extends Equatable {
  const BalanceSummary.noData()
    : asOf = null,
      balanceKopecks = null,
      change30dKopecks = null;

  const BalanceSummary({
    required CalendarDate this.asOf,
    required int this.balanceKopecks,
    this.change30dKopecks,
  });

  final CalendarDate? asOf;
  final int? balanceKopecks;

  /// Изменение к остатку ровно 30 дней назад; `null`, если снимка за ту дату нет.
  final int? change30dKopecks;

  bool get hasData => asOf != null;

  @override
  List<Object?> get props => [asOf, balanceKopecks, change30dKopecks];

  factory BalanceSummary.fromJson(Map<String, dynamic> json) {
    final asOf = _requireDateOrNull(json, 'as_of');
    final balance = json['balance_kopecks'];
    if (balance is! int) throw const ApiBadResponse();
    final change = json['change_30d_kopecks'];
    if (change != null && change is! int) throw const ApiBadResponse();

    if (asOf == null) {
      // Данных нет: сервер шлёт 0 и null; любое другое сочетание — повреждённый ответ.
      if (balance != 0 || change != null) throw const ApiBadResponse();
      return const BalanceSummary.noData();
    }
    return BalanceSummary(
      asOf: asOf,
      balanceKopecks: balance,
      change30dKopecks: change as int?,
    );
  }
}

String _requireString(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String) throw const ApiBadResponse();
  return value;
}

/// Список строк; пустые и пробельные элементы отбрасываются, чтобы не рисовать пустых абзацев.
List<String> _requireStrings(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! List) throw const ApiBadResponse();
  final out = <String>[];
  for (final item in value) {
    if (item is! String) throw const ApiBadResponse();
    if (item.trim().isNotEmpty) out.add(item);
  }
  return List.unmodifiable(out);
}

/// Терпимый разбор `others`: пустые и пробельные строки отбрасываются без следа, всё, чего приложение не поняло
/// (ключа нет, `null`, не список, не строка), даёт `unreadable`, но не ошибку: иначе вместе с `others` пропала бы и
/// главная карточка.
(List<String>, bool) _readOthers(Object? value) {
  if (value is! List) return (const [], true);
  final out = <String>[];
  var unreadable = false;
  for (final item in value) {
    if (item is! String) {
      unreadable = true;
    } else if (item.trim().isNotEmpty) {
      out.add(item);
    }
  }
  return (List.unmodifiable(out), unreadable);
}

/// Ключ обязан быть: `null` — это «данных нет», а отсутствующий ключ — повреждённый ответ.
CalendarDate? _requireDateOrNull(Map<String, dynamic> json, String key) {
  if (!json.containsKey(key)) throw const ApiBadResponse();
  final value = json[key];
  if (value == null) return null;
  if (value is! String) throw const ApiBadResponse();
  final date = CalendarDate.tryParse(value);
  if (date == null) throw const ApiBadResponse();
  return date;
}
