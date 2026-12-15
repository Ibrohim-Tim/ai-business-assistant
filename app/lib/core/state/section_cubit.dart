import 'package:flutter/foundation.dart' show protected;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../network/api_error.dart';
import 'section.dart';

/// Cubit одной секции данных: один запрос, состояние [Section] (загрузка, данные, сбой).
///
/// Порядок состояний один для всех потомков: [load] и [refresh] ставят `started` (прежние данные остаются), ответ даёт `loaded`,
/// [ApiAccessClosed] (`401`, `403 subscription_inactive`, `503 subscription_unavailable`) даёт `stopped` без ошибки (сессию закончил
/// `ApiClient`, роутер уводит на экран кода), любой другой сбой даёт `failed(classifyFailure)`. Одинаковое состояние не излучается
/// повторно, после [close] состояний нет.
///
/// Потомок задаёт только [fetch]. Для cubit-а, у которого секция лежит внутри другого состояния (смена диапазона, страницы, поколение
/// запроса), этот класс не подходит: у них свой каркас.
abstract class SectionCubit<T> extends Cubit<Section<T>> {
  SectionCubit() : super(Section<T>.loading());

  /// Запрос данных секции.
  @protected
  Future<T> fetch();

  Future<void> load() => _run();

  Future<void> refresh() => _run();

  /// Сменить состояние из метода потомка (например, ответ на запись вместо повторного чтения).
  @protected
  void put(Section<T> next) {
    if (isClosed || next == state) return;
    emit(next);
  }

  Future<void> _run() async {
    if (isClosed) return;
    put(state.started());
    try {
      put(state.loaded(await fetch()));
    } on ApiAccessClosed {
      put(state.stopped());
    } on Object catch (e) {
      put(state.failed(classifyFailure(e, hasQuota: false)));
    }
  }
}
