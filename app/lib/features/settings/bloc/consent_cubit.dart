import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../data/settings_api.dart';

enum ConsentStatus { loading, ready, failed }

/// Что показать после действия.
enum ConsentNotice {
  /// Не удалось связаться с сервером: прежнее значение осталось.
  saveFailed,

  /// Текст согласия на сервере другой: нужно обновить приложение.
  textChanged,
}

class ConsentState extends Equatable {
  const ConsentState({
    this.status = ConsentStatus.loading,
    this.consent,
    this.busy = false,
    this.notice,
  });

  final ConsentStatus status;
  final CloudConsent? consent;
  final bool busy;
  final ConsentNotice? notice;

  ConsentState copyWith({
    ConsentStatus? status,
    CloudConsent? consent,
    bool? busy,
    ConsentNotice? notice,
    bool clearNotice = false,
  }) => ConsentState(
    status: status ?? this.status,
    consent: consent ?? this.consent,
    busy: busy ?? this.busy,
    notice: clearNotice ? null : (notice ?? this.notice),
  );

  @override
  List<Object?> get props => [status, consent, busy, notice];
}

/// Согласие на отправку данных в облако («Свободные вопросы»): читается с сервера при открытии настроек, даётся и отзывается там же.
/// Закрытие доступа (401, подписка) ошибок не рисует: экран уже уходит.
class ConsentCubit extends Cubit<ConsentState> {
  ConsentCubit(this._api) : super(const ConsentState());

  final SettingsApi _api;

  Future<void> load() async {
    emit(state.copyWith(status: ConsentStatus.loading, clearNotice: true));
    try {
      final consent = await _api.loadCloudConsent();
      if (!isClosed) {
        emit(state.copyWith(status: ConsentStatus.ready, consent: consent));
      }
    } on ApiAccessClosed {
      // экран данных уже уводят
    } on Object {
      if (!isClosed) emit(state.copyWith(status: ConsentStatus.failed));
    }
  }

  /// Дать согласие (после того, как пользователь прочитал текст) или отозвать.
  Future<void> set(bool given) async {
    final current = state.consent;
    if (state.busy || current == null) return;
    if (given && !current.textMatchesApp) {
      emit(state.copyWith(notice: ConsentNotice.textChanged));
      return;
    }
    emit(state.copyWith(busy: true, clearNotice: true));
    try {
      final next = await _api.setCloudConsent(given: given);
      if (!isClosed) emit(state.copyWith(busy: false, consent: next));
    } on ConsentVersionMismatch {
      if (!isClosed) {
        emit(state.copyWith(busy: false, notice: ConsentNotice.textChanged));
      }
    } on ApiAccessClosed {
      if (!isClosed) emit(state.copyWith(busy: false));
    } on Object {
      if (!isClosed) {
        emit(state.copyWith(busy: false, notice: ConsentNotice.saveFailed));
      }
    }
  }

  void noticeShown() => emit(state.copyWith(clearNotice: true));
}
