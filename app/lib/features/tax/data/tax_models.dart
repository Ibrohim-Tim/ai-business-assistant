import '../../../core/format/calendar_date.dart';
import '../../../core/network/json_read.dart';

/// Налоговые режимы, которые считает сервер: «доходы минус расходы» и «доходы». Режим без расчёта сервер не присылает (блок «Налоги» скрыт),
/// а незнакомое значение читается как «доходы минус расходы»: прежний вид экрана.
const taxRegimeIncome = 'usn_income';
const taxRegimeIncomeExpense = 'usn_income_expense';

/// Метки суммы строки календаря: известна из учёта, оценка расчёта, суммы нет. Незнакомая метка читается как «суммы нет».
enum TaxAmountTag {
  known,
  estimate,
  unknown;

  static TaxAmountTag parse(Object? value) => switch (value) {
    'known' => known,
    'estimate' => estimate,
    _ => unknown,
  };
}

/// Статус периода года: закрыт, данные кончаются внутри периода или период ещё не начался. Незнакомый статус читается как «в процессе».
enum TaxPeriodStatus {
  closed,
  partial,
  future;

  static TaxPeriodStatus parse(Object? value) => switch (value) {
    'closed' => closed,
    'future' => future,
    _ => partial,
  };
}

class TaxPayment {
  TaxPayment.fromJson(Map<String, dynamic> json)
    : title = json['title'] as String,
      dueDate = _date(json['due_date'])!,
      amount = json['amount_kopecks'] as int?,
      tag = TaxAmountTag.parse(json['amount_tag']);

  final String title;
  final CalendarDate dueDate;
  final int? amount;
  final TaxAmountTag tag;
}

class TaxQuarter {
  TaxQuarter.fromJson(Map<String, dynamic> json)
    : key = json['key'] as String,
      label = json['label'] as String,
      status = TaxPeriodStatus.parse(json['status']),
      income = json['income_kopecks'] as int,
      incomeWithVat = json['income_with_vat_kopecks'] as int? ?? 0,
      vatInIncome = json['vat_in_income_kopecks'] as int? ?? 0,
      accepted = json['accepted_kopecks'] as int,
      base = json['base_kopecks'] as int,
      tax = json['tax_kopecks'] as int,
      minTax = json['min_tax_kopecks'] as int,
      toPay = json['to_pay_kopecks'] as int,
      increment = json['increment_kopecks'] as int,
      overpaid = json['overpaid_kopecks'] as int? ?? 0,
      minApplies = json['min_applies'] as bool;

  final String key;
  final String label;
  final TaxPeriodStatus status;

  /// Доход базы (у плательщика НДС без НДС); [incomeWithVat] — поступления как в учёте, [vatInIncome] — НДС, убранный из них (старый сервер: 0).
  final int income;
  final int incomeWithVat;
  final int vatInIncome;
  final int accepted;
  final int base;
  final int tax;
  final int minTax;
  final int toPay;
  final int increment;

  /// Излишек ранее исчисленных авансов над налогом периода: аванс тогда ноль (сервер считает, приложение не пересчитывает).
  final int overpaid;
  final bool minApplies;
}

class TaxOverview {
  TaxOverview.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      year = json['year'] as int,
      regime =
          (json['profile'] as Map<String, dynamic>)['regime'] as String? ??
          taxRegimeIncomeExpense,
      rateBps = (json['profile'] as Map<String, dynamic>)['rate_bps'] as int,
      minTaxBps =
          (json['profile'] as Map<String, dynamic>)['min_tax_bps'] as int,
      nextPayment = json['next_payment'] == null
          ? null
          : TaxPayment.fromJson(json['next_payment'] as Map<String, dynamic>),
      quarters = _list(json['quarters'], TaxQuarter.fromJson),
      yearEstimate = json['year_estimate_kopecks'] as int,
      yearMinApplies = json['year_min_tax_applies'] as bool,
      yearExtra = json['year_extra_kopecks'] as int,
      yearOverpaid = json['year_overpaid_kopecks'] as int? ?? 0,
      yearDueDate = _date(json['year_due_date']),
      paidNote = json['paid_note'] as String? ?? '',
      disclaimer = json['disclaimer'] as String,
      message = json['message'] as String?;

  final CalendarDate? asOf;
  final int year;
  final String regime;
  final int rateBps;
  final int minTaxBps;
  final TaxPayment? nextPayment;
  final List<TaxQuarter> quarters;
  final int yearEstimate;
  final bool yearMinApplies;
  final int yearExtra;
  final int yearOverpaid;
  final CalendarDate? yearDueDate;
  final String paidNote;
  final String disclaimer;
  final String? message;
}

extension TaxOverviewRegime on TaxOverview {
  /// «Доходы»: расходы налог не уменьшают, минимального налога нет.
  bool get incomeOnly => regime == taxRegimeIncome;
}

class TaxLine {
  TaxLine.fromJson(Map<String, dynamic> json)
    : category = json['category'] as String,
      amount = json['amount_kopecks'] as int;

  final String category;
  final int amount;
}

class TaxUsn {
  TaxUsn.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      regime = json['regime'] as String? ?? taxRegimeIncomeExpense,
      period = json['period'] as String,
      label = json['label'] as String? ?? '',
      year = json['year'] as int? ?? 0,
      from = _date(json['from']),
      to = _date(json['to']),
      partial = json['partial'] as bool? ?? false,
      income = json['income_kopecks'] as int,
      incomeWithVat = json['income_with_vat_kopecks'] as int? ?? 0,
      vatInIncome = json['vat_in_income_kopecks'] as int? ?? 0,
      expenses = json['expenses_kopecks'] as int,
      accepted = json['accepted_kopecks'] as int,
      base = json['base_kopecks'] as int,
      tax = json['tax_kopecks'] as int,
      minTax = json['min_tax_kopecks'] as int,
      toPay = json['to_pay_kopecks'] as int,
      minApplies = json['min_applies'] as bool,
      increment = json['increment_kopecks'] as int,
      overpaid = json['overpaid_kopecks'] as int? ?? 0,
      paidNote = json['paid_note'] as String? ?? '',
      included = _list(json['included'], TaxLine.fromJson),
      excluded = _list(json['excluded'], TaxLine.fromJson),
      rateBps = json['rate_bps'] as int,
      minTaxBps = json['min_tax_bps'] as int,
      disclaimer = json['disclaimer'] as String,
      message = json['message'] as String?;

  final CalendarDate? asOf;
  final String regime;
  final String period;
  final String label;
  final int year;
  final CalendarDate? from;
  final CalendarDate? to;
  final bool partial;

  /// Доход базы без НДС плательщика НДС; [incomeWithVat] и [vatInIncome] показывают его «до и после НДС» (старый сервер: 0).
  final int income;
  final int incomeWithVat;
  final int vatInIncome;
  final int expenses;
  final int accepted;
  final int base;
  final int tax;
  final int minTax;
  final int toPay;
  final bool minApplies;
  final int increment;
  final int overpaid;
  final String paidNote;
  final List<TaxLine> included;
  final List<TaxLine> excluded;
  final int rateBps;
  final int minTaxBps;
  final String disclaimer;
  final String? message;
}

extension TaxUsnRegime on TaxUsn {
  /// «Доходы»: расходы налог не уменьшают, минимального налога нет.
  bool get incomeOnly => regime == taxRegimeIncome;
}

class TaxCalendarItem {
  TaxCalendarItem.fromJson(Map<String, dynamic> json)
    : title = json['title'] as String,
      dueDate = _date(json['due_date'])!,
      isPayment = json['kind'] == 'payment',
      amount = json['amount_kopecks'] as int?,
      tag = TaxAmountTag.parse(json['amount_tag']),
      daysUntilDue = json['days_until_due'] as int;

  final String title;
  final CalendarDate dueDate;
  final bool isPayment;
  final int? amount;
  final TaxAmountTag tag;
  final int daysUntilDue;
}

class TaxCalendar {
  TaxCalendar.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      to = _date(json['to']),
      items = _list(json['items'], TaxCalendarItem.fromJson),
      disclaimer = json['disclaimer'] as String,
      message = json['message'] as String?;

  final CalendarDate? asOf;
  final CalendarDate? to;
  final List<TaxCalendarItem> items;
  final String disclaimer;
  final String? message;
}

/// Разбор «по приведению»: плохое значение даёт ошибку приведения или FormatException (cubit читает их как «ответ повреждён»).
CalendarDate? _date(Object? value) => castDate(value);

List<T> _list<T>(Object? value, T Function(Map<String, dynamic>) parse) =>
    castList(value, parse);
