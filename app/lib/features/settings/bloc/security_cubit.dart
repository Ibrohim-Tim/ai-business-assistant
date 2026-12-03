import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../auth/bloc/auth_cubit.dart';
import '../../auth/domain/auto_lock.dart';

/// Что показать пользователю после действия в разделе «Безопасность».
enum SecurityNotice {
  /// Face ID не включён: проверка не прошла или отменена.
  faceIdNotConfirmed,

  /// Значение не записалось в защищённое хранилище телефона: прежнее осталось.
  saveFailed,
}

class SecuritySettings extends Equatable {
  const SecuritySettings({
    this.loaded = false,
    this.faceIdAvailable = false,
    this.faceIdEnabled = false,
    this.autoLock = AutoLock.byDefault,
    this.busy = false,
    this.notice,
  });

  /// Доступность Face ID прочитана (до этого переключатель неактивен).
  final bool loaded;
  final bool faceIdAvailable;
  final bool faceIdEnabled;
  final AutoLock autoLock;

  /// Идёт проверка Face ID: повторное нажатие не принимается.
  final bool busy;
  final SecurityNotice? notice;

  SecuritySettings copyWith({
    bool? loaded,
    bool? faceIdAvailable,
    bool? faceIdEnabled,
    AutoLock? autoLock,
    bool? busy,
    SecurityNotice? notice,
    bool clearNotice = false,
  }) => SecuritySettings(
    loaded: loaded ?? this.loaded,
    faceIdAvailable: faceIdAvailable ?? this.faceIdAvailable,
    faceIdEnabled: faceIdEnabled ?? this.faceIdEnabled,
    autoLock: autoLock ?? this.autoLock,
    busy: busy ?? this.busy,
    notice: clearNotice ? null : (notice ?? this.notice),
  );

  @override
  List<Object?> get props => [
    loaded,
    faceIdAvailable,
    faceIdEnabled,
    autoLock,
    busy,
    notice,
  ];
}

/// Раздел «Безопасность» экрана настроек: Face ID и автоблокировка. Значения лежат в `AuthCubit` (он решает о блокировке) и в
/// Keychain; здесь только представление для экрана. Смена кода идёт отдельным экраном.
class SecurityCubit extends Cubit<SecuritySettings> {
  SecurityCubit(this._auth)
    : super(
        SecuritySettings(
          faceIdEnabled: _auth.faceIdEnabled,
          autoLock: _auth.autoLock,
        ),
      );

  final AuthCubit _auth;

  /// Узнаёт, есть ли на телефоне настроенный Face ID.
  Future<void> load() async {
    final available = await _auth.faceIdAvailable();
    if (isClosed) return;
    emit(
      state.copyWith(
        loaded: true,
        faceIdAvailable: available,
        faceIdEnabled: _auth.faceIdEnabled,
        autoLock: _auth.autoLock,
      ),
    );
  }

  Future<void> setFaceId(bool enable) async {
    if (state.busy) return;
    emit(state.copyWith(busy: true, clearNotice: true));
    final result = await _auth.setFaceId(enable);
    if (isClosed) return;
    emit(
      state.copyWith(
        busy: false,
        faceIdEnabled: _auth.faceIdEnabled,
        notice: switch (result) {
          FaceIdToggle.notConfirmed => SecurityNotice.faceIdNotConfirmed,
          FaceIdToggle.storageFailed => SecurityNotice.saveFailed,
          _ => null,
        },
        faceIdAvailable: result == FaceIdToggle.unavailable
            ? false
            : state.faceIdAvailable,
      ),
    );
  }

  Future<void> setAutoLock(AutoLock value) async {
    final saved = await _auth.setAutoLock(value);
    if (isClosed) return;
    emit(
      state.copyWith(
        autoLock: _auth.autoLock,
        notice: saved ? null : SecurityNotice.saveFailed,
        clearNotice: saved,
      ),
    );
  }

  /// Пользователь увидел сообщение.
  void noticeShown() => emit(state.copyWith(clearNotice: true));
}
