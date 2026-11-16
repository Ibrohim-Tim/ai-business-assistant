import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/storage/install_marker.dart';
import '../../../core/storage/token_store.dart';
import '../../../core/time/app_clock.dart';
import '../data/auth_api.dart';
import '../../subscription/data/subscription_models.dart';
import '../data/biometrics.dart';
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

  /// На телефоне нет код-пароля: токен сохранить нельзя. Проверено до обращения к серверу, код не потрачен.
  passcodeNotSet,

  /// Сервер выдал токен, но сохранить его в Keychain не удалось: вход не выполнен, код потрачен.
  /// Выданный токен отзывается на сервере по возможности (ошибки отзыва не меняют исход).
  storageFailed,

  unexpected,
}

/// Сессия приложения: старт, разблокировка, активация, выход.
///
/// Токен держится в памяти только пока приложение разблокировано ([token]); в Keychain он лежит всегда.
class AuthCubit extends Cubit<AuthState> {
  AuthCubit({
    required this._tokens,
    required this._marker,
    required this._biometrics,
    required this._api,
    DateTime Function()? clock,
    this.relockAfter = const Duration(minutes: 5),
  }) : _clock = clock ?? systemNow,
       super(const AuthStarting());

  /// Повторная блокировка: приложение было в фоне дольше этого срока.
  final Duration relockAfter;

  final TokenStore _tokens;
  final InstallMarker _marker;
  final Biometrics _biometrics;
  final AuthApi _api;
  final DateTime Function() _clock;

  String? _token;
  DateTime? _pausedAt;

  /// Идёт отзыв только что выданного токена после сбоя записи: ответ `401` на него не сбрасывает сессию.
  bool _revokingIssuedToken = false;

  /// Текущий токен для `Authorization`; null, пока приложение заблокировано или вход не выполнен.
  String? get token => _token;

  void _emit(AuthState next) {
    if (!isClosed) emit(next);
  }

  /// Запуск приложения.
  Future<void> start() async {
    if (state is! AuthStarting) _emit(const AuthStarting());
    try {
      await clearTokenOnFirstRun(tokens: _tokens, marker: _marker);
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
      _emit(const AuthNeedsCode());
      return;
    }
    _emit(const AuthLocked());
    await unlock();
  }

  /// Face ID (или код-пароль устройства); при успехе токен читается из Keychain в память.
  Future<void> unlock() async {
    final current = state;
    if (current is! AuthLocked || current.busy) return;
    _emit(const AuthLocked(busy: true));
    final result = await _biometrics.authenticate(
      reason: 'Подтвердите вход в приложение',
    );
    if (result != UnlockResult.success) {
      _emit(AuthLocked(unavailable: result == UnlockResult.unavailable));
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
      _emit(const AuthNeedsCode());
      return;
    }
    _token = stored;
    await _loadProfile();
  }

  Future<void> _loadProfile() async {
    _emit(const AuthConnecting());
    try {
      final profile = await _api.me();
      if (_token == null) return;
      _emit(_stateFor(profile));
    } on ApiException catch (e) {
      if (_token == null) return;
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

  /// Сбрасывает сессию: токен из памяти и из Keychain, экран кода с пояснением. Повторные вызовы ничего не делают.
  Future<void> expireSession() async {
    if (_token == null || _revokingIssuedToken) return;
    _token = null;
    _pausedAt = null;
    _emit(const AuthNeedsCode(notice: AuthNotice.sessionExpired));
    await _wipeToken();
  }

  Future<bool> _wipeToken() async {
    try {
      await _tokens.delete();
      return true;
    } on Exception {
      return false;
    }
  }

  /// Активация по коду. Порядок важен: код потрачен будет только если сервер ответил успехом, поэтому
  /// наличие код-пароля проверяется до запроса, а токен сохраняется до входа.
  Future<ActivationOutcome> activate({
    required String code,
    required String deviceLabel,
  }) async {
    try {
      if (!await _biometrics.isDeviceSupported()) {
        return ActivationOutcome.passcodeNotSet;
      }
    } on Exception {
      return ActivationOutcome.unexpected;
    }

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
      await _tokens.write(session.token);
    } on Exception {
      await _revokeIssuedToken(session.token);
      return ActivationOutcome.storageFailed;
    }

    _token = session.token;
    _pausedAt = null;
    await _loadProfile();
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
    _token = null;
    _pausedAt = null;
    final wiped = await _wipeToken();
    _emit(
      AuthNeedsCode(
        notice: !wiped
            ? AuthNotice.signedOutTokenNotWiped
            : (serverConfirmed ? null : AuthNotice.signedOutServerUnconfirmed),
      ),
    );
  }

  /// Приложение ушло в фон.
  void onAppPaused() {
    if (_token != null) _pausedAt = _clock();
  }

  /// Приложение вернулось: если в фоне было дольше [relockAfter], токен убирается из памяти и нужен Face ID; иначе на экране
  /// оплаты подписка проверяется заново.
  Future<void> onAppResumed() async {
    final pausedAt = _pausedAt;
    _pausedAt = null;
    if (_token == null) return;
    if (pausedAt != null && _clock().difference(pausedAt) > relockAfter) {
      _token = null;
      _emit(const AuthLocked());
      await unlock();
      return;
    }
    // На экране оплаты возврат из фона заново проверяет подписку (оплату могли подтвердить, пока приложение было свёрнуто);
    // в остальных состояниях `checkPayment` ничего не делает и `/me` не запрашивает.
    await checkPayment(silent: true);
  }
}
