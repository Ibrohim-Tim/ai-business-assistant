import 'package:equatable/equatable.dart';

import '../data/auth_api.dart';

/// Почему показан экран кода.
enum AuthNotice {
  /// Сервер не принял токен (отозван или истёк).
  sessionExpired,

  /// Вышли, но сервер выход не подтвердил: токен на сервере мог остаться.
  signedOutServerUnconfirmed,

  /// Вышли, но стереть токен на этом устройстве не удалось.
  signedOutTokenNotWiped,

  /// Десять неверных вводов кода подряд: данные на телефоне стёрты.
  pinAttemptsExhausted,
}

/// Подсказка на экране создания кода.
enum PinNotice {
  /// Код при подтверждении не совпал с придуманным: ввод нового кода начат заново.
  mismatch,
}

/// Почему нельзя продолжить без повтора.
enum UnavailableReason { network, server, storage }

sealed class AuthState extends Equatable {
  const AuthState();

  @override
  List<Object?> get props => const [];
}

/// Запуск: проверка первого запуска и хранилища.
final class AuthStarting extends AuthState {
  const AuthStarting();
}

/// Нужен код активации.
final class AuthNeedsCode extends AuthState {
  const AuthNeedsCode({this.notice});

  final AuthNotice? notice;

  @override
  List<Object?> get props => [notice];
}

/// Токен сохранён, но не в памяти: нужен свой код входа (или Face ID, если он включён). Этот же экран — «пауза после неверных
/// вводов»: клавиатура отключена до [pausedUntil].
final class AuthLocked extends AuthState {
  const AuthLocked({
    this.busy = false,
    this.faceId = false,
    this.failures = 0,
    this.pausedUntil,
  });

  /// Идёт запрос Face ID.
  final bool busy;

  /// Face ID включён: на экране есть кнопка «Face ID» и запрос стартует сам.
  final bool faceId;

  /// Неверных вводов подряд (после пятого и до десятого экран предупреждает о стирании).
  final int failures;

  /// Пауза после неверных вводов до этого момента (по часам приложения); `null` — паузы нет.
  final DateTime? pausedUntil;

  @override
  List<Object?> get props => [busy, faceId, failures, pausedUntil];
}

/// Первый вход: после активации нужно придумать код (5 цифр). Сам код в состояние не попадает.
final class AuthCreatingPin extends AuthState {
  const AuthCreatingPin({this.notice});

  final PinNotice? notice;

  @override
  List<Object?> get props => [notice];
}

/// Первый вход: придуманный код повторяют. Первый ввод хранится только в памяти Cubit, не в состоянии.
final class AuthConfirmingPin extends AuthState {
  const AuthConfirmingPin();
}

/// Первый вход: предложение включить Face ID (есть биометрия и код уже создан).
final class AuthOfferingFaceId extends AuthState {
  const AuthOfferingFaceId({this.busy = false, this.failed = false});

  /// Идёт пробный запрос Face ID.
  final bool busy;

  /// Пробный запрос не прошёл (или отменён): Face ID остаётся выключенным.
  final bool failed;

  @override
  List<Object?> get props => [busy, failed];
}

/// Токен в памяти, загружается профиль.
final class AuthConnecting extends AuthState {
  const AuthConnecting();
}

/// Нет связи, сервер недоступен или хранилище не отвечает; токен цел, можно повторить.
final class AuthUnavailable extends AuthState {
  const AuthUnavailable(this.reason);

  final UnavailableReason reason;

  @override
  List<Object?> get props => [reason];
}

final class AuthAuthenticated extends AuthState {
  const AuthAuthenticated(this.profile);

  final ClientProfile profile;

  @override
  List<Object?> get props => [profile];
}

/// Чем кончилась проверка оплаты на экране «Оплата истекла».
enum PaymentCheckNotice {
  /// Сервер ответил, подписка всё ещё не действует.
  notConfirmed,

  /// Запрос не дошёл или сервер не ответил вовремя.
  network,

  /// Сервер недоступен.
  server,
}

/// Подписка не действует (`/me` отдал `expired` или `none`, либо отчёт или ассистент ответили `403 subscription_inactive`):
/// вместо основного приложения экран «Оплата истекла». Профиль нужен экрану ради реквизитов оплаты. Роутер выводит из
/// оболочки вкладок, поэтому их Cubit закрываются, а данные отчётов пропадают.
final class AuthSubscriptionInactive extends AuthState {
  const AuthSubscriptionInactive(
    this.profile, {
    this.checking = false,
    this.notice,
  });

  final ClientProfile profile;

  /// Идёт проверка оплаты по кнопке.
  final bool checking;

  /// Итог последней проверки по кнопке (на экране под кнопкой).
  final PaymentCheckNotice? notice;

  @override
  List<Object?> get props => [profile, checking, notice];
}
