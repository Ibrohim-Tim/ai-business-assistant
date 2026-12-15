import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/state/section.dart';
import '../../money/bloc/money_cubit.dart';
import '../data/store_scope.dart';
import '../data/stores_api.dart';
import '../data/stores_models.dart';

/// Справочники клиента: грузятся один раз на оболочку. Нет разбивки или ошибка — блоки «Магазины» и «Сотрудники» не показываются.
class DimensionsCubit extends Cubit<Section<Dimensions>> {
  DimensionsCubit(this._api) : super(const Section.loading());

  final StoresApi _api;

  Future<void> load() async {
    if (isClosed) return;
    emit(state.started());
    try {
      final data = await _api.dimensions();
      if (!isClosed) emit(state.loaded(data));
    } on ApiAccessClosed {
      if (!isClosed) emit(const Section());
    } on Object catch (error) {
      if (!isClosed) {
        emit(
          state.failed(
            error is FormatException || error is TypeError
                ? SectionFailure.badResponse
                : classifyFailure(error, hasQuota: false),
          ),
        );
      }
    }
  }
}

/// Общий фильтр магазинов: пустой набор — все магазины. Выбор помнится на устройстве и передаётся слою запросов через [StoreScope].
class StoreFilterCubit extends Cubit<Set<String>> {
  StoreFilterCubit(this._store, this._scope) : super(const {});

  final StoreFilterStore _store;
  final StoreScope _scope;

  Future<void> restore() async {
    final saved = await _store.read();
    if (isClosed || saved.isEmpty) return;
    _scope.ids = saved;
    emit(saved);
  }

  /// Применяет выбор; пустой набор — «все магазины». Тот же набор ничего не меняет и не пишет.
  Future<void> select(Set<String> ids) async {
    final next = {...ids};
    if (setEquals(next, state)) return;
    _scope.ids = next;
    emit(next);
    await _store.write(next);
  }

  /// Выбранных магазинов у клиента нет (другой клиент, перезагрузка данных): из выбора уходят чужие, остаток сохраняется; не осталось
  /// ничего или выбраны все магазины клиента — «все магазины».
  Future<void> reconcile(Dimensions dims) async {
    if (state.isEmpty) return;
    final known = {for (final s in dims.stores) s.id};
    final kept = state.where(known.contains).toSet();
    await select(kept.length == known.length ? const {} : kept);
  }
}

/// Экран «Магазины»: ключ — диапазон (`month`, `year`, `all`); магазин фильтра читается в момент запроса.
class StoresOverviewCubit extends MoneyCubit<String, StoresOverview> {
  StoresOverviewCubit(StoresApi api, StoreScope scope)
    : super('year', (range) => api.overview(range, storeIds: scope.query));
}

/// Карточка магазина: ключ — диапазон.
class StoreCardCubit extends MoneyCubit<String, StoreCard> {
  StoreCardCubit(StoresApi api, String id)
    : super('year', (range) => api.store(id, range));
}

class EmployeesState {
  const EmployeesState({
    this.query = '',
    this.departmentId,
    this.sort = 'name',
    this.section = const Section(loading: true),
  });

  final String query;
  final String? departmentId;
  final String sort;
  final Section<EmployeesReport> section;

  EmployeesState copyWith({
    String? query,
    String? Function()? departmentId,
    String? sort,
    Section<EmployeesReport>? section,
  }) => EmployeesState(
    query: query ?? this.query,
    departmentId: departmentId == null ? this.departmentId : departmentId(),
    sort: sort ?? this.sort,
    section: section ?? this.section,
  );
}

/// «Сотрудники»: поиск, отдел и сортировка. Каждое изменение запрашивает сервер заново; устаревший ответ отбрасывается.
class EmployeesCubit extends Cubit<EmployeesState> {
  EmployeesCubit(this._api) : super(const EmployeesState());

  final StoresApi _api;
  int _generation = 0;

  Future<void> setQuery(String query) {
    emit(state.copyWith(query: query, section: state.section.started()));
    return load();
  }

  Future<void> setDepartment(String? id) {
    emit(
      state.copyWith(departmentId: () => id, section: state.section.started()),
    );
    return load();
  }

  Future<void> setSort(String sort) {
    emit(state.copyWith(sort: sort, section: state.section.started()));
    return load();
  }

  Future<void> load() async {
    if (isClosed) return;
    final generation = ++_generation;
    final s = state;
    emit(s.copyWith(section: s.section.started()));
    try {
      final data = await _api.employees(
        query: s.query.trim(),
        departmentId: s.departmentId,
        sort: s.sort,
      );
      if (isClosed || generation != _generation) return;
      emit(state.copyWith(section: state.section.loaded(data)));
    } on ApiAccessClosed {
      if (isClosed || generation != _generation) return;
      emit(state.copyWith(section: const Section()));
    } on Object catch (error) {
      if (isClosed || generation != _generation) return;
      emit(
        state.copyWith(
          section: state.section.failed(
            error is FormatException || error is TypeError
                ? SectionFailure.badResponse
                : classifyFailure(error, hasQuota: false),
          ),
        ),
      );
    }
  }
}
