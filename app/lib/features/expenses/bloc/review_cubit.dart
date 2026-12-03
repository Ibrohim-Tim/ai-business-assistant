import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/state/section.dart';
import '../data/expenses_api.dart';
import '../data/expenses_models.dart';

/// Итог назначения категории: сохранено, не удалось (экран скажет об этом и оставит платёж в списке) или доступ закрыт (экран уходит).
enum AssignResult { saved, failed, closed }

/// «Требует проверки»: платежи без категории и назначение категории. После сохранения список читается с начала: платёж, получивший
/// категорию, и платежи поставщика с запомненным правилом уходят из него. [loadMore] добавляет следующую страницу.
class ReviewCubit extends Cubit<Section<ExpenseReview>> {
  ReviewCubit({required this._api}) : super(const Section.loading());

  final ExpensesApi _api;
  int _generation = 0;
  bool _busy = false;

  Future<void> load() => _fetch(0);

  Future<void> refresh() => _fetch(0);

  /// Следующая страница; пока она грузится или страниц больше нет, ничего не делает.
  Future<void> loadMore() async {
    final current = state.data;
    if (isClosed ||
        _busy ||
        current == null ||
        current.items.length >= current.totalCount) {
      return;
    }
    await _fetch(current.items.length);
  }

  Future<void> _fetch(int offset) async {
    if (isClosed) return;
    final generation = ++_generation;
    _busy = true;
    _emit(state.started());
    try {
      final page = await _api.review(offset: offset);
      if (generation != _generation) return;
      final before = state.data;
      final merged = offset == 0 || before == null
          ? page
          : ExpenseReview(
              totalCount: page.totalCount,
              totalKopecks: page.totalKopecks,
              items: [...before.items, ...page.items],
              categories: page.categories,
            );
      _emit(state.loaded(merged));
    } on ApiAccessClosed {
      if (generation != _generation) return;
      _emit(state.stopped());
    } on Object catch (e) {
      if (generation != _generation) return;
      _emit(state.failed(classifyFailure(e, hasQuota: false)));
    } finally {
      if (generation == _generation) _busy = false;
    }
  }

  /// Назначает категорию платежу [key]. Пока запрос идёт, второй не уходит.
  Future<AssignResult> assign(
    String key,
    String category, {
    required bool remember,
  }) async {
    if (isClosed) return AssignResult.closed;
    try {
      await _api.assign(key, category, remember: remember);
    } on ApiAccessClosed {
      return AssignResult.closed;
    } on Object {
      return AssignResult.failed;
    }
    await _fetch(0);
    return AssignResult.saved;
  }

  void _emit(Section<ExpenseReview> next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}
