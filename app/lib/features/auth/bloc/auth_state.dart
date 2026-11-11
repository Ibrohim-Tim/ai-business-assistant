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

/// Токен сохранён, но не в памяти: нужен Face ID (или код-пароль устройства).
final class AuthLocked extends AuthState {
  const AuthLocked({this.busy = false, this.unavailable = false});

  /// Идёт запрос Face ID.
  final bool busy;

  /// Ни Face ID, ни код-пароль на устройстве недоступны.
  final bool unavailable;

  @override
  List<Object?> get props => [busy, unavailable];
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
