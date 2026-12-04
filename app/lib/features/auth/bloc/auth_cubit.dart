import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/storage/first_name_store.dart';
import '../../../core/storage/install_marker.dart';
import '../../../core/storage/pin_store.dart';
import '../../../core/storage/session_wipe.dart';
import '../../../core/storage/token_store.dart';
import '../../../core/time/app_clock.dart';
import '../data/auth_api.dart';
import '../../subscription/data/subscription_models.dart';
import '../data/biometrics.dart';
import '../domain/auto_lock.dart';
import '../domain/pin_hasher.dart';
import '../domain/pin_rules.dart';
import '../domain/welcome.dart';
import 'auth_state.dart';

/// Итог попытки активации для формы ввода кода.
enum ActivationOutcome {
  success,

  /// `401 invalid_code`: сервер причину не раскрывает.
  invalidCode,
  rateLimited,

  /// Нет связи: запрос на сервер не дошёл, код не потрачен.
  networkError,

  /// Сервер не ответил вовремя: запрос мог дойти, код мог быть потрачен.
  timeout,

  /// `5xx` и прочие отказы сервера: код не потрачен.
  serverError,

  /// Сервер выдал токен, но сохранить его в Keychain не удалось (или не удалось стереть прежний код входа): вход не выполнен, код
  /// потрачен.
  /// Выданный токен отзывается на сервере по возможности (ошибки отзыва не меняют исход).
  storageFailed,

  unexpected,
}

/// Итог ввода кода на экране блокировки.
enum PinCheck {
  /// Код верный: идёт загрузка профиля.
  correct,

  /// Код неверный (счётчик увеличен, возможна пауза).
  wrong,

  /// Идёт пауза после неверных вводов: ввод не принят и не засчитан.
  paused,

  /// Десятый неверный ввод: данные на телефоне стёрты, нужен код активации.
  wiped,

  /// Счётчик неверных вводов не записался в Keychain: проверка не делалась (код не принимается без записи попытки).
  storageError,

  /// Ввод не относится к текущему состоянию (не экран блокировки, идёт другая проверка или запрос Face ID).
  ignored,
}

/// Итог переключения Face ID в настройках.
enum FaceIdToggle {
  /// Включён (проверка Face ID прошла) или выключен.
  changed,

  /// Проверка не прошла или отменена: Face ID остаётся выключенным.
  notConfirmed,

  /// На телефоне нет настроенного Face ID.
  unavailable,

  /// Признак не записался в Keychain: значение прежнее.
  storageFailed,

  /// Не то состояние (приложение заблокировано или идёт другая проверка).
  ignored,
}

/// Итог сохранения нового кода при смене кода в настройках.
enum ChangePinOutcome {
  saved,
  tooSimple,

  /// Запись в Keychain не удалась: прежний код остался.
  storageFailed,

  /// Текущий код не подтверждён или состояние не то.
  ignored,
}

/// Итог ввода нового кода.
enum NewPinOutcome { accepted, tooSimple, ignored }

/// Итог повтора кода.
enum ConfirmPinOutcome {
  /// Код принят и сохранён.
  saved,

  /// Не совпал с придуманным: ввод нового начат заново.
  mismatch,

  /// Запись в Keychain не удалась: код не сохранён, повторить ввод можно.
  storageFailed,
  ignored,
}

/// Сессия приложения: старт, разблокировка, активация, выход.
///
/// Токен держится в памяти только пока приложение разблокировано ([token]); в Keychain он лежит всегда. Имя собственника
/// ([firstName]) устроено так же: в Keychain лежит рядом с токеном ([FirstNameStore]), в память читается при успешной разблокировке
/// и берётся из ответа при активации, стирается там же, где токен.
///
/// Вход (этап 8А): после активации собственник придумывает код из пяти цифр ([submitNewPin], [confirmPin]) и, если есть Face ID,
/// решает его включить ([enableFaceId], [skipFaceId]); потом приветствие и «Обзор». Каждый следующий вход — экран кода
/// ([AuthLocked], [submitPin]) или Face ID ([unlockWithFaceId]). Код хранится только хешем ([PinStore]); пять неверных вводов
/// подряд — пауза, десять — стирание всех данных входа.
class AuthCubit extends Cubit<AuthState> {
  AuthCubit({
    required this._tokens,
    required this._names,
    required this._marker,
    required this._pins,
    required this._hasher,
    required this._biometrics,
    required this._api,
    DateTime Function()? clock,
    Duration? relockAfter,
  }) : _relockOverride = relockAfter,
       _clock = clock ?? systemNow,
       super(const AuthStarting());

  /// Срок повторной блокировки вместо настройки: только для тестов (без него действует [autoLock] из Keychain).
  final Duration? _relockOverride;

  /// Автоблокировка из настроек (Keychain рядом с кодом); пока код не создан или не читался, умолчание 5 минут.
  AutoLock _autoLock = AutoLock.byDefault;
  AutoLock get autoLock => _autoLock;

  /// Нужна ли блокировка, если приложение было в фоне [away].
  bool _locksAfter(Duration away) {
    final override = _relockOverride;
    return override != null ? away > override : _autoLock.locksAfter(away);
  }

  final TokenStore _tokens;
  final FirstNameStore _names;
  final InstallMarker _marker;
  final PinStore _pins;
  final PinHasher _hasher;
  final Biometrics _biometrics;
  final AuthApi _api;
  final DateTime Function() _clock;

  // Данные кода входа в памяти: читаются при запуске и меняются только здесь. Запись кода (соль и результат) — не секрет сама по себе
  // (по ней код восстанавливается только перебором), но в состояния, `props` и журналы она не попадает.
  PinRecord? _record;
  int _failures = 0;
  DateTime? _pauseUntil;
  bool _faceId = false;

  /// Первый ввод нового кода, пока его повторяют. Только здесь: ни в состоянии, ни в `props`, ни в `toString`.
  String? _pendingPin;
  bool _checkingPin = false;
  bool _savingPin = false;

  /// Текущий код подтверждён для смены кода ([checkCurrentPin]); действует на один [saveChangedPin]. Только в памяти.
  bool _currentPinVerified = false;

  /// Система заблокировала биометрию («слишком много попыток»): кнопка Face ID скрыта до следующей успешной разблокировки.
  bool _faceIdLockedOut = false;

  /// Имя для приветствия на экране кода (вместе с кодом лежит на телефоне, читается при запуске). Вне состояний и `props`.
  String? _greetingName;

  /// Имя для экрана приветствия и разблокировки: видно держателю телефона и до разблокировки (решение 8Б). `null` — имени нет.
  String? get greetingName => _greetingName;

  String? _token;
  String? _firstName;
  DateTime? _pausedAt;

  /// Идёт отзыв только что выданного токена после сбоя записи: ответ `401` на него не сбрасывает сессию.
  bool _revokingIssuedToken = false;

  /// Приветствие, которое ждёт показа: полное после этой активации (имя из кода или «без имени», вид `first`) или короткое по
  /// времени суток после успешной разблокировки (вид `returning`, имя из Keychain). Только в памяти, показывается один раз.
  /// Полное выставляется в [activate] ДО того, как состояние станет [AuthAuthenticated] (роутер не успевает показать «Обзор»
  /// раньше него), короткое — в [_loadProfile] после разблокировки, тоже до [AuthAuthenticated]. Забирается одним вызовом
  /// [takeWelcome] и сбрасывается выходом, концом сессии, повторной блокировкой, «Повторить», сбоем загрузки профиля, экраном
  /// оплаты и любым исходом, кроме «Обзора». Нигде не сохраняется.
  Welcome? _welcome;

  /// Приветствие ждёт показа (имя не раскрывается).
  bool get hasWelcome => _welcome != null;

  /// Отдаёт приветствие и забывает его: показывается один раз. `null`, если приветствия нет (отказ Face ID, «Повторить», экран оплаты).
  Welcome? takeWelcome() {
    final welcome = _welcome;
    _welcome = null;
    return welcome;
  }

  /// Имя собственника для приветствий: только при активной сессии (токен в памяти), иначе `null`. Нормализованное
  /// (`parseFirstName`), не длиннее 40 рун. Имени нет ни в состояниях, ни в `props`, ни в `toString`, ни в журналах.
  String? get firstName => _token == null ? null : _firstName;

  /// Текущее время приложения (те же часы, что у решений о блокировке и паузе): экран кода считает по ним обратный отсчёт.
  DateTime get now => _clock();

  /// Текущий токен для `Authorization`; null, пока приложение заблокировано или вход не выполнен.
  String? get token => _token;

  void _emit(AuthState next) {
    if (!isClosed) emit(next);
  }

  /// Запуск приложения.
  Future<void> start() async {
    if (state is! AuthStarting) _emit(const AuthStarting());
    try {
      await clearTokenOnFirstRun(
        tokens: _tokens,
        names: _names,
        pins: _pins,
        marker: _marker,
      );
    } on Exception {
      _emit(const AuthUnavailable(UnavailableReason.storage));
      return;
    }
    final String? stored;
    try {
      stored = await _tokens.read();
    } on Exception {
      _emit(const AuthUnavailable(UnavailableReason.storage));
      return;
    }
    if (stored == null) {
      _forgetPinData();
      _emit(const AuthNeedsCode());
      return;
    }
    try {
      await _loadPinData();
    } on Exception {
      _emit(const AuthUnavailable(UnavailableReason.storage));
      return;
    }
    if (_record == null) {
      // Токен есть, а записи кода нет: приложение закрыли посреди создания кода (код активации одноразовый и уже потрачен, новый
      // не нужен). Возвращаем на создание кода; токен в памяти, как сразу после активации. Недостёртый токен после выхода сюда не
      // попадает: `wipeSessionData` не стирает код, пока не стёрт токен.
      _token = stored;
      _firstName = await _readName();
      _greetingName = _firstName;
      _pausedAt = null;
      _welcome = null;
      _emit(const AuthCreatingPin());
      return;
    }
    if (_failures >= pinWipeAfterFailures) {
      // Десятая попытка была записана, но стирание не дошло до конца (приложение закрыли): досчитываем его.
      await _wipeAfterTooManyFailures();
      return;
    }
    _greetingName = await _readName();
    _enterLocked();
  }

  /// Читает запись кода, счётчик, паузу и признак Face ID из Keychain в память.
  Future<void> _loadPinData() async {
    _record = await _pins.readRecord();
    if (_record == null) {
      _failures = 0;
      _pauseUntil = null;
      _faceId = false;
      _autoLock = AutoLock.byDefault;
      return;
    }
    _failures = await _pins.readFailures();
    _pauseUntil = await _pins.readPauseUntil();
    _faceId = await _pins.readFaceId();
    _autoLock = await _pins.readAutoLock();
  }

  void _forgetPinData() {
    _record = null;
    _failures = 0;
    _pauseUntil = null;
    _faceId = false;
    _autoLock = AutoLock.byDefault;
    _pendingPin = null;
    _checkingPin = false;
    _savingPin = false;
    _faceIdLockedOut = false;
    _currentPinVerified = false;
  }

  /// Остаток паузы на момент [now]: не больше [pinPauseDuration] (если часы телефона переводили назад, пауза не растягивается).
  Duration _pauseRemaining(DateTime now) {
    final until = _pauseUntil;
    if (until == null) return Duration.zero;
    final left = until.difference(now);
    if (left <= Duration.zero) return Duration.zero;
    return left > pinPauseDuration ? pinPauseDuration : left;
  }

  AuthLocked _lockedState({bool busy = false}) {
    final now = _clock();
    final remaining = _pauseRemaining(now);
    return AuthLocked(
      busy: busy,
      faceId: _faceId && !_faceIdLockedOut,
      failures: _failures,
      pausedUntil: remaining > Duration.zero ? now.add(remaining) : null,
    );
  }

  /// Блокировка: экран приветствия и кода. Face ID, если он включён, запрашивает слой приветствия (когда сцена активна).
  void _enterLocked() {
    _token = null;
    _currentPinVerified = false;
    _firstName = null;
    _welcome = null;
    _emit(_lockedState());
  }

  /// Face ID на экране блокировки: сам при появлении экрана (когда сцена активна) и по кнопке «Face ID» (принудительно, заново).
  /// Неудача и отмена остаются на экране кода и в счётчик неверных вводов не идут; успех обнуляет счётчик.
  Future<void> unlockWithFaceId() async {
    final current = state;
    if (current is! AuthLocked ||
        current.busy ||
        _checkingPin ||
        !_faceId ||
        _faceIdLockedOut) {
      return;
    }
    _emit(_lockedState(busy: true));
    final result = await _biometrics.authenticate(
      reason: 'Подтвердите вход в приложение',
    );
    if (state is! AuthLocked) return;
    if (result == UnlockResult.lockedOut) _faceIdLockedOut = true;
    if (result != UnlockResult.success) {
      _emit(_lockedState());
      return;
    }
    await _resetFailures();
    await _completeUnlock();
  }

  /// Верный код или Face ID: счётчик неверных вводов и пауза обнуляются. Сбой записи вход не ломает (в памяти счётчик уже нулевой).
  Future<void> _resetFailures() async {
    _faceIdLockedOut = false;
    _failures = 0;
    _pauseUntil = null;
    try {
      await _pins.writeFailures(0);
      await _pins.writePauseUntil(null);
    } on Exception {
      // счётчик в Keychain останется прежним до следующей записи
    }
  }

  /// Проверка кода с экрана блокировки.
  ///
  /// Порядок важен: счётчик неверных вводов записывается в Keychain ДО проверки (если приложение закроют посреди расчёта, попытка
  /// всё равно засчитана), а после верного кода обнуляется. Не записался счётчик — код не проверяется. Пятый неверный ввод
  /// подряд включает паузу [pinPauseDuration], десятый стирает все данные входа; шестой–девятый паузы не дают.
  Future<PinCheck> submitPin(String pin) async {
    final current = state;
    if (current is! AuthLocked || current.busy) return PinCheck.ignored;
    final attempt = await _attemptPin(pin);
    final stop = attempt.stop;
    if (stop != null) return stop;
    if (state is! AuthLocked) return PinCheck.ignored;
    if (attempt.ok) {
      await _resetFailures();
      await _completeUnlock();
      return PinCheck.correct;
    }
    final wrong = await _registerWrongPin(attempt.attempts);
    if (wrong == PinCheck.wiped) return wrong;
    _emit(_lockedState());
    return wrong;
  }

  /// Одна попытка ввода кода: проверки до неё (формат, пауза, запись счётчика) и сама проверка. Общая для экрана блокировки и
  /// подтверждения текущего кода при смене кода: счётчик неверных вводов у них один.
  Future<({PinCheck? stop, bool ok, int attempts})> _attemptPin(
    String pin,
  ) async {
    final record = _record;
    if (_checkingPin || record == null || !isPinFormat(pin)) {
      return (stop: PinCheck.ignored, ok: false, attempts: 0);
    }
    if (_pauseRemaining(_clock()) > Duration.zero) {
      return (stop: PinCheck.paused, ok: false, attempts: 0);
    }
    _checkingPin = true;
    try {
      final attempts = _failures + 1;
      try {
        await _pins.writeFailures(attempts);
      } on Exception {
        return (stop: PinCheck.storageError, ok: false, attempts: 0);
      }
      _failures = attempts;
      bool verified;
      try {
        verified = await _hasher.verify(pin, record);
      } on Object {
        // расчёт не удался (изолят): код не подтверждён, попытка уже засчитана
        verified = false;
      }
      return (stop: null, ok: verified, attempts: attempts);
    } finally {
      _checkingPin = false;
    }
  }

  /// Последствия неверного ввода: десятый стирает данные входа, пятый включает паузу. Возвращает `wiped` или `wrong`.
  Future<PinCheck> _registerWrongPin(int attempts) async {
    if (attempts >= pinWipeAfterFailures) {
      await _wipeAfterTooManyFailures();
      return PinCheck.wiped;
    }
    if (attempts == pinPauseAfterFailures) {
      final until = _clock().add(pinPauseDuration);
      _pauseUntil = until;
      try {
        await _pins.writePauseUntil(until);
      } on Exception {
        // пауза действует в этом запуске; после перезапуска счётчик (уже записан) всё равно не даст больше пяти попыток до стирания
      }
    }
    return PinCheck.wrong;
  }

  // ---- Настройки безопасности (приложение разблокировано) ----

  /// Настройки клиента с сервера (срок оплаты по умолчанию) обновились: профиль в состоянии заменяется, остальное не меняется.
  void applyClientSettings(ClientSettings settings) {
    final current = state;
    if (current is AuthAuthenticated && current.profile.settings != settings) {
      _emit(AuthAuthenticated(current.profile.withSettings(settings)));
    }
  }

  /// Face ID включён (для экрана настроек).
  bool get faceIdEnabled => _faceId;

  /// Неверных вводов подряд: общий счётчик экрана блокировки и смены кода.
  int get pinFailures => _failures;

  /// Конец паузы после неверных вводов (по часам приложения); `null` — паузы нет.
  DateTime? get pinPausedUntil {
    final remaining = _pauseRemaining(_clock());
    return remaining > Duration.zero ? _clock().add(remaining) : null;
  }

  /// На телефоне есть настроенный Face ID.
  Future<bool> faceIdAvailable() => _canOfferFaceId();

  /// Подтверждение ТЕКУЩЕГО кода перед сменой. Считается теми же попытками, что на экране блокировки: счётчик пишется до проверки,
  /// пятый неверный ввод даёт паузу, десятый стирает данные входа (состояние станет [AuthNeedsCode]). Верный код разрешает один
  /// вызов [saveChangedPin].
  Future<PinCheck> checkCurrentPin(String pin) async {
    if (state is! AuthAuthenticated || _token == null) return PinCheck.ignored;
    final attempt = await _attemptPin(pin);
    final stop = attempt.stop;
    if (stop != null) return stop;
    if (state is! AuthAuthenticated) return PinCheck.ignored;
    if (attempt.ok) {
      await _resetFailures();
      _currentPinVerified = true;
      return PinCheck.correct;
    }
    _currentPinVerified = false;
    return _registerWrongPin(attempt.attempts);
  }

  /// Экран смены кода закрыт: подтверждение текущего кода больше не действует.
  void cancelPinChange() => _currentPinVerified = false;

  /// Сохраняет новый код после [checkCurrentPin]: хеш с новой солью, счётчик и пауза обнуляются, признак Face ID и автоблокировка
  /// не меняются (в отличие от [confirmPin] первого входа). Токен не меняется. Не записалось — прежний код остаётся.
  Future<ChangePinOutcome> saveChangedPin(String pin) async {
    if (state is! AuthAuthenticated || !_currentPinVerified || _savingPin) {
      return ChangePinOutcome.ignored;
    }
    final problem = checkNewPin(pin);
    if (problem == PinProblem.tooSimple) return ChangePinOutcome.tooSimple;
    if (problem != null) return ChangePinOutcome.ignored;
    _savingPin = true;
    try {
      final PinRecord record;
      try {
        record = await _hasher.create(pin);
      } on Object {
        return ChangePinOutcome.storageFailed;
      }
      try {
        await _pins.writeFailures(0);
        await _pins.writePauseUntil(null);
        await _pins.writeRecord(record);
      } on Exception {
        return ChangePinOutcome.storageFailed;
      }
      _record = record;
      _failures = 0;
      _pauseUntil = null;
      _currentPinVerified = false;
      return ChangePinOutcome.saved;
    } finally {
      _savingPin = false;
    }
  }

  /// Face ID в настройках. Включение требует успешной проверки Face ID сейчас (системное окно), выключение проверки не требует.
  Future<FaceIdToggle> setFaceId(bool enable) async {
    if (state is! AuthAuthenticated || _savingPin) return FaceIdToggle.ignored;
    if (!enable) {
      if (!_faceId) return FaceIdToggle.changed;
      try {
        await _pins.writeFaceId(false);
      } on Exception {
        return FaceIdToggle.storageFailed;
      }
      _faceId = false;
      return FaceIdToggle.changed;
    }
    if (_faceId) return FaceIdToggle.changed;
    if (!await _canOfferFaceId()) return FaceIdToggle.unavailable;
    final result = await _biometrics.authenticate(
      reason: 'Включить вход по Face ID',
    );
    if (state is! AuthAuthenticated) return FaceIdToggle.ignored;
    if (result == UnlockResult.unavailable) return FaceIdToggle.unavailable;
    if (result != UnlockResult.success) return FaceIdToggle.notConfirmed;
    try {
      await _pins.writeFaceId(true);
    } on Exception {
      return FaceIdToggle.storageFailed;
    }
    _faceId = true;
    _faceIdLockedOut = false;
    return FaceIdToggle.changed;
  }

  /// Автоблокировка: значение пишется в Keychain, потом меняется в памяти. `false` — не записалось, прежнее значение осталось.
  Future<bool> setAutoLock(AutoLock value) async {
    if (state is! AuthAuthenticated) return false;
    if (value == _autoLock) return true;
    try {
      await _pins.writeAutoLock(value);
    } on Exception {
      return false;
    }
    _autoLock = value;
    return true;
  }

  /// Пауза кончилась (экран отсчитывает её сам и сообщает): снимает её с экрана. Ничего не делает, пока пауза идёт.
  void pauseElapsed() {
    final current = state;
    if (current is! AuthLocked || current.pausedUntil == null) return;
    if (_pauseRemaining(_clock()) > Duration.zero) return;
    _pauseUntil = null;
    _emit(_lockedState(busy: current.busy));
  }

  /// «Забыли код?» (экран подтвердил): те же стирания, что при десяти неверных вводах, и ввод кода активации.
  Future<void> forgotPin() async {
    if (state is! AuthLocked) return;
    final stored = await _peekToken();
    final wiped = await _wipeSession();
    _emit(
      AuthNeedsCode(
        notice: wiped.token ? null : AuthNotice.signedOutTokenNotWiped,
      ),
    );
    _revokeInBackground(stored);
  }

  Future<void> _wipeAfterTooManyFailures() async {
    final stored = await _peekToken();
    final wiped = await _wipeSession();
    _emit(
      AuthNeedsCode(
        notice: wiped.token
            ? AuthNotice.pinAttemptsExhausted
            : AuthNotice.signedOutTokenNotWiped,
      ),
    );
    _revokeInBackground(stored);
  }

  /// Токен из Keychain перед стиранием (для отзыва на сервере); сбой чтения стирание не останавливает.
  Future<String?> _peekToken() async {
    try {
      return await _tokens.read();
    } on Exception {
      return null;
    }
  }

  Future<void>? _backgroundRevoke;

  /// Отзыв токена на сервере (`POST /v1/auth/logout`, 204) после локального стирания: не ждётся, ошибки и отсутствие связи ничего не
  /// меняют (токен всё равно стёрт на телефоне, а на сервере он истечёт сам: 90 дней скользящий, не дольше 365). Токен уходит в
  /// заголовке самого запроса ([AuthApi.revokeToken]), в память сессии (`token`) не кладётся: новая активация за время запроса
  /// ничему не мешает, а `401` на отзыв (токен уже недействителен) сессию не сбрасывает.
  void _revokeInBackground(String? token) {
    if (token == null) return;
    _backgroundRevoke = () async {
      try {
        await _api.revokeToken(token);
      } on Object {
        // best effort: любая ошибка (нет сети, таймаут, 401, 5xx) локального стирания не отменяет и наружу не уходит
      }
    }();
  }

  /// Ждёт отзыв токена в фоне (для тестов); без отзыва завершается сразу.
  Future<void> get revokeSettled => _backgroundRevoke ?? Future<void>.value();

  /// Забывает сессию и код в памяти и стирает всё на телефоне (`wipeSessionData`).
  Future<WipeResult> _wipeSession() {
    _forgetSession();
    return wipeSessionData(tokens: _tokens, names: _names, pins: _pins);
  }

  void _forgetSession() {
    _token = null;
    _firstName = null;
    _greetingName = null;
    _pausedAt = null;
    _welcome = null;
    _forgetPinData();
  }

  /// После Face ID или верного кода: токен из Keychain в память, имя, профиль и короткое приветствие.
  Future<void> _completeUnlock() async {
    final String? stored;
    try {
      stored = await _tokens.read();
    } on Exception {
      _emit(const AuthUnavailable(UnavailableReason.storage));
      return;
    }
    if (stored == null) {
      // токена нет, а запись кода и признак Face ID остались: они без токена не нужны и стираются
      _forgetPinData();
      try {
        await _pins.deleteAll();
      } on Exception {
        // следующая активация всё равно сбросит их до создания нового кода
      }
      _emit(const AuthNeedsCode());
      return;
    }
    _token = stored;
    _firstName = await _readName();
    _greetingName = _firstName;
    await _loadProfile();
  }

  // ---- Первый вход: создание кода, повтор, Face ID ----

  /// Первый ввод нового кода. Простой код ([PinProblem.tooSimple]) не принимается и состояния не меняет.
  NewPinOutcome submitNewPin(String pin) {
    if (state is! AuthCreatingPin || _savingPin) return NewPinOutcome.ignored;
    final problem = checkNewPin(pin);
    if (problem == PinProblem.tooSimple) return NewPinOutcome.tooSimple;
    if (problem != null) return NewPinOutcome.ignored;
    _pendingPin = pin;
    _emit(const AuthConfirmingPin());
    return NewPinOutcome.accepted;
  }

  /// Повтор кода. Совпал — запись в Keychain (хеш с новой солью, счётчик и пауза обнуляются, Face ID выключен) и дальше Face ID или
  /// приветствие; не совпал — возврат к вводу нового кода.
  Future<ConfirmPinOutcome> confirmPin(String pin) async {
    if (state is! AuthConfirmingPin || _savingPin) {
      return ConfirmPinOutcome.ignored;
    }
    final pending = _pendingPin;
    if (pending == null || pin != pending) {
      _pendingPin = null;
      _emit(const AuthCreatingPin(notice: PinNotice.mismatch));
      return ConfirmPinOutcome.mismatch;
    }
    _savingPin = true;
    try {
      final PinRecord record;
      try {
        record = await _hasher.create(pending);
      } on Object {
        return ConfirmPinOutcome.storageFailed;
      }
      try {
        await _pins.writeFailures(0);
        await _pins.writePauseUntil(null);
        await _pins.writeFaceId(false);
        await _pins.writeRecord(record);
      } on Exception {
        return ConfirmPinOutcome.storageFailed;
      }
      _record = record;
      _failures = 0;
      _pauseUntil = null;
      _faceId = false;
      _autoLock = AutoLock.byDefault;
      _pendingPin = null;
    } finally {
      _savingPin = false;
    }
    if (await _canOfferFaceId()) {
      _emit(const AuthOfferingFaceId());
    } else {
      await _finishSetup();
    }
    return ConfirmPinOutcome.saved;
  }

  Future<bool> _canOfferFaceId() async {
    try {
      return await _biometrics.canUseFaceId();
    } on Exception {
      return false;
    }
  }

  /// «Включить Face ID»: сразу пробный запрос (системное разрешение появляется сейчас). Не прошёл или отменён — флаг остаётся
  /// выключенным, предложение остаётся на экране с пометкой.
  Future<void> enableFaceId() async {
    final current = state;
    if (current is! AuthOfferingFaceId || current.busy) return;
    _emit(const AuthOfferingFaceId(busy: true));
    final result = await _biometrics.authenticate(
      reason: 'Включить вход по Face ID',
    );
    if (state is! AuthOfferingFaceId) return;
    if (result == UnlockResult.success) {
      try {
        await _pins.writeFaceId(true);
        _faceId = true;
        await _finishSetup();
        return;
      } on Exception {
        // флаг не записался: остаётся выключенным
      }
    }
    _emit(const AuthOfferingFaceId(failed: true));
  }

  /// «Не сейчас»: Face ID остаётся выключенным.
  Future<void> skipFaceId() async {
    final current = state;
    if (current is! AuthOfferingFaceId || current.busy) return;
    await _finishSetup();
  }

  /// Конец первого входа: полное приветствие и «Обзор».
  Future<void> _finishSetup() async {
    _welcome = Welcome(_firstName);
    await _loadProfile(afterActivation: true);
  }

  bool get _inSetup =>
      state is AuthCreatingPin ||
      state is AuthConfirmingPin ||
      state is AuthOfferingFaceId;

  /// Имя из Keychain; сбой чтения разблокировку не ломает: имени просто нет (приветствие без имени).
  Future<String?> _readName() async {
    try {
      return await _names.read();
    } on Exception {
      return null;
    }
  }

  /// Стирает имя в Keychain; сбой не мешает выходу и концу сессии: имя без токена не показывается, а следующая активация без
  /// `first_name` его стирает.
  Future<void> _wipeName() async {
    try {
      await _names.delete();
    } on Exception {
      // см. выше
    }
  }

  /// После успешной активации: имя из ответа записывается в Keychain (после токена), без имени в ответе старое стирается (имя
  /// прежнего клиента не должно показаться новому). Сбой записи или стирания вход не ломает: имя остаётся в памяти этой сессии.
  Future<void> _storeName(String? firstName) async {
    try {
      if (firstName == null) {
        await _names.delete();
      } else {
        await _names.write(firstName);
      }
    } on Exception {
      // не оставлять в Keychain чужое прежнее имя
      if (firstName != null) {
        await _wipeName();
      }
    }
  }

  /// Загрузка профиля. Приветствие остаётся только у загрузки сразу после активации ([afterActivation]) и только если она
  /// кончилась основным приложением: старт, разблокировка и «Повторить» его не показывают, а оплата не действует или сбой
  /// загрузки приветствие отменяют.
  Future<void> _loadProfile({bool afterActivation = false}) async {
    if (!afterActivation) _welcome = null;
    _emit(const AuthConnecting());
    try {
      final profile = await _api.me();
      if (_token == null) return;
      final next = _stateFor(profile);
      if (next is! AuthAuthenticated) _welcome = null;
      _emit(next);
    } on ApiException catch (e) {
      if (_token == null) return;
      _welcome = null;
      switch (e) {
        case ApiUnauthorized():
          await expireSession();
        case ApiNetworkError() || ApiTimeout():
          _emit(const AuthUnavailable(UnavailableReason.network));
        default:
          _emit(const AuthUnavailable(UnavailableReason.server));
      }
    }
  }

  /// Состояние для загруженного профиля: подписка не действует — «Оплата истекла», иначе основное приложение (в том числе
  /// когда поля подписки нет или статус незнакомый: решает сервер).
  AuthState _stateFor(ClientProfile profile) => profile.accessClosed
      ? AuthSubscriptionInactive(profile)
      : AuthAuthenticated(profile);

  /// Повтор из экрана «нет связи».
  Future<void> retry() async {
    if (state is! AuthUnavailable) return;
    if (_token != null) {
      await _loadProfile();
    } else {
      await start();
    }
  }

  /// Хук для `ApiClient`: сервер ответил `401` на защищённый запрос.
  void sessionExpired() => unawaited(expireSession());

  /// Хук для `ApiClient`: отчёт или ассистент ответили `403 subscription_inactive`. Действует, только пока приложение в
  /// основном режиме: запоздавший ответ после выхода, блокировки или уже открытого экрана оплаты ничего не меняет.
  /// Профиль для экрана берётся прежний (реквизиты оплаты в нём те же), статус в нём становится `expired`; заново `/me`
  /// здесь не запрашивается: если сервер и `/me` расходятся, запросы зациклились бы между «Обзором» и экраном оплаты.
  void subscriptionInactive() {
    final current = state;
    if (_token == null || current is! AuthAuthenticated) return;
    _emit(
      AuthSubscriptionInactive(
        current.profile.withSubscriptionStatus(SubscriptionStatus.expired),
      ),
    );
  }

  /// Хук для `ApiClient`: `503 subscription_unavailable`. Подписка не просрочена, её не удалось проверить: экран
  /// «нет связи» с «Повторить» (повтор заново читает `/me`).
  void subscriptionUnavailable() {
    if (_token == null || state is! AuthAuthenticated) return;
    _emit(const AuthUnavailable(UnavailableReason.server));
  }

  bool _checkingPayment = false;

  /// Проверка оплаты: заново `/me`. Подписка действует (или статус незнакомый) — основное приложение, роутер ведёт на
  /// «Обзор». Не действует — остаётся экран оплаты (по кнопке с пометкой «пока не подтверждена»). Нет связи или сервер
  /// недоступен — остаётся экран оплаты, под кнопкой причина. `401` — сессия закончена. С [silent] (возврат из фона)
  /// экран не меняется, пока не появится решение: ни индикатора, ни сообщений об ошибке.
  Future<void> checkPayment({bool silent = false}) async {
    final current = state;
    if (current is! AuthSubscriptionInactive || _token == null) return;
    if (_checkingPayment) return;
    final token = _token;
    _checkingPayment = true;
    if (!silent) {
      _emit(AuthSubscriptionInactive(current.profile, checking: true));
    }
    try {
      final profile = await _api.me();
      if (_token != token || state is! AuthSubscriptionInactive) return;
      if (profile.accessClosed) {
        _emit(
          AuthSubscriptionInactive(
            profile,
            notice: silent ? null : PaymentCheckNotice.notConfirmed,
          ),
        );
      } else {
        _emit(AuthAuthenticated(profile));
      }
    } on ApiException catch (e) {
      if (_token != token || state is! AuthSubscriptionInactive) return;
      if (e is ApiUnauthorized) {
        await expireSession();
        return;
      }
      final previous = (state as AuthSubscriptionInactive).profile;
      _emit(
        AuthSubscriptionInactive(
          previous,
          notice: silent
              ? null
              : switch (e) {
                  ApiNetworkError() ||
                  ApiTimeout() => PaymentCheckNotice.network,
                  _ => PaymentCheckNotice.server,
                },
        ),
      );
    } finally {
      _checkingPayment = false;
    }
  }

  /// Сбрасывает сессию: токен, имя и код входа из памяти и из Keychain, экран кода активации с пояснением. Повторные вызовы
  /// ничего не делают.
  Future<void> expireSession() async {
    if (_token == null || _revokingIssuedToken) return;
    _forgetSession();
    _emit(const AuthNeedsCode(notice: AuthNotice.sessionExpired));
    await wipeSessionData(tokens: _tokens, names: _names, pins: _pins);
  }

  /// Активация по коду. Порядок важен: код потрачен будет только если сервер ответил успехом, поэтому токен сохраняется до
  /// входа, а прежние данные кода входа стираются до токена (недосозданный код нового клиента не должен остаться под чужим кодом).
  /// Успех — токен сохранён и открыт экран создания кода ([AuthCreatingPin]); приветствие и «Обзор» после кода и Face ID.
  /// Код-пароль телефона не нужен: токен лежит в Keychain без него.
  Future<ActivationOutcome> activate({
    required String code,
    required String deviceLabel,
  }) async {
    final ActivatedSession session;
    try {
      session = await _api.activate(code: code, deviceLabel: deviceLabel);
    } on ApiException catch (e) {
      return switch (e) {
        ApiUnauthorized() => ActivationOutcome.invalidCode,
        ApiRateLimited() => ActivationOutcome.rateLimited,
        ApiNetworkError() => ActivationOutcome.networkError,
        ApiTimeout() => ActivationOutcome.timeout,
        ApiServerError() => ActivationOutcome.serverError,
        _ => ActivationOutcome.unexpected,
      };
    }

    try {
      await _pins.deleteAll();
      await _tokens.write(session.token);
    } on Exception {
      await _revokeIssuedToken(session.token);
      return ActivationOutcome.storageFailed;
    }

    _forgetPinData();
    _token = session.token;
    _firstName = session.firstName;
    _greetingName = session.firstName;
    _pausedAt = null;
    _welcome = null;
    await _storeName(session.firstName);
    _emit(const AuthCreatingPin());
    return ActivationOutcome.success;
  }

  /// Токен выдан, но сохранить его не удалось, и им никто не сможет воспользоваться: отзываем его на сервере,
  /// чтобы он не занимал одно из мест клиента. Токен на время запроса лежит в памяти (по нему `ApiClient`
  /// ставит `Authorization`), потом убирается. Любые ошибки игнорируются; состояние не меняется.
  Future<void> _revokeIssuedToken(String issued) async {
    _revokingIssuedToken = true;
    _token = issued;
    try {
      await _api.logout();
    } on Exception {
      // отзыв необязателен: токен и так потерян
    } finally {
      _token = null;
      _revokingIssuedToken = false;
    }
  }

  /// Выход: токен на устройстве стирается всегда, даже если сервер не ответил.
  Future<void> logout() async {
    var serverConfirmed = true;
    if (_token != null) {
      try {
        await _api.logout();
      } on ApiUnauthorized {
        // токен уже не действует — для сервера это тот же выход
      } on ApiException {
        serverConfirmed = false;
      }
    }
    if (_token == null && state is AuthNeedsCode) {
      // сессию уже сбросил хук 401: стирание выполнено им
      _emit(const AuthNeedsCode());
      return;
    }
    final wiped = await _wipeSession();
    _emit(
      AuthNeedsCode(
        notice: !wiped.token
            ? AuthNotice.signedOutTokenNotWiped
            : (serverConfirmed ? null : AuthNotice.signedOutServerUnconfirmed),
      ),
    );
  }

  /// Приложение ушло в фон (событие `hidden` или `paused`). Время ухода запоминается один раз: второе событие того же ухода (после
  /// `hidden` приходит `paused`) его не сдвигает.
  void onAppPaused() {
    if (_token != null) _pausedAt ??= _clock();
  }

  /// Самое раннее событие возврата из фона (`hidden` → `inactive`): решение о блокировке принимается здесь, а не на `resumed`.
  /// Если в фоне было дольше срока автоблокировки ([autoLock]; у «сразу» любое время), токен убирается из памяти и состояние сразу `AuthLocked` (экран кода рисуется в первом
  /// же кадре возврата, данные «Обзора» не мелькают); Face ID запустит [onAppResumed]. Иначе только забывает время ухода. Пока
  /// идёт создание кода, повтор или предложение Face ID, блокировать нечем (кода ещё нет): ничего не меняется.
  void onAppReturning() {
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (_token == null || pausedAt == null || _inSetup) return;
    if (_locksAfter(_clock().difference(pausedAt))) _enterLocked();
  }

  /// Приложение активно. Если решение о блокировке ещё не принято (события `inactive` не было), принимает его здесь; иначе на
  /// экране оплаты подписка проверяется заново. Face ID при блокировке запрашивает слой приветствия, не Cubit.
  Future<void> onAppResumed() async {
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (_token == null || _inSetup) return;
    if (pausedAt != null && _locksAfter(_clock().difference(pausedAt))) {
      _enterLocked();
      return;
    }
    // На экране оплаты возврат из фона заново проверяет подписку (оплату могли подтвердить, пока приложение было свёрнуто);
    // в остальных состояниях `checkPayment` ничего не делает и `/me` не запрашивает.
    await checkPayment(silent: true);
  }
}
