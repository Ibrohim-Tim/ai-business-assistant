import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart'
    show Builder, Key, MaterialPage, Page, SizedBox, Widget;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../core/device/device_label.dart';
import '../features/auth/bloc/auth_cubit.dart';
import '../features/auth/bloc/auth_state.dart';
import '../features/auth/ui/code_screen.dart';
import '../features/auth/ui/lock_screen.dart';
import '../features/auth/ui/pin_setup_screens.dart';
import '../features/auth/ui/retry_screen.dart';
import '../features/auth/ui/splash_screen.dart';
import '../features/auth/ui/intro/intro_gate.dart';
import '../features/charts/bloc/chart_cubit.dart';
import '../features/charts/data/charts_api.dart';
import '../features/charts/data/charts_models.dart';
import '../features/chat/bloc/chat_cubit.dart';
import '../features/chat/data/chat_api.dart';
import '../features/chat/ui/chat_screen.dart';
import '../features/charts/ui/chart_details.dart';
import 'ui/detail_page.dart';
import '../features/charts/ui/charts_screen.dart';
import '../features/control/bloc/control_cubit.dart';
import '../features/control/data/control_api.dart';
import '../features/control/ui/control_screen.dart';
import '../features/control/ui/control_summary_card.dart';
import '../features/control/ui/finding_screen.dart';
import '../features/control/ui/quality_screen.dart';
import '../features/debts/bloc/debts_cubit.dart';
import '../features/debts/data/debts_api.dart';
import '../features/debts/data/debts_models.dart';
import '../features/debts/ui/debt_card_screen.dart';
import '../features/debts/ui/debts_screen.dart';
import '../features/deadlines/bloc/deadlines_cubit.dart';
import '../features/expenses/bloc/category_cubit.dart';
import '../features/expenses/bloc/expenses_cubit.dart';
import '../features/expenses/bloc/review_cubit.dart';
import '../features/expenses/data/expenses_api.dart';
import '../features/expenses/data/expenses_models.dart';
import '../features/expenses/ui/category_screen.dart';
import '../features/expenses/ui/expenses_screen.dart';
import '../features/expenses/ui/review_screen.dart';
import '../features/deadlines/data/deadlines_api.dart';
import '../features/deadlines/ui/deadlines_screen.dart';
import '../features/more/ui/more_screen.dart';
import '../features/money/bloc/money_cubit.dart';
import '../features/money/data/money_api.dart';
import '../features/money/ui/forecast_screen.dart';
import '../features/money/ui/money_flow_screen.dart';
import '../features/money/ui/money_screen.dart';
import '../features/settings/bloc/settings_cubit.dart';
import '../features/settings/data/settings_api.dart';
import '../features/settings/ui/change_pin_screen.dart';
import '../features/settings/ui/settings_screen.dart';
import '../features/subscription/ui/expired_screen.dart';
import '../features/overview/bloc/overview_cubit.dart';
import '../features/overview/data/overview_api.dart';
import '../core/state/section.dart';
import '../features/stores/bloc/stores_cubits.dart';
import '../features/stores/data/store_scope.dart';
import '../features/stores/data/stores_api.dart';
import '../features/stores/data/stores_models.dart';
import '../features/stores/ui/stores_screens.dart';
import '../features/messages/bloc/messages_cubit.dart';
import '../features/messages/data/messages_api.dart';
import '../features/tax/bloc/tax_cubits.dart';
import '../features/tax/data/tax_api.dart';
import '../features/tax/domain/tax_view.dart';
import '../features/tax/ui/tax_calendar_screen.dart';
import '../features/tax/ui/tax_screens.dart';
import '../features/overview/ui/overview_screen.dart';
import 'brand/brand_motion.dart' show statusScreenFade;
import 'brand_transitions.dart';
import 'shell.dart';

/// Вкладки основного экрана, в порядке [appDestinations]: «Обзор» (`/home`, он же маршрут по умолчанию после входа),
/// «Графики», «ИИ», «Сроки», «Ещё». Новая вкладка — новая ветка в [buildRouter], новый путь здесь и новая запись в
/// [appDestinations] на том же месте (тест сверяет длины и порядок). По индексу путь не берут: у каждой вкладки есть имя.
const String aiPath = '/ai';
const String deadlinesPath = '/deadlines';
const String morePath = '/more';

/// «Настройки» открываются из «Ещё» как подробности: без панели вкладок, «назад» на «Ещё».
const String settingsPath = '/more/settings';
const String moneyPath = '/more/money';
const String forecastDetailPath = '/more/money/forecast';
const String moneyFlowPath = '/more/money/flow';
const List<String> moneyPaths = [moneyPath, forecastDetailPath, moneyFlowPath];

/// «Налоги»: оценка УСН, расчёт по шагам и налоговый календарь (корень и два экрана под ним). Только у клиента с налоговым профилем.
const String taxPath = '/more/tax';
const String taxUsnPath = '/more/tax/usn';
const String taxCalendarPath = '/more/tax/calendar';
const List<String> taxPaths = [taxPath, taxUsnPath, taxCalendarPath];

/// «Магазины», карточка магазина (`?id=`) и «Сотрудники»: тестовая разбивка, только у клиента с такими данными (`has_split` в `/v1/dimensions`).
const String storesPath = '/more/stores';
const String storePath = '/more/stores/store';
const String employeesPath = '/more/stores/employees';
const List<String> storesPaths = [storesPath, storePath, employeesPath];

/// Смена кода входа из настроек (экран без панели вкладок).
const String settingsPinPath = '/more/settings/pin';

/// «Расходы» открываются из «Ещё» (`/more/expenses`) и из подробностей расходов на «Графиках» и «Обзоре» (`/charts/expenses/all`,
/// `/home/expenses/all`): экран, статья (`name`, `range`, `period` в запросе) и «Требует проверки» лежат под своим корнем.
const String expensesPath = '/more/expenses';
const String chartsExpensesAllPath = '/charts/expenses/all';
const String homeExpensesAllPath = '/home/expenses/all';
const List<String> expensesRoots = [
  expensesPath,
  chartsExpensesAllPath,
  homeExpensesAllPath,
];

/// Адрес экрана статьи под корнем [base] (путь экрана «Расходы»): название и период уходят в запросе, Cubit строится из них.
String expenseCategoryUri(
  String base,
  String name,
  String range,
  String? period,
) => Uri(
  path: '$base/category',
  queryParameters: {'name': name, 'range': range, 'period': ?period},
).toString();

/// Адрес «Требует проверки» под корнем [base].
String expenseReviewUri(String base) => '$base/review';

final List<String> expensesPaths = [
  for (final root in expensesRoots) ...[root, '$root/category', '$root/review'],
];

/// «Долги» (экран, заменивший «Кто должен») открываются из «Ещё» (`/more/debts`), из «Графиков» (`/charts/debts`) и из «Обзора»
/// (`/home/debts`): «назад» возвращает туда, откуда пришли. Карточка контрагента лежит под своим корнем (`<корень>/card`). Старые пути
/// дебиторки (`…/receivables`, список корзины) ведут на тот же экран.
const List<String> debtsRoots = ['/more/debts', '/charts/debts', '/home/debts'];
final List<String> debtsPaths = [
  for (final r in debtsRoots) ...[r, '$r/card'],
];

/// Корень «Долгов» по пути, с которого открывают экран: `/home/…` — «Обзор», `/charts/…` — «Графики», иначе «Ещё».
String debtsRootFor(String path) => path.startsWith('/home/')
    ? '/home/debts'
    : (path.startsWith('/charts/') ? '/charts/debts' : '/more/debts');

/// Адрес карточки контрагента под корнем [root]; сторона и имя уходят в запросе.
String debtCardUri(String root, String side, String name) => Uri(
  path: '$root/card',
  queryParameters: {'side': side, 'name': name},
).toString();

/// Адрес списка «Долги» стороны [side] под корнем [root].
String debtsUri(String root, String side) =>
    Uri(path: root, queryParameters: {'side': side}).toString();

/// «Контроль учёта» открывается из «Ещё» и с карточки «Обзора»: список находок, находка (`key` в запросе) и «Качество данных».
const String controlPath = '/more/control';
const String controlFindingPath = '/more/control/finding';
const String controlQualityPath = '/more/control/quality';

/// Адрес находки: ключ уходит в запросе (в нём бывают пробелы и «|»).
String controlFindingUri(String key) =>
    Uri(path: controlFindingPath, queryParameters: {'key': key}).toString();

const List<String> controlPaths = [
  controlPath,
  controlFindingPath,
  controlQualityPath,
];
const List<String> tabPaths = [
  '/home',
  '/charts',
  aiPath,
  deadlinesPath,
  morePath,
];

/// Подробности (макеты 2–5 и «Прибыль»): экраны без панели вкладок, с кнопкой «назад». Один и тот же набор экранов лежит в двух
/// ветках: под вкладкой «Графики» (`/charts/…`, «назад» на «Графики») и под вкладкой «Обзор» (`/home/…`, «назад» на «Обзор»,
/// положение прокрутки «Обзора» сохраняется). Перехода из карточки «Доходы и расходы» нет. Допустимы только перечисленные пути
/// (не префикс).
const String chartsPathRoot = '/charts';
const String chartsBalancePath = '/charts/balance';
const String chartsExpensesPath = '/charts/expenses';
const String chartsReceivablesPath = '/charts/receivables';
const String chartsPaymentsPath = '/charts/payments';
const String chartsProfitPath = '/charts/profit';
const List<String> chartDetailPaths = [
  chartsBalancePath,
  chartsExpensesPath,
  chartsReceivablesPath,
  chartsPaymentsPath,
  chartsProfitPath,
];

const String homePathRoot = '/home';
const String homeBalancePath = '/home/balance';
const String homeExpensesPath = '/home/expenses';
const String homeReceivablesPath = '/home/receivables';
const String homePaymentsPath = '/home/payments';
const String homeProfitPath = '/home/profit';
const List<String> homeDetailPaths = [
  homeBalancePath,
  homeExpensesPath,
  homeReceivablesPath,
  homePaymentsPath,
  homeProfitPath,
];

/// Список должников одной корзины «Кто должен» лежит на уровень глубже подробностей дебиторки: `/charts/receivables/<корзина>` и
/// `/home/receivables/<корзина>`. Допустимы только шесть известных корзин (`agingBucketKeys`), любой другой хвост уводит на «Обзор».
String chartsDebtorsPath(String bucket) => '$chartsReceivablesPath/$bucket';
String homeDebtorsPath(String bucket) => '$homeReceivablesPath/$bucket';
final List<String> chartsDebtorsPaths = [
  for (final k in agingBucketKeys) chartsDebtorsPath(k),
];
final List<String> homeDebtorsPaths = [
  for (final k in agingBucketKeys) homeDebtorsPath(k),
];

/// Путь допустим вошедшему: вкладка или подробности (из «Графиков» или из «Обзора»), в том числе список должников корзины.
bool isSignedInPath(String path) =>
    tabPaths.contains(path) || isDetailPath(path);

/// Подробности: панель вкладок на них скрыта.
bool isDetailPath(String path) =>
    path == settingsPath ||
    path == settingsPinPath ||
    expensesPaths.contains(path) ||
    debtsPaths.contains(path) ||
    moneyPaths.contains(path) ||
    taxPaths.contains(path) ||
    storesPaths.contains(path) ||
    controlPaths.contains(path) ||
    chartDetailPaths.contains(path) ||
    homeDetailPaths.contains(path) ||
    chartsDebtorsPaths.contains(path) ||
    homeDebtorsPaths.contains(path);

/// Откуда открыты подробности: от этого зависят подпись кнопки «назад» и запасной переход, когда под экраном нет вкладки.
enum DetailOrigin { charts, overview }

/// Происхождение по префиксу пути: `/home/…` — «Обзор», всё остальное — «Графики».
DetailOrigin detailOriginOf(String path) => path.startsWith('$homePathRoot/')
    ? DetailOrigin.overview
    : DetailOrigin.charts;

/// Единственный допустимый маршрут для состояния сессии (при неактивной подписке — экран «Оплата истекла»). Для вошедшего это начальный маршрут; любая вкладка из [tabPaths]
/// тоже допустима (см. `redirect`).
String pathFor(AuthState state) => switch (state) {
  AuthStarting() || AuthConnecting() => '/start',
  AuthNeedsCode() => '/code',
  AuthLocked() => '/lock',
  AuthCreatingPin() => '/create-pin',
  AuthConfirmingPin() => '/confirm-pin',
  AuthOfferingFaceId() => '/face-id',
  AuthUnavailable() => '/unavailable',
  AuthAuthenticated() => '/home',
  AuthSubscriptionInactive() => '/expired',
};

/// Экраны первого входа: код активации, создание кода, повтор кода, предложение Face ID. Пока идёт вход, подключение сессии
/// (загрузка профиля) остаётся на последнем из них, а не уступает место заставке.
const List<String> loginFlowPaths = [
  '/code',
  '/create-pin',
  '/confirm-pin',
  '/face-id',
];

/// Уведомляет go_router о смене состояния сессии.
class AuthRefresh extends ChangeNotifier {
  AuthRefresh(Stream<AuthState> states, AuthState initial) : current = initial {
    _inLoginFlow = _isLoginFlowState(initial);
    _subscription = states.listen((state) {
      // сначала запоминаем, откуда пришли: страницы маршрутов строятся уже после уведомления
      cameFromLogin = _inLoginFlow;
      // вход: экран кода и «подключение» сразу после него (профиль грузится, экран кода остаётся на месте)
      _inLoginFlow =
          _isLoginFlowState(state) || (state is AuthConnecting && _inLoginFlow);
      current = state;
      notifyListeners();
    });
  }

  static bool _isLoginFlowState(AuthState state) =>
      state is AuthNeedsCode ||
      state is AuthCreatingPin ||
      state is AuthConfirmingPin ||
      state is AuthOfferingFaceId;

  /// Состояние сессии сейчас и до последней смены.
  AuthState current;

  /// Предыдущее состояние было входом (экран кода или загрузка профиля сразу после кода): «Обзор» открывается после активации
  /// и проявляется за [entryToWelcomeFade] (поверх оболочки приветствие), а не за [splashToHomeTransition].
  bool cameFromLogin = false;
  bool _inLoginFlow = false;

  /// Идёт вход: сессия подключается сразу после последнего экрана входа (код активации, создание и повтор своего кода,
  /// предложение Face ID). Он остаётся на месте (с индикатором в кнопке), а не уступает место заставке: иначе была бы заставка
  /// вместо кросс-фейда на «Обзор».
  bool get connectingAfterCode => current is AuthConnecting && _inLoginFlow;

  late final StreamSubscription<AuthState> _subscription;

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}

/// Страница детали: обычный переход со сдвигом и жестом «назад» от левого края на iOS. Без своего `MaterialPage` go_router внутри
/// вложенной ветки собирает страницы без перехода и без жеста (проверено тестом).
Page<void> _detailPage(GoRouterState state, Widget child) => MaterialPage<void>(
  key: state.pageKey,
  child: DetailOriginScope(
    origin: detailOriginOf(state.uri.path),
    child: child,
  ),
);

/// Обычная страница внутреннего экрана: тот же сдвиг и жест «назад», что у [_detailPage] (их даёт тема, `appPageTransitionsTheme`).
/// Маршрут с `builder:` внутри ветки вкладки получал страницу без перехода (длительность 0, проверено охранным тестом
/// `route_transitions_guard_test.dart`), поэтому все внутренние экраны строятся только через `pageBuilder:` и этот помощник.
Page<T> _materialPage<T>(GoRouterState state, Widget child) =>
    MaterialPage<T>(key: state.pageKey, child: child);

/// Страница списка должников корзины: свой Cubit на каждое открытие (один запрос), закрывается вместе со страницей.
/// Экран «Долги»: сторона из запроса (по умолчанию «Мне должны»), фильтр запоминается; старые корзины просрочки открывают его с
/// фильтром «Просроченные». Без DebtsApi (только тесты других экранов) страница пуста; приложение его всегда передаёт.
Page<void> _debtsPage(
  GoRouterState state,
  DebtsApi? api, {
  DebtSide? side,
  DebtFilter? filter,
}) {
  final root = debtsRootFor(state.uri.path);
  return MaterialPage<void>(
    key: state.pageKey,
    child: api == null
        ? const SizedBox.shrink(key: Key('debts-disabled'))
        : BlocProvider(
            create: (context) => DebtsCubit(
              api: api,
              query: debtQueryFromSettings(
                context.read<SettingsCubit>(),
                side ??
                    DebtSide.fromCode(state.uri.queryParameters['side']) ??
                    DebtSide.customers,
                filter: filter,
              ),
            )..load(),
            child: DebtsScreen(root: root),
          ),
  );
}

/// Карточка контрагента «Долгов».
Page<void> _debtCardPage(GoRouterState state, DebtsApi? api) {
  final root = debtsRootFor(state.uri.path);
  final name = state.uri.queryParameters['name'] ?? '';
  final side = DebtSide.fromCode(state.uri.queryParameters['side']);
  return MaterialPage<void>(
    key: state.pageKey,
    child: api == null || name.isEmpty || side == null
        ? const SizedBox.shrink(key: Key('debts-disabled'))
        : BlocProvider(
            create: (_) =>
                DebtCardCubit(api: api, side: side, name: name)..load(),
            child: DebtCardScreen(root: root, name: name),
          ),
  );
}

/// Маршруты «Долгов» под корнем [path] (без начального слэша не нужен: корень задаёт родитель).
GoRoute _debtsRoute(String path, DebtsApi? debtsApi) => GoRoute(
  path: path,
  pageBuilder: (_, state) => _debtsPage(state, debtsApi),
  routes: [
    GoRoute(
      path: 'card',
      pageBuilder: (_, state) => _debtCardPage(state, debtsApi),
    ),
  ],
);

/// Экраны «Расходы» (сам экран, статья и «Требует проверки») по пути [path]: открываются из «Ещё» (`/more/expenses`) и из подробностей
/// расходов на «Графиках» и «Обзоре» (`…/expenses/all`), чтобы «назад» возвращало туда, откуда пришли. Без ExpensesApi (только тесты других
/// экранов) страницы пусты; приложение его всегда передаёт.
GoRoute _expensesRoute(String path, ExpensesApi? expensesApi) => GoRoute(
  path: path,
  pageBuilder: (_, state) => MaterialPage<void>(
    key: state.pageKey,
    // без ExpensesApi (только тесты других экранов) страница пуста; приложение его всегда передаёт
    child: expensesApi == null
        ? const SizedBox.shrink(key: Key('expenses-disabled'))
        : BlocProvider(
            create: (_) => ExpensesCubit(api: expensesApi)..load(),
            child: const ExpensesScreen(),
          ),
  ),
  routes: [
    GoRoute(
      path: 'category',
      pageBuilder: (_, state) {
        final name = state.uri.queryParameters['name'] ?? '';
        final range = ExpensesRange.values.firstWhere(
          (r) => r.key == state.uri.queryParameters['range'],
          orElse: () => ExpensesRange.month,
        );
        return MaterialPage<void>(
          key: state.pageKey,
          child: expensesApi == null || name.isEmpty
              ? const SizedBox.shrink(key: Key('expenses-disabled'))
              : BlocProvider(
                  create: (_) => CategoryCubit(
                    api: expensesApi,
                    name: name,
                    range: range,
                    period: state.uri.queryParameters['period'],
                  )..load(),
                  child: CategoryScreen(displayName: name),
                ),
        );
      },
    ),
    GoRoute(
      path: 'review',
      pageBuilder: (_, state) => MaterialPage<void>(
        key: state.pageKey,
        child: expensesApi == null
            ? const SizedBox.shrink(key: Key('expenses-disabled'))
            : BlocProvider(
                create: (_) => ReviewCubit(api: expensesApi)..load(),
                child: const ReviewScreen(),
              ),
      ),
    ),
  ],
);

GoRoute _moneyRoute(MoneyApi? api) => GoRoute(
  path: 'money',
  pageBuilder: (_, state) => _materialPage<void>(
    state,
    api == null
        ? const SizedBox.shrink()
        : BlocProvider(
            create: (_) => ForecastCubit(api, 30)..load(),
            child: const MoneyScreen(),
          ),
  ),
  routes: [
    GoRoute(
      path: 'forecast',
      pageBuilder: (_, state) {
        final horizon = int.tryParse(
          state.uri.queryParameters['horizon'] ?? '',
        );
        return _materialPage<void>(
          state,
          api == null
              ? const SizedBox.shrink()
              : BlocProvider(
                  create: (_) => ForecastCubit(
                    api,
                    [60, 90].contains(horizon) ? horizon! : 30,
                  )..load(),
                  child: const ForecastScreen(),
                ),
        );
      },
    ),
    GoRoute(
      path: 'flow',
      pageBuilder: (_, state) => _materialPage<void>(
        state,
        api == null
            ? const SizedBox.shrink()
            : BlocProvider(
                create: (_) => MoneyFlowCubit(api)..load(),
                child: MoneyFlowScreen(
                  showWithdrawals:
                      state.uri.queryParameters['show'] == 'withdrawals',
                ),
              ),
      ),
    ),
  ],
);

GoRoute _storesRoute(StoresApi? api, StoreScope? scope) => GoRoute(
  path: 'stores',
  pageBuilder: (_, state) => _materialPage<void>(
    state,
    api == null
        ? const SizedBox.shrink()
        : BlocProvider(
            create: (_) =>
                StoresOverviewCubit(api, scope ?? StoreScope())..load(),
            child: const StoresScreen(),
          ),
  ),
  routes: [
    GoRoute(
      path: 'store',
      pageBuilder: (_, state) {
        final id = state.uri.queryParameters['id'];
        return _materialPage<void>(
          state,
          api == null || id == null
              ? const SizedBox.shrink()
              : BlocProvider(
                  create: (_) => StoreCardCubit(api, id)..load(),
                  child: const StoreScreen(),
                ),
        );
      },
    ),
    GoRoute(
      path: 'employees',
      pageBuilder: (_, state) => _materialPage<void>(
        state,
        api == null
            ? const SizedBox.shrink()
            : BlocProvider(
                create: (_) => EmployeesCubit(api)..load(),
                child: const EmployeesScreen(),
              ),
      ),
    ),
  ],
);

GoRoute _taxRoute(TaxApi? api, MessagesApi? messages) => GoRoute(
  path: 'tax',
  pageBuilder: (_, state) => _materialPage<void>(
    state,
    api == null
        ? const SizedBox.shrink()
        : MultiBlocProvider(
            providers: [
              BlocProvider(create: (_) => TaxOverviewCubit(api)..load()),
              BlocProvider(
                create: (_) => MessagesCubit(messages, 'tax')..load(),
              ),
            ],
            child: const TaxScreen(),
          ),
  ),
  routes: [
    GoRoute(
      path: 'usn',
      pageBuilder: (_, state) {
        final raw = state.uri.queryParameters['period'];
        final period = taxPeriodOptions.any((o) => o.$1 == raw) ? raw! : 'year';
        return _materialPage<void>(
          state,
          api == null
              ? const SizedBox.shrink()
              : MultiBlocProvider(
                  providers: [
                    BlocProvider(
                      create: (_) => TaxUsnCubit(api, period)..load(),
                    ),
                    BlocProvider(
                      create: (_) =>
                          MessagesCubit(messages, 'tax_usn', period: period)
                            ..load(),
                    ),
                  ],
                  child: const TaxUsnScreen(),
                ),
        );
      },
    ),
    GoRoute(
      path: 'calendar',
      pageBuilder: (_, state) => _materialPage<void>(
        state,
        api == null
            ? const SizedBox.shrink()
            : BlocProvider(
                create: (_) => TaxCalendarCubit(api)..load(),
                child: const TaxCalendarScreen(),
              ),
      ),
    ),
  ],
);

/// Дочерние маршруты подробностей: одни и те же пять экранов под `/charts` и под `/home`; у дебиторки ещё список должников корзины.
List<GoRoute> _detailRoutes(
  ChartsApi chartsApi,
  ExpensesApi? expensesApi,
  DebtsApi? debtsApi,
) => [
  GoRoute(
    path: 'balance',
    pageBuilder: (_, state) => _detailPage(state, const BalanceDetailScreen()),
  ),
  GoRoute(
    path: 'expenses',
    pageBuilder: (_, state) => _detailPage(state, const ExpensesDetailScreen()),
    routes: [_expensesRoute('all', expensesApi)],
  ),
  _debtsRoute('debts', debtsApi),
  GoRoute(
    path: 'receivables',
    pageBuilder: (_, state) =>
        _debtsPage(state, debtsApi, side: DebtSide.customers),
    routes: [
      GoRoute(
        path: ':bucket',
        pageBuilder: (_, state) {
          final bucket = state.pathParameters['bucket'] ?? '';
          return _debtsPage(
            state,
            debtsApi,
            side: DebtSide.customers,
            filter: bucket.startsWith('overdue') ? DebtFilter.overdue : null,
          );
        },
      ),
    ],
  ),
  GoRoute(
    path: 'payments',
    pageBuilder: (_, state) => _detailPage(state, const PaymentsDetailScreen()),
  ),
  GoRoute(
    path: 'profit',
    pageBuilder: (_, state) => _detailPage(state, const ProfitDetailScreen()),
  ),
];

/// Cubit данных «Графиков» и подробностей: пять рядов (по одному на запрос, «Доходы и расходы» с «Прибылью» делят `cashflow`) и
/// «прошлый месяц» расходов. Стоят над оболочкой, поэтому «Обзор» и «Графики» читают одни и те же. Создаются лениво: Cubit
/// появляется и грузится, когда его первый раз прочитал экран (вкладка «Графики» читает все пять, подробности из «Обзора» — только
/// свой). Закрываются вместе с оболочкой: блокировка, выход и «Оплата истекла» уводят из неё, данные пропадают.
Widget _withChartCubits(
  ChartsApi chartsApi,
  Widget child, {
  ControlApi? controlApi,
  StoresApi? storesApi,
  StoreScope? storeScope,
  StoreFilterStore? storeFilterStore,
}) => MultiBlocProvider(
  providers: [
    // справочники магазинов и общий фильтр магазина: фильтр сам сбрасывается, если магазина у клиента нет
    if (storesApi != null)
      BlocProvider(create: (_) => DimensionsCubit(storesApi)..load()),
    if (storesApi != null)
      BlocProvider(
        create: (_) => StoreFilterCubit(
          storeFilterStore ?? MemoryStoreFilterStore(),
          storeScope ?? StoreScope(),
        )..restore(),
      ),
    // число важных находок «Контроля учёта»: одно на карточку «Обзора» и строку «Ещё»; создаётся, когда его первый раз прочитал экран
    if (controlApi != null)
      BlocProvider(create: (_) => ControlSummaryCubit(api: controlApi)..load()),
    BlocProvider(
      create: (_) =>
          ChartCubit<BalanceChart>(loader: (m) => chartsApi.balance(months: m))
            ..load(),
    ),
    BlocProvider(
      create: (_) => ChartCubit<CashflowChart>(
        loader: (m) => chartsApi.cashflow(months: m),
      )..load(),
    ),
    BlocProvider(
      create: (_) => ChartCubit<ExpensesChart>(
        loader: (_) => chartsApi.expensesByCategory(),
      )..load(),
    ),
    BlocProvider(
      create: (_) =>
          ChartCubit<AgingChart>(loader: (_) => chartsApi.receivablesAging())
            ..load(),
    ),
    BlocProvider(
      create: (_) =>
          ChartCubit<PaymentsChart>(loader: (_) => chartsApi.payments30d())
            ..load(),
    ),
    BlocProvider(
      create: (_) =>
          ExpensesLastMonthCubit(loader: (_) => chartsApi.expensesLastMonth())
            ..load(),
    ),
  ],
  child: storesApi == null
      ? child
      : MultiBlocListener(
          listeners: [
            // справочники пришли: выбранного магазина нет — фильтр сбрасывается на «все магазины»
            BlocListener<DimensionsCubit, Section<Dimensions>>(
              listenWhen: (a, b) => a.data != b.data,
              listener: (context, state) {
                final data = state.data;
                if (data != null) {
                  context.read<StoreFilterCubit>().reconcile(data);
                }
              },
            ),
            // сохранённый выбор прочитан позже справочников: проверяется так же
            BlocListener<StoreFilterCubit, Set<String>>(
              listener: (context, _) {
                final data = context.read<DimensionsCubit>().state.data;
                if (data != null) {
                  context.read<StoreFilterCubit>().reconcile(data);
                }
              },
            ),
          ],
          child: child,
        ),
);

/// Название компании для карточки «Обзора»: из профиля вошедшего, иначе `null`.
String? _companyName(AuthCubit auth) {
  final state = auth.state;
  return state is AuthAuthenticated ? state.profile.name : null;
}

/// Маршруты зависят только от состояния сессии: любой другой путь перенаправляется на допустимый.
GoRouter buildRouter(
  AuthCubit auth, {
  required OverviewApi overviewApi,
  required DeadlinesApi deadlinesApi,
  required ChartsApi chartsApi,
  ChatApi? chatApi,
  ExpensesApi? expensesApi,
  ControlApi? controlApi,
  SettingsApi? settingsApi,
  DebtsApi? debtsApi,
  MoneyApi? moneyApi,
  TaxApi? taxApi,
  MessagesApi? messagesApi,
  StoresApi? storesApi,
  StoreScope? storeScope,
  StoreFilterStore? storeFilterStore,
  Future<String> Function() readLabel = readDeviceLabel,
  IntroGate? introGate,
  SplashGate? splash,
}) {
  final refresh = AuthRefresh(auth.stream, auth.state);
  // Готовность «Обзора» для слоя приветствия: Cubit «Обзора» сообщает о своей загрузке, слой её дожидается.
  final gate = introGate ?? IntroGate();
  return GoRouter(
    initialLocation: splash != null && !splash.done
        ? '/start'
        : pathFor(auth.state),
    refreshListenable: splash == null
        ? refresh
        : Listenable.merge([refresh, splash]),
    redirect: (context, state) {
      // Холодный старт: заставка держится, пока не отыграет (не короче 700 мс), что бы ни решило состояние сессии.
      if (splash != null && !splash.done) {
        return state.matchedLocation == '/start' ? null : '/start';
      }
      // После последнего шага входа сессия подключается, а его экран остаётся (индикатор в кнопке): переход сразу на «Обзор», без
      // заставки.
      if (refresh.connectingAfterCode &&
          loginFlowPaths.contains(state.matchedLocation)) {
        return null;
      }
      final allowed = pathFor(auth.state);
      // Вошедший может быть на любой вкладке; остальным допустим ровно один маршрут.
      if (auth.state is AuthAuthenticated) {
        return isSignedInPath(state.matchedLocation) ? null : allowed;
      }
      return state.matchedLocation == allowed ? null : allowed;
    },
    routes: [
      GoRoute(
        path: '/start',
        builder: (_, _) => SplashScreen(gate: splash),
      ),
      // Вход: кросс-фейд (фон перетекает из бирюзового заставки в градиент), надпись летит общим элементом.
      GoRoute(
        path: '/code',
        pageBuilder: (context, state) => fadePage(
          state: state,
          duration: motionDuration(context, splashToLoginTransition),
          child: CodeScreen(readLabel: readLabel),
        ),
      ),
      // Свой код входа: создание, повтор, предложение Face ID (первый вход) и ввод кода (блокировка). Обычное затухание между ними.
      GoRoute(
        path: '/create-pin',
        pageBuilder: (context, state) => fadePage(
          state: state,
          duration: motionDuration(context, pinFlowTransition),
          child: const CreatePinScreen(),
        ),
      ),
      GoRoute(
        path: '/confirm-pin',
        pageBuilder: (context, state) => fadePage(
          state: state,
          duration: motionDuration(context, pinFlowTransition),
          child: const ConfirmPinScreen(),
        ),
      ),
      GoRoute(
        path: '/face-id',
        pageBuilder: (context, state) => fadePage(
          state: state,
          duration: motionDuration(context, pinFlowTransition),
          child: const FaceIdOfferScreen(),
        ),
      ),
      // Экран кода при блокировке рисует слой приветствия (`IntroLayer`) поверх навигатора; маршрут только держит место и появляется
      // сразу, без затухания (иначе поверх уходящего «Обзора» были бы видны его данные: условие 7И).
      GoRoute(
        path: '/lock',
        pageBuilder: (context, state) => fadePage(
          state: state,
          duration: Duration.zero,
          child: const LockScreen(),
        ),
      ),
      GoRoute(
        path: '/unavailable',
        pageBuilder: (context, state) => fadePage(
          state: state,
          duration: motionDuration(context, statusScreenFade),
          child: const RetryScreen(),
        ),
      ),
      // «Оплата истекла» вне оболочки вкладок: без нижней панели, а Cubit вкладок закрываются вместе с оболочкой.
      GoRoute(
        path: '/expired',
        pageBuilder: (context, state) => fadePage(
          state: state,
          duration: motionDuration(context, statusScreenFade),
          child: ExpiredScreen(settingsApi: settingsApi),
        ),
      ),
      // Оболочка вкладок: у каждой ветки свой навигатор, состояние вкладки сохраняется при переключении. Cubit «Обзора» и
      // «Сроков» живут ровно столько, сколько их ветка; Cubit графиков стоят над оболочкой (см. [_withChartCubits]). При
      // блокировке или выходе роутер уводит из оболочки, все Cubit закрываются и данные пропадают, после разблокировки
      // загружаются заново. Ветка строится при первом открытии вкладки: «Сроки» грузятся, когда их впервые открыли.
      StatefulShellRoute(
        // Единая точка входа в приложение после входа и после заставки: кросс-фейд без сдвига. После активации поверх оболочки
        // лежит приветствие с именем (`WelcomeHost`): оболочка строится под ним, «Обзор» грузит данные, пока оно идёт. Приветствие
        // (полное после активации, короткое после разблокировки) показывается один раз: Cubit отдаёт его одним вызовом и сам решает, когда оно есть.
        pageBuilder: (context, state, shell) => fadePage(
          state: state,
          // под слоем приветствия переход не виден (слой непрозрачен), без него обычный кросс-фейд
          duration: refresh.cameFromLogin || auth.hasWelcome
              ? Duration.zero
              : motionDuration(context, splashToHomeTransition),
          child: _withChartCubits(
            chartsApi,
            AppShell(
              navigationShell: shell,
              showNavBar: !isDetailPath(state.uri.path),
            ),
            controlApi: controlApi,
            storesApi: storesApi,
            storeScope: storeScope,
            storeFilterStore: storeFilterStore,
          ),
        ),
        // Смена вкладки: новая проступает над прежней (`TabCrossFade`), ветки живут как в IndexedStack.
        navigatorContainerBuilder: (context, shell, children) =>
            TabCrossFade(currentIndex: shell.currentIndex, children: children),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: homePathRoot,
                builder: (_, _) => BlocProvider(
                  create: (_) {
                    final cubit = OverviewCubit(api: overviewApi)..load();
                    gate.watch(cubit);
                    return cubit;
                  },
                  child: OverviewScreen(
                    companyName: _companyName(auth),
                    stage: gate.stage,
                    controlCard: controlApi == null
                        ? null
                        : Builder(
                            builder: (context) => ControlSummaryCard(
                              // push, а не go: экран открывается поверх «Обзора» (ветка «Ещё» не трогается), «назад» возвращает на «Обзор»
                              onOpen: () => context.push(
                                controlPath,
                                extra: DetailBack.origin(DetailOrigin.overview),
                              ),
                            ),
                          ),
                  ),
                ),
                routes: _detailRoutes(chartsApi, expensesApi, debtsApi),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: chartsPathRoot,
                builder: (_, _) => const ChartsScreen(),
                routes: _detailRoutes(chartsApi, expensesApi, debtsApi),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: aiPath,
                // Cubit чата живёт, пока жива ветка: при уходе из оболочки он закрывается, чат после входа пуст.
                // без ChatApi (только тесты других вкладок) вкладка пуста; приложение его всегда передаёт (страж main_test)
                builder: (_, _) => chatApi == null
                    ? const SizedBox.shrink(key: Key('chat-disabled'))
                    : BlocProvider(
                        create: (_) => ChatCubit(api: chatApi),
                        child: const ChatScreen(),
                      ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: deadlinesPath,
                builder: (_, _) => BlocProvider(
                  create: (_) => DeadlinesCubit(api: deadlinesApi)..load(),
                  child: const DeadlinesScreen(),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: morePath,
                builder: (_, _) => MoreScreen(
                  controlCounter: controlApi != null,
                  showMoney: moneyApi != null,
                  showTax: taxApi != null,
                  showStores: storesApi != null,
                ),
                routes: [
                  GoRoute(
                    path: 'debts',
                    pageBuilder: (_, state) => _debtsPage(state, debtsApi),
                    routes: [
                      GoRoute(
                        path: 'card',
                        pageBuilder: (_, state) =>
                            _debtCardPage(state, debtsApi),
                      ),
                    ],
                  ),
                  _moneyRoute(moneyApi),
                  _taxRoute(taxApi, messagesApi),
                  _storesRoute(storesApi, storeScope),
                  GoRoute(
                    path: 'settings',
                    pageBuilder: (_, state) => MaterialPage<void>(
                      key: state.pageKey,
                      child: SettingsScreen(api: settingsApi),
                    ),
                    routes: [
                      GoRoute(
                        path: 'pin',
                        pageBuilder: (_, state) => MaterialPage<bool>(
                          key: state.pageKey,
                          child: const ChangePinScreen(),
                        ),
                      ),
                    ],
                  ),
                  GoRoute(
                    path: 'control',
                    pageBuilder: (_, state) => MaterialPage<void>(
                      key: state.pageKey,
                      // без ControlApi (только тесты других экранов) страница пуста; приложение его всегда передаёт
                      child: controlApi == null
                          ? const SizedBox.shrink(key: Key('control-disabled'))
                          : BlocProvider(
                              create: (_) =>
                                  ControlListCubit(api: controlApi)..load(),
                              child: const ControlScreen(),
                            ),
                    ),
                    routes: [
                      GoRoute(
                        path: 'finding',
                        pageBuilder: (_, state) {
                          final key = state.uri.queryParameters['key'] ?? '';
                          return MaterialPage<void>(
                            key: state.pageKey,
                            child: controlApi == null || key.isEmpty
                                ? const SizedBox.shrink(
                                    key: Key('control-disabled'),
                                  )
                                : BlocProvider(
                                    create: (_) =>
                                        FindingCubit(api: controlApi, key: key)
                                          ..load(),
                                    child: const FindingScreen(),
                                  ),
                          );
                        },
                      ),
                      GoRoute(
                        path: 'quality',
                        pageBuilder: (_, state) => MaterialPage<void>(
                          key: state.pageKey,
                          child: controlApi == null
                              ? const SizedBox.shrink(
                                  key: Key('control-disabled'),
                                )
                              : BlocProvider(
                                  create: (_) =>
                                      QualityCubit(api: controlApi)..load(),
                                  child: const QualityScreen(),
                                ),
                        ),
                      ),
                    ],
                  ),
                  _expensesRoute('expenses', expensesApi),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
