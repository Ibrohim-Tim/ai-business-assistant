import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/state/section.dart';
import '../data/control_api.dart';
import '../data/control_models.dart';

/// Итог смены статуса: сохранено, не удалось (экран скажет об этом) или доступ закрыт (экран уходит).
enum StatusResult { saved, failed, closed }

/// Список находок: секция данных и признак «показать скрытые и проверенные». `401`, `403 subscription_inactive` и `503
/// subscription_unavailable` (всё [ApiAccessClosed]) состояния не рисуют; показанное остаётся, если обновление не удалось.
class ControlListState extends Equatable {
  const ControlListState({
    this.showResolved = false,
    this.section = const Section<ControlList>.loading(),
  });

  final bool showResolved;
  final Section<ControlList> section;

  ControlListState copyWith({
    bool? showResolved,
    Section<ControlList>? section,
  }) => ControlListState(
    showResolved: showResolved ?? this.showResolved,
    section: section ?? this.section,
  );

  @override
  List<Object?> get props => [showResolved, section];
}

class ControlListCubit extends Cubit<ControlListState> {
  ControlListCubit({required this._api}) : super(const ControlListState());

  final ControlApi _api;
  int _generation = 0;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  /// Скрытые и проверенные в списке: запрашивает их у сервера и показывает отдельным блоком.
  Future<void> toggleResolved() {
    _emit(state.copyWith(showResolved: !state.showResolved));
    return _fetch();
  }

  Future<void> _fetch() async {
    if (isClosed) return;
    final generation = ++_generation;
    final resolved = state.showResolved;
    _emit(state.copyWith(section: state.section.started()));
    try {
      final list = await _api.findings(includeResolved: resolved);
      if (generation != _generation) return;
      _emit(state.copyWith(section: state.section.loaded(list)));
    } on ApiAccessClosed {
      if (generation != _generation) return;
      _emit(state.copyWith(section: state.section.stopped()));
    } on Object catch (e) {
      if (generation != _generation) return;
      _emit(
        state.copyWith(
          section: state.section.failed(classifyFailure(e, hasQuota: false)),
        ),
      );
    }
  }

  /// Статус находки из списка («вернуть» из решённых).
  Future<StatusResult> setStatus(String key, FindingStatus status) async {
    if (isClosed) return StatusResult.closed;
    try {
      await _api.setStatus(key, status);
    } on ApiAccessClosed {
      return StatusResult.closed;
    } on Object {
      return StatusResult.failed;
    }
    await _fetch();
    return StatusResult.saved;
  }

  void _emit(ControlListState next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}

/// Одна находка целиком (график, факты, вопрос) и смена её статуса («Отметить проверенным», «Скрыть»).
class FindingCubit extends Cubit<Section<ControlFinding>> {
  FindingCubit({required this._api, required this.key})
    : super(const Section.loading());

  final ControlApi _api;
  final String key;
  bool _saving = false;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  Future<void> _fetch() async {
    if (isClosed) return;
    _emit(state.started());
    try {
      final f = await _api.finding(key);
      _emit(state.loaded(f));
    } on ApiAccessClosed {
      _emit(state.stopped());
    } on Object catch (e) {
      _emit(state.failed(classifyFailure(e, hasQuota: false)));
    }
  }

  /// Ставит статус. Пока запрос идёт, второй не уходит. После успеха находка читается заново.
  Future<StatusResult> setStatus(FindingStatus status) async {
    if (isClosed || _saving) return StatusResult.failed;
    _saving = true;
    try {
      await _api.setStatus(key, status);
    } on ApiAccessClosed {
      return StatusResult.closed;
    } on Object {
      return StatusResult.failed;
    } finally {
      _saving = false;
    }
    await _fetch();
    return StatusResult.saved;
  }

  void _emit(Section<ControlFinding> next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}

/// «Качество данных».
class QualityCubit extends Cubit<Section<ControlQuality>> {
  QualityCubit({required this._api}) : super(const Section.loading());

  final ControlApi _api;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  Future<void> _fetch() async {
    if (isClosed) return;
    _emit(state.started());
    try {
      _emit(state.loaded(await _api.quality()));
    } on ApiAccessClosed {
      _emit(state.stopped());
    } on Object catch (e) {
      _emit(state.failed(classifyFailure(e, hasQuota: false)));
    }
  }

  void _emit(Section<ControlQuality> next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}

/// Число открытых важных находок для карточки на «Обзоре». Грузится отдельно от секций «Обзора» (приветствие их ждёт, этот запрос нет);
/// сбой карточку просто убирает, ошибки на «Обзоре» она не рисует.
class ControlSummaryCubit extends Cubit<Section<int>> {
  ControlSummaryCubit({required this._api}) : super(const Section.loading());

  final ControlApi _api;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  Future<void> _fetch() async {
    if (isClosed) return;
    _emit(state.started());
    try {
      _emit(state.loaded(await _api.importantCount()));
    } on ApiAccessClosed {
      _emit(state.stopped());
    } on Object catch (e) {
      _emit(state.failed(classifyFailure(e, hasQuota: false)));
    }
  }

  void _emit(Section<int> next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}
