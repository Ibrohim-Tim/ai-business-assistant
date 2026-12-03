import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/state/section.dart';
import '../data/expenses_api.dart';
import '../data/expenses_models.dart';

/// Экран статьи: выбранная разбивка и секция данных.
class CategoryState extends Equatable {
  const CategoryState({
    this.by = ExpensesBreakdown.suppliers,
    this.section = const Section<ExpenseCategoryDetail>.loading(),
  });

  final ExpensesBreakdown by;
  final Section<ExpenseCategoryDetail> section;

  CategoryState copyWith({
    ExpensesBreakdown? by,
    Section<ExpenseCategoryDetail>? section,
  }) => CategoryState(by: by ?? this.by, section: section ?? this.section);

  @override
  List<Object?> get props => [by, section];
}

/// Статья [name] за [range] и [period] (период берётся из экрана «Расходы», без него сервер берёт текущий). Закрытие доступа
/// состояния не рисует (как у остальных Cubit данных).
class CategoryCubit extends Cubit<CategoryState> {
  CategoryCubit({
    required this._api,
    required this.name,
    required this.range,
    this.period,
  }) : super(const CategoryState());

  final ExpensesApi _api;
  final String name;
  final ExpensesRange range;
  final String? period;
  int _generation = 0;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  Future<void> selectBreakdown(ExpensesBreakdown by) {
    if (by == state.by) return Future<void>.value();
    _emit(CategoryState(by: by, section: state.section.started()));
    return _fetch();
  }

  Future<void> _fetch() async {
    if (isClosed) return;
    final generation = ++_generation;
    final by = state.by;
    _emit(state.copyWith(section: state.section.started()));
    try {
      final detail = await _api.category(
        name,
        range: range,
        period: period,
        by: by,
      );
      if (generation != _generation) return;
      _emit(state.copyWith(section: state.section.loaded(detail)));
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

  void _emit(CategoryState next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}
