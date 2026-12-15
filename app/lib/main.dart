import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app/app.dart';
import 'app/config_error_screen.dart';
import 'app/session_client.dart';
import 'core/config/api_config.dart';
import 'core/notifications/reminder_scheduler.dart';
import 'core/storage/first_name_store.dart';
import 'core/storage/install_marker.dart';
import 'core/storage/pin_store.dart';
import 'core/storage/settings_store.dart';
import 'core/storage/token_store.dart';
import 'core/time/app_clock.dart';
import 'features/auth/bloc/auth_cubit.dart';
import 'features/auth/data/auth_api.dart';
import 'features/auth/data/biometrics.dart';
import 'features/auth/domain/pin_hasher.dart';
import 'features/charts/data/charts_api.dart';
import 'features/chat/data/chat_api.dart';
import 'features/control/data/control_api.dart';
import 'features/expenses/data/expenses_api.dart';
import 'features/deadlines/data/deadlines_api.dart';
import 'features/overview/data/overview_api.dart';
import 'features/debts/data/debts_api.dart';
import 'features/money/data/money_api.dart';
import 'features/stores/data/store_scope.dart';
import 'features/stores/data/stores_api.dart';
import 'features/messages/data/messages_api.dart';
import 'features/settings/bloc/reminder_prefs_cubit.dart';
import 'features/settings/data/reminder_prefs.dart';
import 'features/tax/data/tax_api.dart';
import 'features/settings/bloc/settings_cubit.dart';
import 'features/settings/data/settings_api.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Настройки читаются до первого кадра: тёмная тема не вспыхивает светлой на холодном старте.
  final settings = await SettingsCubit.restore(PreferencesSettingsStore());
  startApp(settings: settings);
}

/// Собирает зависимости и запускает приложение. Параметр [clock] нужен только сквозным тестам на симуляторе
/// (`integration_test/`): они сдвигают часы, пока приложение в фоне, и так проверяют повторную блокировку без реального
/// ожидания. Без параметра используются системные часы, поведение приложения то же, что у прежнего `main`. Одни и те же часы
/// получают сессия и экраны (плашка «Данные могли устареть» считает «сегодня» по ним).
/// Возвращает сессию; `null`, если адрес сервера настроен неверно (тогда показан экран ошибки настройки).
AuthCubit? startApp({DateTime Function()? clock, SettingsCubit? settings}) {
  final ApiConfig config;
  try {
    config = ApiConfig.fromEnvironment();
  } on ApiConfigException catch (e) {
    runApp(ConfigErrorApp(problem: e.problem));
    return null;
  }

  final now = clock ?? systemNow;
  // выбранный магазин общего фильтра: один объект на «Расходы» (запросы) и сам фильтр (выбор)
  final storeScope = StoreScope();
  late final AuthCubit auth;
  final client = buildSessionClient(
    baseUrl: config.baseUrl,
    httpClient: http.Client(),
    auth: () => auth,
  );
  auth = AuthCubit(
    tokens: SecureTokenStore(),
    names: SecureFirstNameStore(),
    marker: PreferencesInstallMarker(),
    pins: SecurePinStore(),
    hasher: Pbkdf2PinHasher(),
    biometrics: LocalAuthBiometrics(),
    api: AuthApi(client),
    clock: now,
  );

  runApp(
    AssistantApp(
      auth: auth,
      overview: OverviewApi(client, storeScope: storeScope),
      deadlines: DeadlinesApi(client),
      charts: ChartsApi(client, storeScope: storeScope),
      chat: ChatApi(client),
      expenses: ExpensesApi(client, storeScope: storeScope),
      control: ControlApi(client),
      settingsApi: SettingsApi(client),
      debts: DebtsApi(client),
      money: MoneyApi(client),
      tax: TaxApi(client),
      messages: MessagesApi(client),
      reminderPrefs: ReminderPrefsCubit(SharedPrefsReminderPrefsStore()),
      stores: StoresApi(client),
      storeScope: storeScope,
      storeFilter: SharedPrefsStoreFilterStore(),
      reminders: MethodChannelReminderScheduler(),
      settings: settings,
      clock: AppClock(now),
    ),
  );
  auth.start();
  return auth;
}
