import 'dart:convert';

import 'package:app/app/money_loader.dart';
import 'package:app/features/money/data/money_api.dart';
import 'package:app/app/app.dart';
import 'package:app/app/session_client.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/charts/data/charts_api.dart';
import 'package:app/features/chat/bloc/chat_cubit.dart';
import 'package:app/features/chat/data/chat_api.dart';
import 'package:app/features/chat/ui/chat_screen.dart';
import 'package:app/features/control/data/control_api.dart';
import 'package:app/features/deadlines/data/deadlines_api.dart';
import 'package:app/features/expenses/data/expenses_api.dart';
import 'package:app/features/overview/data/overview_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/clock_fixture.dart';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';

import '../features/subscription/bloc/data_cubits_access_closed_test.dart'
    show protectedDataPaths;
import '../support/auth_fixture.dart';
import '../support/charts_json.dart' as cj;
import '../support/control_fixture.dart'
    show findingJson, listJson, qualityJson;
import '../support/expenses_fixture.dart'
    show categoryJson, overviewJson, reviewJson;
import '../support/debts_fixture.dart' as dj;
import '../support/roboto.dart';
import '../support/money_fixture.dart';
import '../support/stores_fixture.dart' as sf;
import '../support/tax_fixture.dart';

import 'package:app/features/stores/data/stores_api.dart';

import 'package:app/features/messages/data/messages_api.dart';
import 'package:app/features/tax/data/tax_api.dart';

import 'package:app/features/debts/data/debts_api.dart';
import 'package:app/features/settings/data/settings_api.dart';
import 'package:app/features/settings/ui/settings_screen.dart';

// Центральная реакция на ответы подписки через настоящие ApiClient, AuthCubit, роутер и экраны (сервер подменён): 403 и 503
// на каждом запросе данных, исчезновение данных, «Проверить оплату», возврат из фона. Новый запрос данных обязан получить
// строку в таблице `entryPoints` (страж в data_cubits_access_closed_test.dart сверяет список путей).

const Map<String, Object> insightJson = {
  'status': 'all_clear',
  'variant': 'calm',
  'rule': '',
  'tone': '',
  'main': 'Всё стабильно: ничего тревожного не найдено.',
  'source': 'template',
  'notes': <String>[],
  'others': <String>[],
  'as_of': '2026-09-29',
};

Map<String, Object?> balanceJson(int kopecks) => {
  'as_of': '2026-09-29',
  'balance_kopecks': kopecks,
  'change_30d_kopecks': null,
  'history': <Object>[],
};

const Map<String, Object?> chatOkJson = {
  'status': 'ok',
  'intent': 'balance_now',
  'period': null,
  'title': 'Показываю: остаток на счетах',
  'headline': {'label': 'Остаток на счетах', 'value': '1 500 000 ₽'},
  'notes': <String>[],
  'items': <Object>[],
  'message': '',
  'as_of': '2026-09-29',
  'data_line': 'Данные на 29 сентября 2026 года',
  'stale': false,
  'suggestions': <Object>[],
  'source': 'template',
};

const Map<String, Object> deadlinesJson = {
  'as_of': '2026-09-29',
  'items': [
    {
      'title': 'Платежи контрагентам',
      'due_date': '2026-10-06',
      'amount_kopecks': 38000000,
      'days_until_due': 7,
      'is_nearest': true,
    },
  ],
};

const String nb = '\u00A0';

typedef Reply = ({int status, Object? body});

/// Сервер: по пути отвечает заданным; пути, которых нет в таблице, дают 404.
class Server {
  Server() {
    reset();
  }

  final Map<String, Reply> routes = {};
  final List<String> hits = [];
  final consentWrites = <Map<String, dynamic>>[];

  void reset() {
    routes
      ..clear()
      ..['/v1/me'] = (status: 200, body: meJson('active'))
      ..['/v1/reports/balance'] = (status: 200, body: balanceJson(150000000))
      ..['/v1/reports/deadlines'] = (status: 200, body: deadlinesJson)
      ..['/v1/assistant/daily-insight'] = (status: 200, body: insightJson)
      ..['/v1/assistant/highlights'] = (
        status: 200,
        body: <String, Object?>{'tiles': <Object>[], 'as_of': null},
      )
      ..['/v1/assistant/chat'] = (status: 200, body: chatOkJson)
      ..['/v1/reports/expenses/overview'] = (status: 200, body: overviewJson())
      ..['/v1/reports/expenses/category'] = (status: 200, body: categoryJson())
      ..['/v1/reports/expenses/review'] = (status: 200, body: reviewJson())
      ..['/v1/expenses/category'] = (
        status: 200,
        body: <String, Object?>{'remembered': false},
      )
      ..['/v1/control/findings'] = (status: 200, body: listJson(resolved: 1))
      ..['/v1/control/finding'] = (status: 200, body: findingJson(full: true))
      ..['/v1/control/status'] = (
        status: 200,
        body: <String, Object?>{'status': 'checked'},
      )
      ..['/v1/control/quality'] = (status: 200, body: qualityJson())
      ..['/v1/control/summary'] = (
        status: 200,
        body: <String, Object?>{'important_count': 1},
      )
      ..['/v1/me/consents'] = (
        status: 200,
        body: <String, Object?>{
          'cloud_llm': <String, Object?>{
            'given': false,
            'required_version': cloudConsentTextVersion,
          },
        },
      )
      ..['/v1/me/consents/cloud_llm'] = (
        status: 200,
        body: <String, Object?>{
          'given': true,
          'required_version': cloudConsentTextVersion,
        },
      )
      ..['/v1/me/settings'] = (
        status: 200,
        body: <String, Object?>{
          'payment_term_suppliers_days': 30,
          'payment_term_customers_days': 14,
        },
      )
      ..[forecastApiPath] = (status: 200, body: forecastJson(30))
      ..[moneyFlowApiPath] = (status: 200, body: moneyFlowJson)
      ..[taxOverviewApiPath] = (status: 200, body: taxOverviewJson())
      ..[messagesApiPath] = (status: 200, body: messagesJson)
      ..[dimensionsApiPath] = (status: 200, body: sf.dimensionsJson())
      ..[storesOverviewApiPath] = (status: 200, body: sf.overviewJson('year'))
      ..[storesStoreApiPath] = (
        status: 200,
        body: sf.storeJson(sf.s1Id, 'year'),
      )
      ..[storesEmployeesApiPath] = (status: 200, body: sf.employeesJson())
      ..[taxUsnApiPath] = (status: 200, body: taxUsnJson('year'))
      ..[taxCalendarApiPath] = (status: 200, body: taxCalendarJson('all'))
      ..['/v1/debts'] = (status: 200, body: dj.overviewJson())
      ..['/v1/debts/counterparty'] = (status: 200, body: dj.cardJson())
      ..['/v1/debts/term'] = (
        status: 200,
        body: dj.cardJson(source: 'counterparty', term: 30),
      )
      ..['/v1/auth/logout'] = (status: 204, body: null);
    for (final m in cj.chartMetrics) {
      routes['$chartsPath?metric=$m'] = (status: 200, body: cj.chartJsonFor(m));
    }
    // списки должников по корзинам: отдельный параметр bucket, метрика receivables_debtors не в cj.chartMetrics (вкладка «Графики» её
    // не запрашивает, пометрические тесты вкладки её не открывают)
    for (final b in [
      'current',
      'overdue_1_30',
      'overdue_31_60',
      'overdue_60_plus',
      'no_due_date',
      'unknown',
    ]) {
      routes['$chartsPath?metric=receivables_debtors&bucket=$b'] = (
        status: 200,
        body: cj.debtorsJson(b),
      );
    }
  }

  /// Ответ на список должников одной корзины.
  void setDebtors(String bucket, int status, [Object? body]) =>
      routes['$chartsPath?metric=receivables_debtors&bucket=$bucket'] = (
        status: status,
        body: body,
      );

  /// Путь графиков: один на все метрики, отличаются параметром `metric`.
  static const String chartsPath = '/v1/charts/series';

  static Map<String, Object?> meJson(
    String status, {
    Map<String, Object?>? payment,
  }) => {
    'name': 'ООО Ромашка',
    'industry': 'Розница',
    'tax_profile': {
      'regime': 'usn_income_expense',
      'rate_bps': 500,
      'min_tax_bps': 100,
    },
    'subscription': {
      'status': status,
      'paid_until': status == 'none' ? null : '2026-10-28',
    },
    'payment':
        payment ??
        {
          'sbp_phone': '+7 900 000-00-00',
          'amount_rub': 15000,
          'support_contact': '@support_example',
        },
  };

  /// Ответ на путь. У графиков он относится ко всем метрикам сразу (200 — образцы по каждой метрике).
  void set(String path, int status, [Object? body]) {
    if (path == chartsPath) {
      for (final m in cj.chartMetrics) {
        setMetric(m, status, status == 200 ? cj.chartJsonFor(m) : body);
      }
      return;
    }
    routes[path] = (status: status, body: body);
  }

  /// Ответ только на одну метрику графиков.
  void setMetric(String metric, int status, [Object? body]) =>
      routes['$chartsPath?metric=$metric'] = (status: status, body: body);

  /// Ответ на метрику графиков с параметром `period` (расходы за прошлый месяц).
  void setMetricPeriod(
    String metric,
    String period,
    int status, [
    Object? body,
  ]) => routes['$chartsPath?metric=$metric&period=$period'] = (
    status: status,
    body: body,
  );

  void inactive(String path) =>
      set(path, 403, {'error': 'subscription_inactive'});

  void unavailable(String path) =>
      set(path, 503, {'error': 'subscription_unavailable'});

  void inactiveMetric(String metric) =>
      setMetric(metric, 403, {'error': 'subscription_inactive'});

  void unavailableMetric(String metric) =>
      setMetric(metric, 503, {'error': 'subscription_unavailable'});

  Future<http.Response> handle(http.Request request) async {
    hits.add(request.url.path);
    if (request.url.path == '/v1/me/consents/cloud_llm') {
      expect(request.method, 'PUT');
      consentWrites.add(jsonDecode(request.body) as Map<String, dynamic>);
    }
    final metric = request.url.queryParameters['metric'];
    final period = request.url.queryParameters['period'];
    final bucket = request.url.queryParameters['bucket'];
    // ответ на метрику с периодом (расходы за прошлый месяц) задаётся отдельно; без него — как на метрику без периода
    final reply = metric != null
        ? routes['${request.url.path}?metric=$metric&bucket=$bucket'] ??
              routes['${request.url.path}?metric=$metric&period=$period'] ??
              routes['${request.url.path}?metric=$metric']
        : routes[request.url.path];
    if (reply == null) return http.Response('{}', 404);
    return http.Response.bytes(
      reply.body == null ? const [] : utf8.encode(jsonEncode(reply.body)),
      reply.status,
    );
  }
}

class Rig {
  Rig(this.server, this.f, this.auth);

  final Server server;
  final AuthFixture f;
  final AuthCubit auth;
}

Future<Rig> pumpFlow(
  WidgetTester tester,
  Server server, {
  Size size = const Size(402, 874),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final f = AuthFixture();
  late final AuthCubit auth;
  final client = buildSessionClient(
    baseUrl: Uri.parse('http://127.0.0.1:8080'),
    httpClient: MockClient(server.handle),
    auth: () => auth,
  );
  auth = f.cubit(realApi: AuthApi(client));
  addTearDown(auth.close);
  await tester.pumpWidget(
    AssistantApp(
      auth: auth,
      overview: OverviewApi(client),
      deadlines: DeadlinesApi(client),
      charts: ChartsApi(client),
      chat: ChatApi(client),
      expenses: ExpensesApi(client),
      control: ControlApi(client),
      settingsApi: SettingsApi(client),
      debts: DebtsApi(client),
      money: MoneyApi(client),
      tax: TaxApi(client),
      messages: MessagesApi(client),
      stores: StoresApi(client),
      clock: testClock,
    ),
  );
  await auth.start();
  await tester.pumpAndSettle();
  return Rig(server, f, auth);
}

final expiredTitle = find.byKey(const Key('expired-title'));
final checkButton = find.byKey(const Key('check-payment'));
final overviewTitle = find.byKey(const Key('overview-title'));
final navBar = find.byKey(const Key('nav-Ещё'));

/// Пути экранов «Расходы»: они подробности, панели вкладок на них нет.
const Set<String> expensesPaths = {
  forecastApiPath,
  moneyFlowApiPath,
  taxOverviewApiPath,
  messagesApiPath,
  taxUsnApiPath,
  taxCalendarApiPath,
  storesOverviewApiPath,
  storesStoreApiPath,
  storesEmployeesApiPath,
  '/v1/debts',
  '/v1/debts/counterparty',
  '/v1/debts/term',
  '/v1/reports/expenses/overview',
  '/v1/reports/expenses/category',
  '/v1/reports/expenses/review',
  '/v1/expenses/category',
  '/v1/control/findings',
  '/v1/control/finding',
  '/v1/control/status',
  '/v1/control/quality',
};

/// Признак «приложение на месте» после обычной ошибки секции: панель вкладок или (у подробностей) заголовок подробностей.
Finder stayedInApp(String path) => settingsPaths.contains(path)
    ? find.byType(SettingsScreen)
    : expensesPaths.contains(path)
    ? find.byKey(const Key('detail-title'))
    : navBar;

/// Пути, которые запрашивает экран «Настройки»: он без панели вкладок.
const Set<String> settingsPaths = {
  '/v1/me/consents',
  '/v1/me/consents/cloud_llm',
  '/v1/me/settings',
};
final retry = find.text('Повторить');
const String oldBalance = '1${nb}500${nb}000$nb₽';
const String newBalance = '2${nb}000${nb}000$nb₽';

Future<void> openTab(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(Key('nav-$label')));
  await tester.pumpAndSettle();
}

/// «Ещё» → «Контроль учёта».
Future<void> openControl(WidgetTester tester) async {
  await openTab(tester, 'Ещё');
  await tester.tap(find.byKey(const Key('open-control')));
  await tester.pumpAndSettle();
}

/// «Ещё» → «Долги».
Future<void> openDebts(WidgetTester tester) async {
  await openTab(tester, 'Ещё');
  await tester.tap(find.byKey(const Key('open-debts')));
  await tester.pumpAndSettle();
}

/// «Ещё» → «Настройки».
Future<void> openSettings(WidgetTester tester) async {
  await openTab(tester, 'Ещё');
  final row = find.byKey(const Key('open-settings'));
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

/// «Ещё» → «Расходы».
Future<void> openExpenses(WidgetTester tester) async {
  await openTab(tester, 'Ещё');
  await tester.tap(find.byKey(const Key('open-expenses')));
  await tester.pumpAndSettle();
}

Future<void> pullToRefresh(WidgetTester tester) async {
  await tester.fling(find.byType(Scrollable).first, const Offset(0, 400), 1000);
  await tester.pumpAndSettle();
}

/// Как приложение доходит до каждого запроса данных. Ключи — пути запросов.
Future<void> openMoney(WidgetTester tester) async {
  await openTab(tester, 'Ещё');
  final money = find.byKey(const Key('open-money'));
  await tester.ensureVisible(money);
  await tester.tap(money);
  await tester.pumpAndSettle();
}

Future<void> openTax(WidgetTester tester) async {
  await openTab(tester, 'Ещё');
  final row = find.byKey(const Key('open-tax'));
  await tester.ensureVisible(row);
  await tester.tap(row);
  await tester.pumpAndSettle();
}

Future<void> openStores(WidgetTester tester) async {
  await openTab(tester, 'Ещё');
  final row = find.byKey(const Key('open-stores'));
  await tester.ensureVisible(row);
  await tester.tap(row);
  await tester.pumpAndSettle();
}

const Map<String, Object?> messagesJson = {
  'screen': 'tax',
  'items': [
    {
      'id': 'tax.advances',
      'key': 'tax.advances||year',
      'importance': 'info',
      'text': 'Убытки прошлых лет и перенос убытка не учтены.',
    },
  ],
  'more': 0,
};

final Map<String, Future<void> Function(WidgetTester)> entryPoints = {
  dimensionsApiPath: (
    tester,
  ) async {}, // справочники грузятся при входе в оболочку
  storesOverviewApiPath: openStores,
  storesStoreApiPath: (tester) async {
    await openStores(tester);
    final store = find.byKey(const Key('store-S1'));
    await tester.ensureVisible(store);
    await tester.pumpAndSettle();
    await tester.tap(store);
    await tester.pumpAndSettle();
  },
  storesEmployeesApiPath: (tester) async {
    await openTab(tester, 'Ещё');
    final row = find.byKey(const Key('open-employees'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
  },
  taxOverviewApiPath: openTax,
  messagesApiPath: openTax, // сообщения грузятся вместе с экраном «Налоги»
  taxUsnApiPath: (tester) async {
    await openTax(tester);
    final period = find.byKey(const Key('tax-period-year'));
    await tester.ensureVisible(period);
    await tester.pumpAndSettle();
    await tester.tap(period);
    await tester.pumpAndSettle();
  },
  taxCalendarApiPath: (tester) async {
    await openTax(tester);
    final open = find.byKey(const Key('tax-open-calendar'));
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();
  },
  forecastApiPath: openMoney,
  moneyFlowApiPath: (tester) async {
    await openMoney(tester);
    final flow = find.byKey(const Key('money-open-flow'));
    await tester.ensureVisible(flow);
    await tester.pumpAndSettle();
    expect(flow.hitTestable(), findsOneWidget);
    await tester.tap(flow);
    await tester.pumpAndSettle();
  },
  '/v1/reports/balance': (tester) async {},
  '/v1/assistant/daily-insight': (tester) async {},
  '/v1/assistant/highlights': (tester) async {},
  '/v1/reports/deadlines': (tester) => openTab(tester, 'Сроки'),
  '/v1/charts/series': (tester) => openTab(tester, 'Графики'),
  // чат: вопрос уходит из Cubit вкладки «ИИ» (экрана ввода ещё нет)
  // «Расходы» открываются из «Ещё»; статья и «Требует проверки» из экрана «Расходы», запись категории с экрана «Требует проверки»
  '/v1/reports/expenses/overview': (tester) => openExpenses(tester),
  '/v1/reports/expenses/category': (tester) async {
    await openExpenses(tester);
    await tester.tap(find.byKey(const Key('category-Аренда')));
    await tester.pumpAndSettle();
  },
  '/v1/reports/expenses/review': (tester) async {
    await openExpenses(tester);
    await tester.tap(find.byKey(const Key('expenses-plaque')));
    await tester.pumpAndSettle();
  },
  '/v1/expenses/category': (tester) async {
    await openExpenses(tester);
    await tester.tap(find.byKey(const Key('expenses-plaque')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('assign-u0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choose-Аренда')));
    await tester.pumpAndSettle();
  },
  // «Контроль учёта»: из «Ещё»; находка и «Качество данных» из списка, статус с экрана находки; сводка грузится на «Обзоре» сама
  '/v1/control/summary': (tester) async {},
  '/v1/control/findings': (tester) => openControl(tester),
  '/v1/control/finding': (tester) async {
    await openControl(tester);
    await tester.tap(
      find.byKey(const Key('finding-cash_accumulates|cash|2026-09')),
    );
    await tester.pumpAndSettle();
  },
  '/v1/control/status': (tester) async {
    await openControl(tester);
    await tester.tap(
      find.byKey(const Key('finding-cash_accumulates|cash|2026-09')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('mark-checked')));
    await tester.tap(find.byKey(const Key('mark-checked')));
    await tester.pumpAndSettle();
  },
  '/v1/control/quality': (tester) async {
    await openControl(tester);
    await tester.tap(find.byKey(const Key('control-quality')));
    await tester.pumpAndSettle();
  },
  // «Долги»: из «Ещё»; карточка из списка; срок контрагента из карточки; срок клиента из настроек
  '/v1/debts': (tester) => openDebts(tester),
  '/v1/debts/counterparty': (tester) async {
    await openDebts(tester);
    await tester.tap(find.byKey(const Key('debt-Покупатель 001')));
    await tester.pumpAndSettle();
  },
  '/v1/debts/term': (tester) async {
    await openDebts(tester);
    await tester.tap(find.byKey(const Key('debt-Покупатель 001')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('card-term-change')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('card-term-change')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('term-30')));
    await tester.pumpAndSettle();
  },
  '/v1/me/settings': (tester) async {
    await openSettings(tester);
    final row = find.byKey(const Key('setting-term-customers'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('term-customers-30')));
    await tester.pumpAndSettle();
  },
  '/v1/me/consents/cloud_llm': (tester) async {
    await openSettings(tester);
    await tester.ensureVisible(find.byKey(const Key('setting-cloud')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('setting-cloud')));
    await tester.pumpAndSettle();
    final agree = find.byKey(const Key('cloud-agree'));
    await tester.ensureVisible(agree);
    await tester.pumpAndSettle();
    await tester.tap(agree);
    await tester.pumpAndSettle();
  },
  '/v1/assistant/chat': (tester) async {
    await openTab(tester, 'ИИ');
    tester
        .element(find.byType(ChatScreen))
        .read<ChatCubit>()
        .sendQuestion('Сколько на счетах?');
    await tester.pumpAndSettle();
  },
};

void main() {
  setUpAll(() {
    registerFallbackValue('');
  });
  setUpAll(loadRoboto);

  test('таблица входов покрывает ровно защищённые пути приложения', () {
    expect(entryPoints.keys.toSet(), protectedDataPaths);
  });

  for (final status in ['expired', 'none']) {
    testWidgets('отзыв согласия с экрана оплаты ($status) при крупном шрифте', (
      tester,
    ) async {
      const readPath = '/v1/me/consents';
      const writePath = '/v1/me/consents/cloud_llm';
      final s = Server()
        ..set('/v1/me', 200, Server.meJson(status))
        ..set(readPath, 200, {
          'cloud_llm': {'given': true, 'required_version': 'следующая-версия'},
        })
        ..set(writePath, 500, {'error': 'internal_error'});
      await pumpFlow(tester, s, size: const Size(320, 568), textScale: 3.1176);
      expect(expiredTitle, findsOneWidget);
      expect(navBar, findsNothing);
      expect(s.hits, contains(readPath));
      final revoke = find.byKey(const Key('expired-cloud-revoke'));
      await tester.ensureVisible(revoke);
      await tester.pumpAndSettle();
      expect(revoke.hitTestable(), findsOneWidget);
      await tester.tap(revoke);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Не удалось отозвать согласие'),
        findsOneWidget,
      );
      expect(revoke, findsOneWidget);

      s.set(writePath, 200, {
        'given': false,
        'required_version': 'следующая-версия',
      });
      await tester.ensureVisible(revoke);
      await tester.pumpAndSettle();
      expect(revoke.hitTestable(), findsOneWidget);
      await tester.tap(revoke);
      await tester.pumpAndSettle();
      expect(s.consentWrites, [
        {'given': false},
        {'given': false},
      ]);
      expect(expiredTitle, findsOneWidget);
      expect(revoke, findsNothing);
      expect(find.text('Согласие на облако отключено.'), findsOneWidget);
      expect(s.hits, isNot(contains('/v1/reports/balance')));
      expect(tester.takeException(), isNull);
    });
  }

  for (final path in protectedDataPaths) {
    group(path, () {
      testWidgets(
        '403 subscription_inactive: «Оплата истекла» без нижней панели и без прежних экранов',
        (tester) async {
          final s = Server()..inactive(path);
          await pumpFlow(tester, s);
          await entryPoints[path]!(tester);
          await tester.pumpAndSettle();
          expect(expiredTitle, findsOneWidget);
          expect(checkButton, findsOneWidget);
          expect(navBar, findsNothing);
          expect(overviewTitle, findsNothing);
          expect(find.text('Обзор'), findsNothing);
          expect(find.text('Сроки'), findsNothing);
          expect(retry, findsNothing);
        },
      );

      testWidgets(
        '503 subscription_unavailable: «Нет связи» с «Повторить», не экран оплаты',
        (tester) async {
          final s = Server()..unavailable(path);
          await pumpFlow(tester, s);
          await entryPoints[path]!(tester);
          await tester.pumpAndSettle();
          expect(
            find.text('Сервер временно недоступен. Повторите чуть позже.'),
            findsOneWidget,
          );
          expect(retry, findsOneWidget);
          expect(expiredTitle, findsNothing);
          expect(navBar, findsNothing);
        },
      );

      testWidgets(
        '«Повторить» после 503: сервер ожил — основное приложение, снова 503 — тот же экран',
        (tester) async {
          final s = Server()..unavailable(path);
          await pumpFlow(tester, s);
          await entryPoints[path]!(tester);
          await tester.pumpAndSettle();
          await tester.tap(retry);
          await tester.pumpAndSettle();
          // экран повтора ведёт в «Обзор», который снова упрётся в тот же 503 или (для «Сроков») откроется
          if (path == '/v1/reports/deadlines' ||
              path == Server.chartsPath ||
              path == '/v1/assistant/chat' ||
              settingsPaths.contains(path) ||
              expensesPaths.contains(path)) {
            expect(overviewTitle, findsOneWidget);
          } else {
            expect(retry, findsOneWidget);
          }
          s.set(path, 200, switch (path) {
            '/v1/reports/balance' => balanceJson(150000000),
            '/v1/reports/deadlines' => deadlinesJson,
            Server.chartsPath => null, // set() подставит образцы по метрикам
            '/v1/assistant/chat' => chatOkJson,
            '/v1/reports/expenses/overview' => overviewJson(),
            '/v1/reports/expenses/category' => categoryJson(),
            '/v1/reports/expenses/review' => reviewJson(),
            '/v1/expenses/category' => <String, Object?>{'remembered': false},
            '/v1/control/findings' => listJson(resolved: 1),
            '/v1/control/finding' => findingJson(full: true),
            '/v1/control/status' => <String, Object?>{'status': 'checked'},
            '/v1/control/quality' => qualityJson(),
            '/v1/control/summary' => <String, Object?>{'important_count': 1},
            forecastApiPath => forecastJson(30),
            moneyFlowApiPath => moneyFlowJson,
            taxOverviewApiPath => taxOverviewJson(),
            messagesApiPath => messagesJson,
            dimensionsApiPath => sf.dimensionsJson(),
            storesOverviewApiPath => sf.overviewJson('year'),
            storesStoreApiPath => sf.storeJson(sf.s1Id, 'year'),
            storesEmployeesApiPath => sf.employeesJson(),
            taxUsnApiPath => taxUsnJson('year'),
            taxCalendarApiPath => taxCalendarJson('all'),
            '/v1/debts' => dj.overviewJson(),
            '/v1/debts/counterparty' => dj.cardJson(),
            '/v1/debts/term' => dj.cardJson(source: 'counterparty', term: 30),
            '/v1/me/settings' => <String, Object?>{
              'payment_term_suppliers_days': 30,
              'payment_term_customers_days': 14,
            },
            '/v1/me/consents' => <String, Object?>{
              'cloud_llm': <String, Object?>{
                'given': false,
                'required_version': cloudConsentTextVersion,
              },
            },
            '/v1/me/consents/cloud_llm' => <String, Object?>{
              'given': true,
              'required_version': cloudConsentTextVersion,
            },
            _ => insightJson,
          });
          if (retry.evaluate().isNotEmpty) {
            await tester.tap(retry);
            await tester.pumpAndSettle();
          }
          expect(overviewTitle, findsOneWidget);
          expect(navBar, findsOneWidget);
        },
      );

      testWidgets(
        '403 с другим телом — обычная ошибка секции, приложение остаётся',
        (tester) async {
          final s = Server()..set(path, 403, {'error': 'forbidden'});
          await pumpFlow(tester, s);
          await entryPoints[path]!(tester);
          await tester.pumpAndSettle();
          expect(expiredTitle, findsNothing);
          expect(stayedInApp(path), findsOneWidget);
        },
      );

      testWidgets(
        '503 с другим телом — обычная ошибка секции, приложение остаётся',
        (tester) async {
          final s = Server()..set(path, 503, {'error': 'internal_error'});
          await pumpFlow(tester, s);
          await entryPoints[path]!(tester);
          await tester.pumpAndSettle();
          expect(expiredTitle, findsNothing);
          expect(stayedInApp(path), findsOneWidget);
        },
      );
    });
  }

  group('графики: каждая метрика отдельно', () {
    final oldSummary = cj.balanceJson()['summary_text']! as String;
    final chartsTitle = find.byKey(const Key('charts-title'));

    for (final m in cj.chartMetrics) {
      testWidgets(
        '403 subscription_inactive только на $m: «Оплата истекла», ни панели, ни графиков, ни данных из памяти',
        (tester) async {
          final s = Server()..inactiveMetric(m);
          await pumpFlow(tester, s);
          await openTab(tester, 'Графики');
          expect(expiredTitle, findsOneWidget);
          expect(navBar, findsNothing);
          expect(chartsTitle, findsNothing);
          expect(find.text(oldSummary), findsNothing);
          expect(find.text('Повторить'), findsNothing);
        },
      );

      testWidgets(
        '503 subscription_unavailable только на $m: «Нет связи» с «Повторить», не экран оплаты',
        (tester) async {
          final s = Server()..unavailableMetric(m);
          await pumpFlow(tester, s);
          await openTab(tester, 'Графики');
          expect(
            find.text('Сервер временно недоступен. Повторите чуть позже.'),
            findsOneWidget,
          );
          expect(retry, findsOneWidget);
          expect(expiredTitle, findsNothing);
          expect(navBar, findsNothing);
        },
      );

      testWidgets(
        '403 с другим телом только на $m: ошибка одной карточки, остальные с данными, приложение остаётся',
        (tester) async {
          final s = Server()..setMetric(m, 403, {'error': 'forbidden'});
          await pumpFlow(tester, s);
          await openTab(tester, 'Графики');
          expect(expiredTitle, findsNothing);
          expect(navBar, findsOneWidget);
          expect(chartsTitle, findsOneWidget);
          // список ленивый: карточка ниже первого экрана строится, когда до неё докрутили
          const cardKeys = {
            'balance': 'chart-balance',
            'cashflow': 'chart-income-expenses',
            'expenses_by_category': 'chart-expenses',
            'receivables_aging': 'chart-receivables',
            'payments_30d': 'chart-payments',
          };
          final inCard = find.descendant(
            of: find.byKey(Key(cardKeys[m]!)),
            matching: find.text('Повторить'),
          );
          await tester.scrollUntilVisible(
            inCard,
            300,
            scrollable: find.byType(Scrollable).first,
          );
          expect(inCard, findsOneWidget);
          // «Доходы и расходы» и «Прибыль» делят один запрос: у cashflow ошибка и в карточке «Прибыль»
          if (m == 'cashflow') {
            await tester.scrollUntilVisible(
              find.descendant(
                of: find.byKey(const Key('chart-profit')),
                matching: find.text('Повторить'),
              ),
              300,
              scrollable: find.byType(Scrollable).first,
            );
          }
          // остальные карточки без ошибок: общее число «Повторить» на экране не больше двух
          expect(
            retry.evaluate().length,
            lessThanOrEqualTo(m == 'cashflow' ? 2 : 1),
          );
        },
      );
    }

    testWidgets(
      'показанные графики: после 403 на обновлении прежних данных нигде нет, после оплаты вкладка строится заново и показывает только новые',
      (tester) async {
        final s = Server();
        await pumpFlow(tester, s);
        await openTab(tester, 'Графики');
        expect(find.text(oldSummary), findsOneWidget);

        s.inactiveMetric('payments_30d');
        await pullToRefresh(tester);
        expect(expiredTitle, findsOneWidget);
        expect(find.text(oldSummary), findsNothing);
        expect(chartsTitle, findsNothing);

        const newSummary =
            'Остаток на 29\u00A0сентября 2026\u00A0года: 2\u00A0000\u00A0000\u00A0₽.';
        s.set('/v1/me', 200, Server.meJson('active'));
        s.setMetric('payments_30d', 200, cj.paymentsJson());
        s.setMetric('balance', 200, {
          ...cj.balanceJson(),
          'summary_text': newSummary,
        });
        await tester.tap(checkButton);
        await tester.pumpAndSettle();
        expect(overviewTitle, findsOneWidget);
        await openTab(tester, 'Графики');
        expect(find.text(newSummary), findsOneWidget);
        expect(find.text(oldSummary), findsNothing);
      },
    );

    testWidgets(
      'E17: 403 при обновлении открытой карточки долгов и повторный вход после оплаты',
      (tester) async {
        const path = '/v1/debts/counterparty';
        final s = Server();
        await pumpFlow(tester, s);
        Future<void> openCard() async {
          await entryPoints[path]!(tester);
          expect(find.byKey(const Key('card-amount')), findsOneWidget);
        }

        await openCard();
        expect(s.hits.where((hit) => hit == path), hasLength(1));
        s.inactive(path);
        s.set('/v1/me', 200, Server.meJson('expired'));
        await pullToRefresh(tester);
        expect(s.hits.where((hit) => hit == path), hasLength(2));
        expect(expiredTitle, findsOneWidget);
        expect(navBar, findsNothing);
        expect(find.byKey(const Key('card-amount')), findsNothing);
        expect(find.byKey(const Key('card-documents')), findsNothing);
        expect(find.byKey(const Key('debts-summary')), findsNothing);

        s.set('/v1/me', 200, Server.meJson('active'));
        s.set(path, 200, dj.cardJson());
        await tester.tap(checkButton);
        await tester.pumpAndSettle();
        expect(navBar, findsOneWidget);
        await openCard();
        expect(s.hits.where((hit) => hit == path), hasLength(3));
      },
    );

    testWidgets(
      'как E8 на симуляторе, но подписка кончилась на вкладке «Графики»: экран оплаты, без оплаты остаёмся, после оплаты «Обзор» с панелью',
      (tester) async {
        final s = Server();
        await pumpFlow(tester, s);
        await openTab(tester, 'Графики');
        expect(chartsTitle, findsOneWidget);
        expect(find.text(oldSummary), findsOneWidget);

        // хост просрочил подписку: профиль отвечает «истекла», все данные закрыты 403
        s.set('/v1/me', 200, Server.meJson('expired'));
        s.inactive(Server.chartsPath);
        s.inactive('/v1/reports/balance');
        await pullToRefresh(tester);
        expect(expiredTitle, findsOneWidget);
        expect(
          navBar,
          findsNothing,
          reason: 'нижней панели на экране оплаты нет',
        );
        expect(
          chartsTitle,
          findsNothing,
          reason: 'данные «Графиков» с экрана пропали',
        );
        expect(find.text(oldSummary), findsNothing);

        // оплаты ещё нет: «Проверить оплату» отвечает пометкой, экран остаётся
        await tester.tap(checkButton);
        await tester.pumpAndSettle();
        expect(find.text('Оплата пока не подтверждена.'), findsOneWidget);
        expect(expiredTitle, findsOneWidget);

        // подписку вернули: «Проверить оплату» ведёт на «Обзор» с панелью, «Графики» открываются заново
        s.set('/v1/me', 200, Server.meJson('active'));
        s.set(Server.chartsPath, 200);
        s.set('/v1/reports/balance', 200, cj.balanceJson());
        await tester.tap(checkButton);
        await tester.pumpAndSettle();
        expect(expiredTitle, findsNothing);
        expect(navBar, findsOneWidget);
        await openTab(tester, 'Графики');
        expect(find.text(oldSummary), findsOneWidget);
      },
    );

    testWidgets(
      '«Повторить» после 503 на одной метрике возвращает в приложение; «Графики» открываются заново',
      (tester) async {
        final s = Server()..unavailableMetric('receivables_aging');
        await pumpFlow(tester, s);
        await openTab(tester, 'Графики');
        s.setMetric('receivables_aging', 200, cj.agingJson());
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(overviewTitle, findsOneWidget);
        await openTab(tester, 'Графики');
        expect(find.text(oldSummary), findsOneWidget);
        expect(retry, findsNothing);
      },
    );

    testWidgets(
      'запросы идут к одному пути с параметром metric, период по умолчанию 6 месяцев',
      (tester) async {
        final seen = <String>[];
        final s = Server();
        await pumpFlow(tester, s);
        s.hits.clear();
        await openTab(tester, 'Графики');
        seen.addAll(s.hits.where((p) => p.startsWith('/v1/charts')));
        expect(seen.length, 5);
        expect(seen.toSet(), {'/v1/charts/series'});
      },
    );

    group('деталь «Графиков» открыта, а доступ или сессия закрылись', () {
      Future<void> openDetail(WidgetTester tester, String id) async {
        await tester.scrollUntilVisible(
          find.byKey(Key('detail-open-$id')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(find.byKey(Key('detail-open-$id'))),
          alignment: 0.2,
          duration: Duration.zero,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('detail-open-$id')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detail-title')), findsOneWidget);
      }

      final detailTitle = find.byKey(const Key('detail-title'));

      testWidgets(
        '403 на детали (как E8): «Оплата истекла» без панели, деталь пропала; оплата вернулась — «Обзор», «Графики» заново',
        (tester) async {
          final s = Server();
          await pumpFlow(tester, s);
          await openTab(tester, 'Графики');
          await openDetail(tester, 'payments');
          s.set('/v1/me', 200, Server.meJson('expired'));
          s.inactiveMetric('payments_30d');
          await pullToRefresh(tester);
          expect(expiredTitle, findsOneWidget);
          expect(detailTitle, findsNothing);
          expect(navBar, findsNothing);
          await tester.tap(checkButton);
          await tester.pumpAndSettle();
          expect(find.text('Оплата пока не подтверждена.'), findsOneWidget);

          s.set('/v1/me', 200, Server.meJson('active'));
          s.setMetric('payments_30d', 200, cj.paymentsJson());
          await tester.tap(checkButton);
          await tester.pumpAndSettle();
          expect(overviewTitle, findsOneWidget);
          expect(navBar, findsOneWidget);
          await openTab(tester, 'Графики');
          expect(
            detailTitle,
            findsNothing,
            reason: 'деталь заново не открывается',
          );
          expect(find.text(oldSummary), findsOneWidget);
        },
      );

      testWidgets('503 на детали: «Нет связи», деталь пропала', (tester) async {
        final s = Server();
        await pumpFlow(tester, s);
        await openTab(tester, 'Графики');
        await openDetail(tester, 'balance');
        s.unavailableMetric('balance');
        await pullToRefresh(tester);
        expect(
          find.text('Сервер временно недоступен. Повторите чуть позже.'),
          findsOneWidget,
        );
        expect(retry, findsOneWidget);
        expect(detailTitle, findsNothing);
        expect(navBar, findsNothing);
      });

      testWidgets('401 на детали: выход на экран кода', (tester) async {
        final s = Server();
        await pumpFlow(tester, s);
        await openTab(tester, 'Графики');
        await openDetail(tester, 'balance');
        s.setMetric('balance', 401, {'error': 'unauthorized'});
        await pullToRefresh(tester);
        expect(detailTitle, findsNothing);
        expect(navBar, findsNothing);
        expect(find.byKey(const Key('detail-back')), findsNothing);
      });

      testWidgets(
        '403 на запросе прошлого месяца расходов: тот же экран оплаты',
        (tester) async {
          final s = Server();
          await pumpFlow(tester, s);
          await openTab(tester, 'Графики');
          await openDetail(tester, 'expenses');
          s.setMetricPeriod('expenses_by_category', 'last_month', 403, {
            'error': 'subscription_inactive',
          });
          s.set('/v1/me', 200, Server.meJson('expired'));
          await tester.tap(find.byKey(const Key('month-last')));
          await tester.pumpAndSettle();
          expect(expiredTitle, findsOneWidget);
          expect(detailTitle, findsNothing);
        },
      );

      testWidgets(
        'запрос прошлого месяца идёт с параметром period=last_month и ровно один раз',
        (tester) async {
          final s = Server();
          await pumpFlow(tester, s);
          await openTab(tester, 'Графики');
          await openDetail(tester, 'expenses');
          s.hits.clear();
          await tester.tap(find.byKey(const Key('month-last')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('month-this')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('month-last')));
          await tester.pumpAndSettle();
          expect(s.hits, ['/v1/charts/series']);
        },
      );
    });
  });

  // Подробности «Обзора» (/home/…) читают те же Cubit графиков, но входят в данные другим путём: с карточки «Обзора», а не с вкладки.
  // Каждый такой вход закрывается так же, как вкладка «Графики»: 403 → «Оплата истекла», 503 → «Нет связи», 401 → экран кода.
  group('подробности «Обзора»: каждая метрика на входе и после открытия', () {
    final detailTitle = find.byKey(const Key('detail-title'));
    final balanceCard = find.byKey(const Key('balance-card'));
    final insightCard = find.byKey(const Key('insight-card'));
    final summary = cj.balanceJson()['summary_text']! as String;

    Map<String, Object> flagJson(String rule) => {
      ...insightJson,
      'status': 'flag',
      'variant': 'alert',
      'rule': rule,
      'main': 'Есть находка.',
    };

    // правило → метрика его экрана
    const entries = {
      'cash_gap_30d': 'payments_30d',
      'runway': 'balance',
      'profit_decline': 'cashflow',
      'category_change': 'expenses_by_category',
    };

    for (final entry in entries.entries) {
      testWidgets(
        '${entry.key}: 403 на ${entry.value} при открытии — «Оплата истекла», ни панели, ни подробностей',
        (tester) async {
          final s = Server()
            ..set('/v1/assistant/daily-insight', 200, flagJson(entry.key))
            ..inactiveMetric(entry.value);
          await pumpFlow(tester, s);
          expect(
            s.hits.where((p) => p.startsWith('/v1/charts')),
            isEmpty,
            reason: '«Обзор» графики не грузит',
          );
          await tester.tap(insightCard);
          await tester.pumpAndSettle();
          expect(expiredTitle, findsOneWidget);
          expect(navBar, findsNothing);
          expect(detailTitle, findsNothing);
          expect(retry, findsNothing);
        },
      );

      testWidgets(
        '${entry.key}: 503 на ${entry.value} при открытии — «Нет связи» с «Повторить»',
        (tester) async {
          final s = Server()
            ..set('/v1/assistant/daily-insight', 200, flagJson(entry.key))
            ..unavailableMetric(entry.value);
          await pumpFlow(tester, s);
          await tester.tap(insightCard);
          await tester.pumpAndSettle();
          expect(
            find.text('Сервер временно недоступен. Повторите чуть позже.'),
            findsOneWidget,
          );
          expect(retry, findsOneWidget);
          expect(expiredTitle, findsNothing);
          expect(detailTitle, findsNothing);
          expect(navBar, findsNothing);
        },
      );

      testWidgets(
        '${entry.key}: 401 на ${entry.value} при открытии — выход на экран кода',
        (tester) async {
          final s = Server()
            ..set('/v1/assistant/daily-insight', 200, flagJson(entry.key))
            ..setMetric(entry.value, 401, {'error': 'unauthorized'});
          await pumpFlow(tester, s);
          await tester.tap(insightCard);
          await tester.pumpAndSettle();
          expect(detailTitle, findsNothing);
          expect(navBar, findsNothing);
          expect(find.byKey(const Key('detail-back')), findsNothing);
          expect(overviewTitle, findsNothing);
        },
      );
    }

    testWidgets(
      'карточка остатка: 403 на balance при открытии — «Оплата истекла»',
      (tester) async {
        final s = Server()..inactiveMetric('balance');
        await pumpFlow(tester, s);
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        expect(expiredTitle, findsOneWidget);
        expect(navBar, findsNothing);
        expect(find.text(summary), findsNothing);
      },
    );

    testWidgets(
      '403 приходит уже на открытых подробностях «Обзора» (как E8): «Оплата истекла»; оплата вернулась — «Обзор» без подробностей',
      (tester) async {
        final s = Server();
        await pumpFlow(tester, s);
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        expect(detailTitle, findsOneWidget);
        expect(find.text(summary), findsOneWidget);
        s.set('/v1/me', 200, Server.meJson('expired'));
        s.inactiveMetric('balance');
        await pullToRefresh(tester);
        expect(expiredTitle, findsOneWidget);
        expect(detailTitle, findsNothing);
        expect(navBar, findsNothing);
        expect(
          find.text(summary),
          findsNothing,
          reason: 'данных из памяти нет',
        );

        s.set('/v1/me', 200, Server.meJson('active'));
        s.setMetric('balance', 200, cj.balanceJson());
        await tester.tap(checkButton);
        await tester.pumpAndSettle();
        expect(overviewTitle, findsOneWidget);
        expect(navBar, findsOneWidget);
        expect(
          detailTitle,
          findsNothing,
          reason: 'подробности заново не открываются',
        );
      },
    );

    testWidgets(
      'запрос данных с подробностей «Обзора» идёт ровно один раз и тем же путём /v1/charts/series',
      (tester) async {
        final s = Server();
        await pumpFlow(tester, s);
        s.hits.clear();
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('detail-back')));
        await tester.pumpAndSettle();
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        expect(s.hits, ['/v1/charts/series']);
      },
    );
  });

  group('статус из /me', () {
    for (final status in ['expired', 'none']) {
      testWidgets(
        '$status при входе: «Оплата истекла», отчёты не запрашиваются',
        (tester) async {
          final s = Server()..set('/v1/me', 200, Server.meJson(status));
          await pumpFlow(tester, s);
          expect(expiredTitle, findsOneWidget);
          expect(navBar, findsNothing);
          expect(
            s.hits.where(
              (p) =>
                  p.startsWith('/v1/reports') || p.startsWith('/v1/assistant'),
            ),
            isEmpty,
          );
        },
      );
    }

    for (final body in [
      {'status': 'frozen', 'paid_until': null},
      {'paid_until': '2026-10-28'},
    ]) {
      testWidgets('незнакомый статус ($body): интерфейс не блокируется', (
        tester,
      ) async {
        final s = Server()
          ..set('/v1/me', 200, {
            ...Server.meJson('active'),
            'subscription': body,
          });
        await pumpFlow(tester, s);
        expect(expiredTitle, findsNothing);
        expect(overviewTitle, findsOneWidget);
      });
    }

    testWidgets(
      'сервер без полей подписки и реквизитов: интерфейс не блокируется',
      (tester) async {
        final s = Server()
          ..set('/v1/me', 200, {'name': 'ООО Ромашка', 'industry': 'Розница'});
        await pumpFlow(tester, s);
        expect(overviewTitle, findsOneWidget);
      },
    );
  });

  group('данные исчезают и не мелькают', () {
    testWidgets(
      'показанный «Обзор»: после 403 на обновлении старого остатка нигде нет, после оплаты сначала загрузка, затем только новые данные',
      (tester) async {
        final s = Server();
        await pumpFlow(tester, s);
        expect(find.text(oldBalance), findsOneWidget);

        s.inactive('/v1/reports/balance');
        s.inactive('/v1/assistant/daily-insight');
        await pullToRefresh(tester);
        expect(expiredTitle, findsOneWidget);
        expect(find.text(oldBalance), findsNothing);
        expect(find.textContaining('Всё стабильно'), findsNothing);
        expect(find.text('Остаток денег'), findsNothing);

        // оплата подтверждена, и данные уже другие: прежний остаток не должен показаться ни в одном кадре
        s.set('/v1/me', 200, Server.meJson('active'));
        s.set('/v1/reports/balance', 200, balanceJson(200000000));
        s.set('/v1/assistant/daily-insight', 200, insightJson);
        await tester.tap(checkButton);
        var frames = 0;
        while (frames < 60) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            find.text(oldBalance),
            findsNothing,
            reason: 'старый остаток показан в кадре $frames',
          );
          frames++;
        }
        await tester.pumpAndSettle();
        expect(overviewTitle, findsOneWidget);
        expect(find.text(newBalance), findsOneWidget);
        expect(find.text(oldBalance), findsNothing);
        expect(expiredTitle, findsNothing);
      },
    );

    testWidgets(
      '«Сроки»: показанные сроки пропадают при 403 и не возвращаются из памяти',
      (tester) async {
        final s = Server();
        await pumpFlow(tester, s);
        await openTab(tester, 'Сроки');
        expect(find.text('Платежи контрагентам'), findsOneWidget);
        s.inactive('/v1/reports/deadlines');
        await pullToRefresh(tester);
        expect(expiredTitle, findsOneWidget);
        expect(find.text('Платежи контрагентам'), findsNothing);

        s.set('/v1/me', 200, Server.meJson('active'));
        s.set('/v1/reports/deadlines', 200, {
          'as_of': '2026-09-29',
          'items': [
            {
              'title': 'Аренда офиса',
              'due_date': '2026-10-10',
              'amount_kopecks': 1000000,
              'days_until_due': 11,
              'is_nearest': true,
            },
          ],
        });
        await tester.tap(checkButton);
        await tester.pumpAndSettle();
        // возврат всегда на «Обзор»; вкладка «Сроки» строится заново, прежних сроков в памяти нет
        expect(overviewTitle, findsOneWidget);
        await openTab(tester, 'Сроки');
        expect(find.text('Аренда офиса'), findsOneWidget);
        expect(find.text('Платежи контрагентам'), findsNothing);
      },
    );
  });

  group('«Проверить оплату»', () {
    testWidgets('оплачено: возврат на «Обзор» с загрузкой данных', (
      tester,
    ) async {
      final s = Server()..set('/v1/me', 200, Server.meJson('expired'));
      await pumpFlow(tester, s);
      expect(expiredTitle, findsOneWidget);
      s.set('/v1/me', 200, Server.meJson('active'));
      s.hits.clear();
      await tester.tap(checkButton);
      await tester.pumpAndSettle();
      expect(overviewTitle, findsOneWidget);
      expect(navBar, findsOneWidget);
      expect(
        s.hits,
        containsAll([
          '/v1/me',
          '/v1/reports/balance',
          '/v1/assistant/daily-insight',
        ]),
      );
      expect(find.text(oldBalance), findsOneWidget);
    });

    testWidgets('ещё не оплачено: остаёмся с пометкой, без перехода', (
      tester,
    ) async {
      final s = Server()..set('/v1/me', 200, Server.meJson('expired'));
      await pumpFlow(tester, s);
      await tester.tap(checkButton);
      await tester.pumpAndSettle();
      expect(expiredTitle, findsOneWidget);
      expect(find.text('Оплата пока не подтверждена.'), findsOneWidget);
      expect(checkButton, findsOneWidget);
    });

    testWidgets('нет связи: остаёмся, причина под кнопкой', (tester) async {
      final s = Server()..set('/v1/me', 200, Server.meJson('expired'));
      await pumpFlow(tester, s);
      s.set('/v1/me', 500, null);
      await tester.tap(checkButton);
      await tester.pumpAndSettle();
      expect(expiredTitle, findsOneWidget);
      expect(
        find.text('Сервер временно недоступен. Повторите чуть позже.'),
        findsOneWidget,
      );
    });

    testWidgets('401: экран кода с пояснением', (tester) async {
      final s = Server()..set('/v1/me', 200, Server.meJson('expired'));
      await pumpFlow(tester, s);
      s.set('/v1/me', 401, {'error': 'unauthorized'});
      await tester.tap(checkButton);
      await tester.pumpAndSettle();
      expect(find.text('Введите код активации'), findsOneWidget);
      expect(expiredTitle, findsNothing);
    });
  });

  group('возврат из фона', () {
    Future<void> background(
      WidgetTester tester,
      Duration away,
      AuthFixture f,
    ) async {
      final binding = tester.binding;
      for (final st in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        binding.handleAppLifecycleStateChanged(st);
      }
      f.now = f.now.add(away);
      for (final st in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        binding.handleAppLifecycleStateChanged(st);
      }
      await tester.pumpAndSettle();
    }

    testWidgets(
      'на экране оплаты оплата подтверждена, пока приложение было свёрнуто: «Обзор»',
      (tester) async {
        final s = Server()..set('/v1/me', 200, Server.meJson('expired'));
        final rig = await pumpFlow(tester, s);
        expect(expiredTitle, findsOneWidget);
        s.set('/v1/me', 200, Server.meJson('active'));
        await background(tester, const Duration(minutes: 1), rig.f);
        expect(overviewTitle, findsOneWidget);
        expect(expiredTitle, findsNothing);
      },
    );

    testWidgets('оплаты всё нет: экран на месте, без пометок и индикатора', (
      tester,
    ) async {
      final s = Server()..set('/v1/me', 200, Server.meJson('expired'));
      final rig = await pumpFlow(tester, s);
      await background(tester, const Duration(minutes: 1), rig.f);
      expect(expiredTitle, findsOneWidget);
      expect(find.byKey(const Key('payment-notice')), findsNothing);
      expect(find.byType(MoneyLoader), findsNothing);
    });

    testWidgets(
      'связи нет при возврате: экран оплаты остаётся, ошибок не показывает',
      (tester) async {
        final s = Server()..set('/v1/me', 200, Server.meJson('expired'));
        final rig = await pumpFlow(tester, s);
        s.set('/v1/me', 500, null);
        await background(tester, const Duration(minutes: 1), rig.f);
        expect(expiredTitle, findsOneWidget);
        expect(find.byKey(const Key('payment-notice')), findsNothing);
      },
    );
  });

  group('прежнее поведение', () {
    testWidgets('401 на запросе данных по-прежнему ведёт на экран кода', (
      tester,
    ) async {
      final s = Server()
        ..set('/v1/reports/balance', 401, {'error': 'unauthorized'});
      await pumpFlow(tester, s);
      expect(find.text('Введите код активации'), findsOneWidget);
    });

    testWidgets('всё в порядке: «Обзор» с данными и панелью', (tester) async {
      await pumpFlow(tester, Server());
      expect(overviewTitle, findsOneWidget);
      expect(navBar, findsOneWidget);
      expect(find.text(oldBalance), findsOneWidget);
      expect(expiredTitle, findsNothing);
    });

    testWidgets('«Ещё» показывает подписку из /me', (tester) async {
      await pumpFlow(tester, Server());
      await openTab(tester, 'Ещё');
      expect(find.text('Активна'), findsOneWidget);
      expect(
        find.text('Следующая оплата до 28$nbоктября${nb}2026'),
        findsOneWidget,
      );
      expect(find.text('@support_example'), findsOneWidget);
    });
  });
}
