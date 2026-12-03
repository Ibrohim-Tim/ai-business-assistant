import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/state/section.dart';
import '../data/expenses_api.dart';
import '../data/expenses_models.dart';

/// Экран «Расходы»: выбранный диапазон и секция данных. Конкретный период (месяц или год) выбирает сервер: текущий, пока не задан
/// другой.
class ExpensesState extends Equatable {
  const ExpensesState({
    this.range = ExpensesRange.month,
    this.section = const Section<ExpensesOverview>.loading(),
  });

  final ExpensesRange range;
  final Section<ExpensesOverview> section;

  ExpensesState copyWith({
    ExpensesRange? range,
    Section<ExpensesOverview>? section,
  }) => ExpensesState(
    range: range ?? this.range,
    section: section ?? this.section,
  );

  @override
  List<Object?> get props => [range, section];
}

/// `401`, `403 subscription_inactive` и `503 subscription_unavailable` (всё [ApiAccessClosed]) состояния не рисуют: сессию уже
/// закончил [ApiClient]. Последний удачный ответ остаётся на экране, если обновление не удалось. Устаревший ответ (диапазон успели
/// сменить) отбрасывается.
class ExpensesCubit extends Cubit<ExpensesState> {
  ExpensesCubit({required this._api}) : super(const ExpensesState());

  final ExpensesApi _api;
  int _generation = 0;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  /// Переключатель «Месяц / Год / Всё»: данные прежнего диапазона не остаются на экране.
  Future<void> selectRange(ExpensesRange range) {
    if (range == state.range && !state.section.isIdle) {
      return Future<void>.value();
    }
    _emit(ExpensesState(range: range));
    return _fetch();
  }

  Future<void> _fetch() async {
    if (isClosed) return;
    final generation = ++_generation;
    final range = state.range;
    _emit(state.copyWith(section: state.section.started()));
    try {
      final overview = await _api.overview(range);
      if (generation != _generation) return;
      _emit(state.copyWith(section: state.section.loaded(overview)));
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

  void _emit(ExpensesState next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}
