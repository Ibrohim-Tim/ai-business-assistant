import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../core/device/device_label.dart';
import '../core/time/app_clock.dart';
import '../features/auth/bloc/auth_cubit.dart';
import '../features/auth/bloc/auth_state.dart';
import '../features/auth/ui/intro/intro_gate.dart';
import '../features/auth/ui/intro/intro_layer.dart';
import '../features/auth/ui/splash_screen.dart' show SplashGate;
import '../features/charts/data/charts_api.dart';
import '../features/chat/data/chat_api.dart';
import '../features/control/data/control_api.dart';
import '../features/expenses/data/expenses_api.dart';
import '../features/deadlines/data/deadlines_api.dart';
import '../features/overview/data/overview_api.dart';
import '../core/notifications/reminder_scheduler.dart';
import '../features/debts/data/debts_api.dart';
import '../features/money/data/money_api.dart';
import '../features/stores/data/store_scope.dart';
import '../features/stores/data/stores_api.dart';
import '../features/messages/data/messages_api.dart';
import '../features/settings/bloc/reminder_prefs_cubit.dart';
import '../features/settings/data/reminder_prefs.dart';
import '../features/tax/data/tax_api.dart';
import '../features/settings/bloc/reminder_sync.dart';
import '../features/settings/bloc/settings_cubit.dart';
import '../features/settings/data/settings_api.dart';
import '../features/settings/domain/text_scale.dart';
import '../core/storage/settings_store.dart';
import 'brand.dart';
import 'brand/brand_motion.dart' show coverConfirmFrames;
import 'cover_log.dart';
import 'masked_text.dart' show AmountMaskScope;
import 'privacy_cover_channel.dart';
import 'router.dart';
import 'brand_transitions.dart' show appPageTransitionsTheme;
import 'theme.dart';

/// Корень приложения: маршруты по состоянию сессии и повторная блокировка при возврате из фона.
class AssistantApp extends StatefulWidget {
  const AssistantApp({
    super.key,
    required this.auth,
    required this.overview,
    required this.deadlines,
    required this.charts,
    required this.clock,
    this.chat,
    this.expenses,
    this.control,
    this.settingsApi,
    this.debts,
    this.money,
    this.tax,
    this.messages,
    this.reminderPrefs,
    this.stores,
    this.storeScope,
    this.storeFilter,
    this.reminders = const NoReminderScheduler(),
    this.settings,
    this.readLabel = readDeviceLabel,
    this.confirmScreen = confirmCoverScreenShown,
    this.setCoverSensitive = publishCoverSensitive,
  });

  final AuthCubit auth;

  /// Запросы «Обзора»; Cubit создаётся на маршруте `/home`.
  final OverviewApi overview;

  /// Запрос «Сроков»; Cubit создаётся на маршруте `/deadlines`.
  final DeadlinesApi deadlines;

  /// Запросы «Графиков»; Cubit каждой карточки создаются на маршруте `/charts`.
  final ChartsApi charts;

  /// Запросы чата «ИИ»; Cubit создаётся на маршруте `/ai` и живёт, пока открыта оболочка. Пусто — вкладка «ИИ» без чата (тесты
  /// других вкладок).
  final ChatApi? chat;

  /// Запросы экранов «Расходы» (из «Ещё»); Cubit создаётся на маршруте экрана. Пусто — экраны пусты (тесты других экранов).
  final ExpensesApi? expenses;

  /// Запросы экранов «Контроль учёта» (из «Ещё» и с карточки «Обзора»). Пусто — экраны и карточка без данных (тесты других экранов).
  final ControlApi? control;

  /// Запросы настроек на сервере (согласие на облако, срок оплаты); без них строки с сервером неактивны (тесты других экранов).
  final SettingsApi? settingsApi;

  /// Запросы экрана «Долги»; без них экран пуст (тесты других экранов).
  final DebtsApi? debts;
  final MoneyApi? money;

  /// Запросы «Налогов»; без них экраны пусты (тесты других экранов).
  final TaxApi? tax;
  final MessagesApi? messages;

  /// Личные настройки напоминаний о сроках; без них (тесты) живут в памяти до закрытия приложения.
  final ReminderPrefsCubit? reminderPrefs;

  /// Запросы «Магазинов», общий выбор магазина для слоя запросов и его хранилище на устройстве; без них блока нет (тесты других экранов).
  final StoresApi? stores;
  final StoreScope? storeScope;
  final StoreFilterStore? storeFilter;

  /// Локальные уведомления телефона (напоминания о сроках); по умолчанию их нет.
  final ReminderScheduler reminders;

  /// Настройки устройства (тема, размер текста), прочитанные до первого кадра. Без них приложение живёт на значениях по умолчанию
  /// и ничего не сохраняет (тесты других экранов); `main` их передаёт (страж `settings_main_wiring_test.dart`).
  final SettingsCubit? settings;

  /// Часы приложения: «сегодня» по Москве для плашки «Данные могли устареть». Тесты подставляют свои.
  final AppClock clock;

  /// Название устройства для активации; подменяется в тестах.
  final Future<String> Function() readLabel;

  /// Подтверждает нативной крышке, что кадр текущего экрана показан; подменяется в тестах. Уходит только при `resumed` и после двух
  /// кадров от последней смены состояния, покрытия «Обзора» или возврата (см. [_AssistantAppState._confirmScreenAfterFrames]).
  final Future<void> Function() confirmScreen;

  /// Сообщает нативной крышке, виден ли чувствительный экран ([isSensitiveState]); подменяется в тестах. `true` уходит сразу при
  /// смене состояния, `false` после кадра с новым экраном.
  final Future<void> Function(bool sensitive) setCoverSensitive;

  @override
  State<AssistantApp> createState() => _AssistantAppState();
}

class _AssistantAppState extends State<AssistantApp>
    with WidgetsBindingObserver {
  /// Готовность «Обзора» и «слой приветствия закрывает»: приложение читает `covers` для решения о заставке-крышке.
  final IntroGate _introGate = IntroGate();

  /// Заставка холодного старта: роутер держит её, пока она не отыграет.
  final SplashGate _splash = SplashGate();

  late final GoRouter _router = buildRouter(
    widget.auth,
    overviewApi: widget.overview,
    deadlinesApi: widget.deadlines,
    chartsApi: widget.charts,
    chatApi: widget.chat,
    expensesApi: widget.expenses,
    controlApi: widget.control,
    settingsApi: widget.settingsApi,
    debtsApi: widget.debts,
    moneyApi: widget.money,
    taxApi: widget.tax,
    messagesApi: widget.messages,
    storesApi: widget.stores,
    storeScope: widget.storeScope,
    storeFilterStore: widget.storeFilter,
    readLabel: widget.readLabel,
    introGate: _introGate,
    splash: _splash,
  );

  /// Настройки: переданные снаружи живут у владельца, свои (по умолчанию, без хранилища) закрываются вместе с приложением.
  late final SettingsCubit _settings =
      widget.settings ?? SettingsCubit(MemorySettingsStore());

  late final ReminderPrefsCubit _prefs =
      widget.reminderPrefs ?? ReminderPrefsCubit(MemoryReminderPrefsStore());
  late final ReminderSync _reminderSync;
  late final StreamSubscription<AuthState> _states;
  late AuthState _authState;

  /// Что нативной стороне уже сообщено (на холодном старте у неё `false`) и что нужно сейчас.
  bool _publishedSensitive = false;
  bool _wantedSensitive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _authState = widget.auth.state;
    _states = widget.auth.stream.listen(_onAuthState);
    unawaited(_prefs.load());
    _reminderSync = ReminderSync(
      auth: widget.auth,
      settings: _settings,
      messages: widget.messages,
      prefs: _prefs,
      scheduler: widget.reminders,
      clock: widget.clock,
    )..start();
    unawaited(startCoverLogging());
    coverLog.log('dart', 'state ${_authState.runtimeType}');
    _introGate.covers.addListener(_onCoversChanged);
    if (_authState is! AuthStarting) _splash.markReady();
    _refreshSensitive();
  }

  @override
  void dispose() {
    unawaited(_states.cancel());
    unawaited(_reminderSync.dispose());
    _introGate.covers.removeListener(_onCoversChanged);
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    if (widget.settings == null) unawaited(_settings.close());
    if (widget.reminderPrefs == null) unawaited(_prefs.close());
    super.dispose();
  }

  /// Смена состояния сессии: крышке сообщается, чувствительный ли теперь экран. `true` сразу, до кадра (безопаснее: данные могут
  /// появиться уже в нём). `false` только после кадра, в котором нарисован новый экран; если до кадра состояние снова стало
  /// чувствительным, `false` не уходит. Крышку, поставленную уходом в фон, `false` не снимает (правило 8Г): её снимает подтверждение
  /// кадра [_confirmScreenAfterFrames] вместе с активной сценой.
  void _onAuthState(AuthState state) {
    _authState = state;
    coverLog.log('dart', 'state ${state.runtimeType}');
    if (state is! AuthStarting) _splash.markReady();
    _refreshSensitive();
    _scheduleScreenConfirm();
  }

  void _onCoversChanged() {
    _refreshSensitive();
    _scheduleScreenConfirm();
  }

  /// Приветствие закрывает «Обзор»: оно уже ждёт в Cubit (состояние `AuthAuthenticated` приходит, когда накладка ещё не построена)
  /// или лежит на экране (`covers`). Пока так, «Обзор» не чувствительный: накладка непрозрачная.
  void _refreshSensitive() {
    final sensitive = isSensitiveState(
      _authState,
      welcomeCovers: widget.auth.hasWelcome || _introGate.covers.value,
    );
    _wantedSensitive = sensitive;
    if (sensitive) {
      if (!_publishedSensitive) {
        _publishedSensitive = true;
        unawaited(_publishCoverSensitive(true));
      }
      return;
    }
    if (!_publishedSensitive) return;
    // Первый кадр после смены рисует новый экран, второй гарантирует, что первый уже показан: колбэк кадра идёт после сборки и
    // отрисовки, но до того, как кадр дошёл до дисплея, а нативное снятие мгновенное и успело бы раньше него.
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted || _wantedSensitive) return;
      binding.addPostFrameCallback((_) {
        if (!mounted || _wantedSensitive || !_publishedSensitive) return;
        _publishedSensitive = false;
        unawaited(_publishCoverSensitive(false));
      });
      binding.scheduleFrame();
    });
    binding.scheduleFrame();
  }

  Future<void> _publishCoverSensitive(bool sensitive) async {
    coverLog.log('dart', 'setSensitive $sensitive');
    try {
      await widget.setCoverSensitive(sensitive);
    } on Object {
      // крышка не должна ломать приложение
    }
  }

  /// Возврат из фона идёт `paused` → `hidden` → `inactive` → `resumed`. Решение о блокировке принимается на `inactive`: это самое
  /// раннее событие возврата, состояние сессии (`AuthLocked`) меняется синхронно, до первого кадра, и «Обзор» с данными на экран
  /// не попадает. Время ухода запоминается на `hidden` (на `paused` после него оно не сдвигается), а `onAppReturning` без него
  /// ничего не делает: поэтому Face ID (только `inactive` → `resumed`, фона не было) и уход `resumed` → `inactive` блокировку не
  /// запускают.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    coverLog.log('dart', 'lifecycle ${state.name}');
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _cancelScreenConfirm();
        widget.auth.onAppPaused();
      case AppLifecycleState.inactive:
        // Ожидающее подтверждение относилось к экрану до ухода (или Face ID, или возврат ещё не завершён): оно не годится.
        _cancelScreenConfirm();
        widget.auth.onAppReturning();
      case AppLifecycleState.resumed:
        // Блокировка уже решена на `inactive`; здесь только Face ID и проверка оплаты. Нативная крышка остаётся, пока сцена
        // не активна и Flutter не подтвердил кадр: подтверждение идёт через два кадра после `resumed`.
        unawaited(widget.auth.onAppResumed());
        _scheduleScreenConfirm();
      default:
        break;
    }
  }

  /// Поколение ожидающего подтверждения: каждая смена экрана, `resumed` и уход в неактивное состояние обрывают прежнее ожидание.
  int _confirmGeneration = 0;

  void _cancelScreenConfirm() => _confirmGeneration++;

  /// Запускает подтверждение «кадр текущего экрана показан» заново (прежнее ожидание обрывается).
  void _scheduleScreenConfirm() {
    unawaited(_confirmScreenAfterFrames());
  }

  /// Новый вызов канала `screenShown` уходит, когда выполнены оба условия: приложение активно (`resumed`: нативная сторона считает
  /// сцену активной не позже) и после последнего события (смена состояния сессии, покрытие «Обзора», возврат) прошло не меньше
  /// двух кадров через `endOfFrame`: в первом роутер уже ведёт на нужный экран, второй — запас на то, что кадр дошёл до экрана.
  /// Любое новое событие или уход из `resumed` в ожидании начинает отсчёт заново или отменяет его. Нативная сторона снимает крышку,
  /// только если сцена к тому же активна; публикация `setSensitive(false)` крышку, поставленную уходом в фон, не снимает.
  Future<void> _confirmScreenAfterFrames() async {
    final generation = ++_confirmGeneration;
    final binding = WidgetsBinding.instance;
    for (var i = 0; i < coverConfirmFrames; i++) {
      await binding.endOfFrame;
      if (!mounted || generation != _confirmGeneration) return;
    }
    if (binding.lifecycleState != AppLifecycleState.resumed) return;
    coverLog.log('dart', 'screenShown');
    try {
      await widget.confirmScreen();
    } on Object {
      // крышку снимет запасной тайм-аут нативной стороны
    }
  }

  @override
  Widget build(BuildContext context) {
    return RepositoryProvider<AppClock>.value(
      value: widget.clock,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<AuthCubit>.value(value: widget.auth),
          BlocProvider<SettingsCubit>.value(value: _settings),
          BlocProvider<ReminderPrefsCubit>.value(value: _prefs),
          RepositoryProvider<ReminderSync>.value(value: _reminderSync),
        ],
        child: BlocBuilder<SettingsCubit, AppSettings>(
          builder: (context, settings) => MaterialApp.router(
            title: appName,
            theme: buildAppTheme().copyWith(
              pageTransitionsTheme: appPageTransitionsTheme(
                reduceMotion: false,
              ),
            ),
            darkTheme: buildAppTheme(Brightness.dark).copyWith(
              pageTransitionsTheme: appPageTransitionsTheme(
                reduceMotion: false,
              ),
            ),
            // Тему выбирает настройка «Тема»; по умолчанию «как в системе».
            themeMode: settings.theme.mode,
            builder: (context, child) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                // «Размер текста» умножает системный масштаб, не выходя за максимум iOS.
                data: media.copyWith(
                  textScaler: composeTextScaler(
                    media.textScaler,
                    settings.textSize,
                  ),
                ),
                child: AmountMaskScope(
                  // «Скрывать суммы»: одно значение на всё приложение, суммы заменяются при показе (`Text` приложения)
                  hidden: settings.hideAmounts,
                  child: AnnotatedRegion<SystemUiOverlayStyle>(
                    value: systemUiStyleFor(Theme.of(context).brightness),
                    child: IntroLayer(
                      auth: widget.auth,
                      gate: _introGate,
                      sceneActive: defaultSceneActive,
                      splash: _splash,
                      // «Уменьшить движение»: страницы открываются кросс-фейдом без сдвига (тема страниц читается навигатором ниже)
                      child: media.disableAnimations
                          ? Theme(
                              data: Theme.of(context).copyWith(
                                pageTransitionsTheme: appPageTransitionsTheme(
                                  reduceMotion: true,
                                ),
                              ),
                              child: child ?? const SizedBox.shrink(),
                            )
                          : child ?? const SizedBox.shrink(),
                    ),
                  ),
                ),
              );
            },
            routerConfig: _router,
          ),
        ),
      ),
    );
  }
}
