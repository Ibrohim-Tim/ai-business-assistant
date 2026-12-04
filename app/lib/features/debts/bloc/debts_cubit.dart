import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/state/section.dart';
import '../data/debts_api.dart';
import '../data/debts_models.dart';

/// Сколько контрагентов в одном показе списка и сколько добавляет «Ещё N контрагентов».
const int debtsPageSize = 10;

class DebtsState extends Equatable {
  const DebtsState({
    required this.query,
    this.section = const Section<DebtsOverview>.loading(),
    this.loadingMore = false,
    this.moreFailed = false,
  });

  final DebtQuery query;
  final Section<DebtsOverview> section;

  /// Идёт загрузка следующей страницы списка.
  final bool loadingMore;

  /// Следующая страница не загрузилась: прежняя остаётся, кнопка «Ещё» повторяет.
  final bool moreFailed;

  DebtsState copyWith({
    DebtQuery? query,
    Section<DebtsOverview>? section,
    bool? loadingMore,
    bool? moreFailed,
  }) => DebtsState(
    query: query ?? this.query,
    section: section ?? this.section,
    loadingMore: loadingMore ?? this.loadingMore,
    moreFailed: moreFailed ?? this.moreFailed,
  );

  @override
  List<Object?> get props => [query, section, loadingMore, moreFailed];
}

/// «Долги»: список контрагентов стороны с сортировкой, фильтрами и поиском. Закрытие доступа (401, подписка) ошибок не рисует,
/// показанное остаётся. Устаревший ответ (параметры успели смениться) отбрасывается.
class DebtsCubit extends Cubit<DebtsState> {
  DebtsCubit({required this._api, required DebtQuery query})
    : super(DebtsState(query: query));

  final DebtsApi _api;
  int _generation = 0;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  /// Меняет параметры и перечитывает список с начала. Смена стороны сбрасывает показанное (суммы чужой стороны не должны мелькать).
  Future<void> setQuery(DebtQuery query) {
    final sideChanged = query.side != state.query.side;
    _emit(
      state.copyWith(
        query: query,
        section: sideChanged ? const Section<DebtsOverview>.loading() : null,
        moreFailed: false,
      ),
    );
    return _fetch();
  }

  Future<void> _fetch() async {
    if (isClosed) return;
    final generation = ++_generation;
    _emit(
      state.copyWith(
        section: state.section.started(),
        loadingMore: false,
        moreFailed: false,
      ),
    );
    try {
      final data = await _api.overview(state.query, limit: debtsPageSize);
      if (generation != _generation) return;
      _emit(state.copyWith(section: state.section.loaded(data)));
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

  /// «Ещё N контрагентов»: следующая страница добавляется к показанным.
  Future<void> showMore() async {
    final data = state.section.data;
    if (isClosed || data == null || state.loadingMore || data.moreCount == 0) {
      return;
    }
    final generation = ++_generation;
    _emit(state.copyWith(loadingMore: true, moreFailed: false));
    try {
      final next = await _api.overview(
        state.query,
        limit: debtsPageSize,
        offset: data.items.length,
      );
      if (generation != _generation) return;
      _emit(
        state.copyWith(
          section: state.section.loaded(data.withMore(next)),
          loadingMore: false,
        ),
      );
    } on ApiAccessClosed {
      if (generation != _generation) return;
      _emit(state.copyWith(loadingMore: false));
    } on Object {
      if (generation != _generation) return;
      _emit(state.copyWith(loadingMore: false, moreFailed: true));
    }
  }

  void _emit(DebtsState next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}

/// Итог смены срока контрагента.
enum TermResult { saved, failed, closed }

/// Карточка контрагента и срок оплаты для него.
class DebtCardCubit extends Cubit<Section<DebtCard>> {
  DebtCardCubit({required this._api, required this.side, required this.name})
    : super(const Section.loading());

  final DebtsApi _api;
  final DebtSide side;
  final String name;
  bool _saving = false;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  Future<void> _fetch() async {
    if (isClosed) return;
    _emit(state.started());
    try {
      _emit(state.loaded(await _api.card(side, name)));
    } on ApiAccessClosed {
      _emit(state.stopped());
    } on Object catch (e) {
      _emit(state.failed(classifyFailure(e, hasQuota: false)));
    }
  }

  /// Срок оплаты для контрагента (дней) или `null` — вернуть общий срок клиента.
  Future<TermResult> setTerm(int? days) async {
    if (isClosed || _saving) return TermResult.failed;
    _saving = true;
    try {
      final card = days == null
          ? await _api.clearTerm(side, name)
          : await _api.setTerm(side, name, days);
      _emit(state.loaded(card));
      return TermResult.saved;
    } on ApiAccessClosed {
      return TermResult.closed;
    } on Object {
      return TermResult.failed;
    } finally {
      _saving = false;
    }
  }

  void _emit(Section<DebtCard> next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}
