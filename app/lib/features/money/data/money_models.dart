import '../../../core/format/calendar_date.dart';
import '../../../core/network/json_read.dart';

class ForecastPoint {
  ForecastPoint.fromJson(Map<String, dynamic> json)
    : date = _date(json['date'])!,
      balance = json['balance_kopecks'] as int;

  final CalendarDate date;
  final int balance;
}

class ForecastScenario {
  ForecastScenario.fromJson(Map<String, dynamic> json)
    : key = json['key'] as String,
      label = json['label'] as String,
      multiplier = (json['multiplier'] as num).toDouble(),
      series = _list(json['series'], ForecastPoint.fromJson),
      minBalance = json['min_balance_kopecks'] as int,
      minDate = _date(json['min_balance_date'])!,
      firstNegativeDate = _date(json['first_negative_date']),
      dailyIncome = json['income_daily_kopecks'] as int?,
      income = json['income_total'] as int?,
      outflow = json['outflow_total'] as int,
      taxes = json['tax_total'] as int;

  final String key;
  final String label;
  final double multiplier;
  final List<ForecastPoint> series;
  final int minBalance;
  final CalendarDate minDate;
  final CalendarDate? firstNegativeDate;
  final int? dailyIncome;
  final int? income;
  final int outflow;
  final int taxes;
  int get endBalance => series.last.balance;
}

class ForecastEvent {
  ForecastEvent.fromJson(Map<String, dynamic> json)
    : date = _date(json['date'])!,
      kind = json['kind'] as String,
      label = json['label'] as String,
      amount = json['amount_kopecks'] as int,
      estimated = json['estimated'] as bool;

  final CalendarDate date;
  final String kind;
  final String label;
  final int amount;
  final bool estimated;
}

/// Вывод сервера по нижней границе прогноза: `enough` (денег хватает, [amount] — минимум и [date] — его день), `gap` (разрыв в
/// ожидаемом сценарии), `gap_cautious` (только в осторожном) или `unreliable` (прогноз ненадёжен по проверке на прошлых месяцах, вместо
/// «денег хватает»); у обоих разрывов [date] — первый день минуса, [amount] — низшая точка.
class ForecastVerdict {
  ForecastVerdict.fromJson(Map<String, dynamic> json)
    : kind = json['kind'] as String,
      date = _date(json['date'])!,
      amount = json['amount_kopecks'] as int,
      text = json['text'] as String,
      minDate = _date(json['min_date']) ?? _date(json['date'])!,
      headline = json['headline'] as String? ?? '',
      detail = json['detail'] as String? ?? '',
      reason = json['reason'] as String? ?? '';

  final String kind;
  final CalendarDate date;
  final int amount;

  /// День самого низкого остатка (у разрыва [date] — первый день минуса).
  final CalendarDate minDate;

  /// Слова плашки «Деньги на счёте», собранные сервером: заголовок (пуст, когда разрыва нет), подробность с датой и суммой и причина
  /// (пуста, если дело не в просрочке). Экран ничего не додумывает: причина считается из данных на сервере.
  final String headline;
  final String detail;
  final String reason;

  /// Предложение вердикта слово в слово: его же называют карточка «Обзора» и чат, поэтому дата и сумма везде одни.
  final String text;
}

class MoneyForecast {
  MoneyForecast.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      horizon = json['horizon'] as int,
      balance = json['balance_kopecks'] as int?,
      change = json['change_30d_kopecks'] as int?,
      withdrawals = json['withdrawals_30d'] as int?,
      runway = json['runway_days'] as int?,
      scenarios = _list(json['scenarios'], ForecastScenario.fromJson),
      verdict = json['verdict'] == null
          ? null
          : ForecastVerdict.fromJson(json['verdict'] as Map<String, dynamic>),
      history = _list(json['history'], ForecastPoint.fromJson),
      receiptsWindow = json['receipts_window_kopecks'] as int?,
      events = _list(json['events'], ForecastEvent.fromJson),
      included = _strings(json['included']),
      excluded = _strings(json['excluded']),
      disclaimer = json['disclaimer'] as String,
      message = json['message'] as String? {
    if (asOf != null &&
        (balance == null ||
            verdict == null ||
            scenarios.length != 3 ||
            scenarios[0].key != 'conservative' ||
            scenarios[1].key != 'expected' ||
            scenarios[2].key != 'optimistic' ||
            scenarios.any((s) => s.series.length != horizon + 1))) {
      throw const FormatException('Некорректный ряд прогноза');
    }
  }

  final CalendarDate? asOf;
  final int horizon;
  final int? balance;
  final int? change;
  final int? withdrawals;
  final int? runway;
  final List<ForecastScenario> scenarios;
  final ForecastVerdict? verdict;

  /// Остаток по дням до даты данных (серая линия слева), от старых к новым; может быть пустым.
  final List<ForecastPoint> history;

  /// Поступления на счета за последние 28 дней: основа среднего в день; `null`, если окно неполное.
  final int? receiptsWindow;
  final List<ForecastEvent> events;
  final List<String> included;
  final List<String> excluded;
  final String disclaimer;
  final String? message;

  CalendarDate? get firstNegativeDate {
    final dates =
        scenarios
            .map((s) => s.firstNegativeDate)
            .whereType<CalendarDate>()
            .toList()
          ..sort((a, b) => a.sortKey.compareTo(b.sortKey));
    return dates.firstOrNull;
  }
}

class MoneyFlow {
  MoneyFlow.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      from = _date((json['period'] as Map<String, dynamic>?)?['from']),
      to = _date((json['period'] as Map<String, dynamic>?)?['to']),
      partial =
          (json['period'] as Map<String, dynamic>?)?['partial'] as bool? ??
          false,
      opening = json['opening_kopecks'] as int?,
      closing = json['closing_kopecks'] as int?,
      receipts = json['receipts_kopecks'] as int?,
      payments = json['payments_kopecks'] as int?,
      income = json['income_kopecks'] as int?,
      expenses = json['expense_kopecks'] as int?,
      withdrawals = json['withdrawals_kopecks'] as int?,
      change = json['change_kopecks'] as int?,
      profit = json['profit_kopecks'] as int?,
      other = json['other_movements_kopecks'] as int?,
      cardTransit = json['card_transit_kopecks'] as int?,
      cash = json['cash_growth_kopecks'] as int?,
      unexplained = json['unexplained_kopecks'] as int?,
      receivables = json['receivables_kopecks'] as int?,
      payables = json['payables_kopecks'] as int?,
      message = json['message'] as String?;

  final CalendarDate? asOf;
  final CalendarDate? from;
  final CalendarDate? to;
  final bool partial;
  final int? opening,
      closing,
      receipts,
      payments,
      income,
      expenses,
      withdrawals,
      change,
      profit,
      other,
      /// Оплаты картами, ещё не поступившие на расчётный счёт (изменение «денег в пути» за период); `null` у старого ответа сервера.
      cardTransit,
      cash,
      unexplained,
      receivables,
      payables;
  final String? message;
}

/// Разбор «по приведению»: плохое значение даёт ошибку приведения или FormatException (cubit читает их как «ответ повреждён»).
CalendarDate? _date(Object? value) => castDate(value);

List<T> _list<T>(Object? value, T Function(Map<String, dynamic>) parse) =>
    castList(value, parse);

List<String> _strings(Object? value) =>
    (value as List<dynamic>? ?? const []).cast<String>();
