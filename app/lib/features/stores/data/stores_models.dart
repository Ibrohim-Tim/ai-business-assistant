import '../../../core/format/calendar_date.dart';
import '../../../core/network/json_read.dart';

/// Метка происхождения данных: разбивка по магазинам, отделам и сотрудникам тестовая (настоящие суммы клиента поделены правилами,
/// названия и ФИО выдуманы). Незнакомое значение читается как тестовое: безопаснее показать метку, чем скрыть.
const String testOrigin = 'test';

/// Способ получения выручки магазинов (`method`): «sales» — из продаж баз магазинов, расходов, прибыли, отделов и сотрудников по магазинам нет;
/// всё остальное, в том числе незнакомое и отсутствующее значение, читается как разбивка правилом (с расходами и меткой «тест»).
const String salesMethod = 'sales';

bool _isSales(Object? value) => value == salesMethod;

class StoreInfo {
  StoreInfo.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      code = json['code'] as String,
      name = json['name'] as String,
      address = json['address'] as String? ?? '',
      areaM2 = json['area_m2'] as int,
      openedOn = _date(json['opened_on'])!,
      closedOn = _date(json['closed_on']),
      origin = json['origin'] as String? ?? testOrigin;

  final String id;
  final String code;
  final String name;
  final String address;
  final int areaM2;
  final CalendarDate openedOn;
  final CalendarDate? closedOn;
  final String origin;

  bool get isClosed => closedOn != null;
}

class DepartmentInfo {
  DepartmentInfo.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      kind = json['kind'] as String,
      name = json['name'] as String,
      storeId = json['store_id'] as String?;

  final String id;
  final String kind;
  final String name;
  final String? storeId;
}

/// Справочники клиента (`GET /v1/dimensions`): у клиента без разбивки [hasSplit] ложно, списки пусты, блоки «Магазины» и «Сотрудники» не показываются.
class Dimensions {
  Dimensions.fromJson(Map<String, dynamic> json)
    : hasSplit = json['has_split'] as bool? ?? false,
      salesBased = _isSales(json['method']),
      hasStaff = json['has_staff'] as bool? ?? false,
      stores = _list(json['stores'], StoreInfo.fromJson),
      departments = _list(json['departments'], DepartmentInfo.fromJson);

  const Dimensions.empty()
    : hasSplit = false,
      salesBased = false,
      hasStaff = false,
      stores = const [],
      departments = const [];

  final bool hasSplit;

  /// Выручка магазинов из продаж баз: экран «Сотрудники» и расходы по магазинам не показываются.
  final bool salesBased;

  /// Есть штат: строка «Сотрудники» в «Ещё» видна (данные по сотрудникам, зарплата в учёте или отметка в профиле), магазины не нужны.
  final bool hasStaff;
  final List<StoreInfo> stores;
  final List<DepartmentInfo> departments;

  /// Выбирать есть из чего: две и больше магазинов. С одним магазином плашка выбора не нужна.
  bool get hasChoice => hasSplit && stores.length > 1;

  StoreInfo? store(String? id) {
    for (final s in stores) {
      if (s.id == id) return s;
    }
    return null;
  }
}

/// Находка по строкам продаж: вид, число строк и сумма. Незнакомый вид показывается общей строкой (сервер может добавить новые).
class MarginFinding {
  MarginFinding.fromJson(Map<String, dynamic> json)
    : kind = json['kind'] as String? ?? '',
      lines = json['lines'] as int? ?? 0,
      amount = json['amount_kopecks'] as int? ?? 0;

  /// Себестоимость строк выше их цены: строки в марже, сумма это превышение.
  static const String costAbovePrice = 'cost_above_price';

  /// Себестоимость в несколько раз выше цены: строки не в марже, сумма это их себестоимость.
  static const String costProbableError = 'cost_probable_error';

  final String kind;
  final int lines;
  final int amount;
}

/// Валовая прибыль за период (магазина, набора магазинов или месяца). Проценты считает сервер (сотые доли процента), `null`, когда
/// базы для процента нет; приложение ничего не пересчитывает. Выручка без себестоимости и выручка вероятных ошибок в прибыль не входят.
class MarginView {
  MarginView.fromJson(Map<String, dynamic> json)
    : revenueCosted = json['revenue_costed_kopecks'] as int? ?? 0,
      cost = json['cost_kopecks'] as int? ?? 0,
      grossProfit = json['gross_profit_kopecks'] as int? ?? 0,
      marginBps = json['margin_bps'] as int?,
      markupBps = json['markup_bps'] as int?,
      noCostRevenue = json['no_cost_revenue_kopecks'] as int? ?? 0,
      suspectRevenue = json['suspect_revenue_kopecks'] as int? ?? 0,
      findings = _list(json['findings'], MarginFinding.fromJson),
      from = _date(json['from']),
      to = _date(json['to']);

  final int revenueCosted;
  final int cost;
  final int grossProfit;
  final int? marginBps;
  final int? markupBps;
  final int noCostRevenue;
  final int suspectRevenue;
  final List<MarginFinding> findings;

  /// Покрытие: первый и последний день, за которые есть продажи с себестоимостью (у месяца не заданы).
  final CalendarDate? from;
  final CalendarDate? to;
}

class MarginMonth {
  MarginMonth.fromJson(Map<String, dynamic> json)
    : month = json['month'] as String,
      view = MarginView.fromJson(json);

  /// «2026-03».
  final String month;
  final MarginView view;
}

MarginView? _margin(Object? value) =>
    value == null ? null : MarginView.fromJson(value as Map<String, dynamic>);

/// Выручка магазина по кассе ОФД за период (смены связанных касс). Суммы и подписи приходят с сервера; число чеков и смен на экран не выводится.
class RegisterView {
  RegisterView.fromJson(Map<String, dynamic> json)
    : cash = json['cash_kopecks'] as int? ?? 0,
      card = json['card_kopecks'] as int? ?? 0,
      total = json['total_kopecks'] as int? ?? 0,
      dataUntil = _date(json['data_until']),
      salesMissing = json['sales_missing'] as bool? ?? false;

  final int cash;
  final int card;
  final int total;

  /// Последний день смен, если он раньше конца периода («данные кассы до …»).
  final CalendarDate? dataUntil;

  /// В периоде есть выручка по кассе, а товарных продаж магазина нет: прибыль не считается.
  final bool salesMissing;
}

/// Выручка по кассе у показанных магазинов (итог списка).
class RegisterTotals {
  RegisterTotals.fromJson(Map<String, dynamic> json)
    : cash = json['cash_kopecks'] as int? ?? 0,
      card = json['card_kopecks'] as int? ?? 0,
      total = json['total_kopecks'] as int? ?? 0;

  final int cash;
  final int card;
  final int total;
}

/// Выручка магазина по кассе за месяц.
class RegisterMonth {
  RegisterMonth.fromJson(Map<String, dynamic> json)
    : month = json['month'] as String,
      cash = json['cash_kopecks'] as int? ?? 0,
      card = json['card_kopecks'] as int? ?? 0,
      total = json['total_kopecks'] as int? ?? 0,
      salesMissing = json['sales_missing'] as bool? ?? false;

  /// «2026-07».
  final String month;
  final int cash;
  final int card;
  final int total;

  /// У магазина за этот месяц нет загруженных товарных продаж.
  final bool salesMissing;
}

RegisterView? _register(Object? value) =>
    value == null ? null : RegisterView.fromJson(value as Map<String, dynamic>);

class StoreRow {
  StoreRow.fromJson(Map<String, dynamic> json)
    : info = StoreInfo.fromJson(json),
      revenue = json['revenue_kopecks'] as int,
      expenses = json['expenses_kopecks'] as int,
      profit = json['profit_kopecks'] as int,
      employees = json['employees'] as int,
      margin = _margin(json['margin']),
      dataUntil = _date(json['data_until']),
      register = _register(json['register']);

  final StoreInfo info;
  final int revenue;
  final int expenses;
  final int profit;
  final int employees;

  /// Валовая прибыль магазина за период; `null`, если продаж с себестоимостью в периоде нет.
  final MarginView? margin;

  /// Последний день загруженных продаж, если он раньше конца периода («данные до …»); `null`, когда данные доходят до конца периода.
  final CalendarDate? dataUntil;

  /// Выручка по кассе ОФД за период; `null`, если смен в периоде нет или связь кассы с магазином не подтверждена.
  final RegisterView? register;
}

class MonthPart {
  MonthPart.fromJson(Map<String, dynamic> json)
    : storeId = json['store_id'] as String,
      revenue = json['revenue_kopecks'] as int,
      register = json['register_kopecks'] as int? ?? 0;

  final String storeId;
  final int revenue;

  /// Выручка по кассе ОФД за месяц (ноль, если смен нет).
  final int register;
}

class StoreMonth {
  StoreMonth.fromJson(Map<String, dynamic> json)
    : month = json['month'] as String,
      parts = _list(json['by_store'], MonthPart.fromJson);

  final String month;
  final List<MonthPart> parts;
}

class StoresOverview {
  StoresOverview.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      hasSplit = json['has_split'] as bool? ?? false,
      salesBased = _isSales(json['method']),
      period = json['period'] as String? ?? '',
      label = json['label'] as String? ?? '',
      from = _date(json['from']),
      to = _date(json['to']),
      partial = json['partial'] as bool? ?? false,
      stores = _list(json['stores'], StoreRow.fromJson),
      months = _list(json['months'], StoreMonth.fromJson),
      shared = json['shared_expenses_kopecks'] as int? ?? 0,
      totalRevenue =
          (json['total'] as Map<String, dynamic>?)?['revenue_kopecks']
              as int? ??
          0,
      totalExpenses =
          (json['total'] as Map<String, dynamic>?)?['expenses_kopecks']
              as int? ??
          0,
      totalProfit =
          (json['total'] as Map<String, dynamic>?)?['profit_kopecks'] as int? ??
          0,
      filtered = json['filtered'] as bool? ?? false,
      margin = _margin(json['margin']),
      register = json['register'] == null
          ? null
          : RegisterTotals.fromJson(json['register'] as Map<String, dynamic>),
      message = json['message'] as String?;

  final CalendarDate? asOf;
  final bool hasSplit;

  /// Выручка из продаж баз магазинов: расходы, прибыль, склад и офис, сотрудники не показываются, сверху подпись способа.
  final bool salesBased;
  final String period;
  final String label;
  final CalendarDate? from;
  final CalendarDate? to;
  final bool partial;
  final List<StoreRow> stores;
  final List<StoreMonth> months;
  final int shared;
  final int totalRevenue;
  final int totalExpenses;
  final int totalProfit;
  final bool filtered;

  /// Валовая прибыль выбранного набора магазинов; `null`: данных о себестоимости нет, блок скрыт.
  final MarginView? margin;

  /// Выручка по кассе ОФД у показанных магазинов; `null`: смен в периоде нет.
  final RegisterTotals? register;
  final String? message;
}

class StoreCategory {
  StoreCategory.fromJson(Map<String, dynamic> json)
    : category = json['category'] as String,
      amount = json['amount_kopecks'] as int,
      shareBps = json['share_bps'] as int;

  final String category;
  final int amount;
  final int shareBps;
}

class StoreCard {
  StoreCard.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      store = json['store'] == null
          ? null
          : StoreInfo.fromJson(json['store'] as Map<String, dynamic>),
      label = json['label'] as String? ?? '',
      salesBased = _isSales(json['method']),
      dataUntil = _date(json['data_until']),
      partial = json['partial'] as bool? ?? false,
      revenue = json['revenue_kopecks'] as int? ?? 0,
      expenses = json['expenses_kopecks'] as int? ?? 0,
      profit = json['profit_kopecks'] as int? ?? 0,
      employees = json['employees'] as int? ?? 0,
      margin = _margin(json['margin']),
      marginMonths = _list(json['margin_months'], MarginMonth.fromJson),
      register = _register(json['register']),
      registerMonths = _list(json['register_months'], RegisterMonth.fromJson),
      categories = _list(json['categories'], StoreCategory.fromJson),
      perM2 = _compare(json, 'revenue_per_m2_kopecks'),
      avgPerM2 = _compare(json, 'avg_revenue_per_m2_kopecks'),
      perEmployee = _compare(json, 'revenue_per_employee_kopecks'),
      avgPerEmployee = _compare(json, 'avg_revenue_per_employee_kopecks'),
      storesInAverage = _compare(json, 'stores_in_average'),
      message = json['message'] as String?;

  final CalendarDate? asOf;
  final StoreInfo? store;
  final String label;

  /// См. [StoresOverview.salesBased] и [StoreRow.dataUntil].
  final bool salesBased;
  final CalendarDate? dataUntil;
  final bool partial;
  final int revenue;
  final int expenses;
  final int profit;
  final int employees;

  /// Валовая прибыль магазина за период и по месяцам (по возрастанию); `null` и пустой список: данных о себестоимости нет.
  final MarginView? margin;
  final List<MarginMonth> marginMonths;

  /// Выручка по кассе ОФД за период и по месяцам (по возрастанию); `null` и пустой список: смен нет.
  final RegisterView? register;
  final List<RegisterMonth> registerMonths;
  final List<StoreCategory> categories;
  final int perM2;
  final int avgPerM2;
  final int perEmployee;
  final int avgPerEmployee;
  final int storesInAverage;
  final String? message;

  static int _compare(Map<String, dynamic> json, String key) =>
      (json['compare'] as Map<String, dynamic>?)?[key] as int? ?? 0;
}

class EmployeeInfo {
  EmployeeInfo.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      position = json['position'] as String,
      departmentId = json['department_id'] as String,
      departmentName = json['department_name'] as String? ?? '',
      hiredOn = _date(json['hired_on'])!,
      firedOn = _date(json['fired_on']),
      payroll = json['payroll_kopecks'] as int? ?? 0;

  final String id;
  final String name;
  final String position;
  final String departmentId;
  final String departmentName;
  final CalendarDate hiredOn;
  final CalendarDate? firedOn;
  final int payroll;
}

class DepartmentGroup {
  DepartmentGroup.fromJson(Map<String, dynamic> json)
    : departmentId = json['department_id'] as String,
      name = json['name'] as String,
      count = json['count'] as int,
      payroll = json['payroll_kopecks'] as int;

  final String departmentId;
  final String name;
  final int count;
  final int payroll;
}

class EmployeesReport {
  EmployeesReport.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      hasSplit = json['has_split'] as bool? ?? false,
      label = json['label'] as String? ?? '',
      payroll = json['payroll_kopecks'] as int? ?? 0,
      departments = _list(json['departments'], DepartmentGroup.fromJson),
      employees = _list(json['employees'], EmployeeInfo.fromJson),
      message = json['message'] as String?,
      placeholder = _placeholder(json['placeholder']);

  final CalendarDate? asOf;
  final bool hasSplit;
  final String label;
  final int payroll;
  final List<DepartmentGroup> departments;
  final List<EmployeeInfo> employees;
  final String? message;

  /// Данных по сотрудникам нет вообще: вместо списка заглушка с текстом сервера (не ошибка загрузки и не пустой месяц).
  final EmployeesPlaceholder? placeholder;
}

/// Заглушка раздела «Сотрудники»: заголовок и текст пишет сервер. Пустой или неполный блок заглушкой не считается.
class EmployeesPlaceholder {
  const EmployeesPlaceholder(this.title, this.text);

  final String title;
  final String text;
}

EmployeesPlaceholder? _placeholder(Object? value) {
  if (value is! Map<String, dynamic>) return null;
  final title = value['title'];
  final text = value['text'];
  if (title is! String || text is! String || title.isEmpty) return null;
  return EmployeesPlaceholder(title, text);
}

/// Разбор «по приведению»: плохое значение даёт ошибку приведения или FormatException (cubit читает их как «ответ повреждён»).
CalendarDate? _date(Object? value) => castDate(value);

List<T> _list<T>(Object? value, T Function(Map<String, dynamic>) parse) =>
    castList(value, parse);
