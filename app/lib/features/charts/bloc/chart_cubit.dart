import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/state/section.dart';
import '../data/charts_api.dart';
import '../data/charts_models.dart';

/// Одна карточка раздела «Графики»: свои данные, своя ошибка, своя загрузка ([Section]). Карточки независимы: сбой одной не
/// гасит остальные. [load] и [refresh] запускают один цикл; пока он идёт, повторный вызов новых запросов не создаёт.
/// `401`, `403 subscription_inactive` и `503 subscription_unavailable` (всё [ApiAccessClosed]) состояния не рисуют: экран
/// уже уходит (оплата, код, «Нет связи»). После [close] запросов и состояний нет. Последний удачный ответ остаётся на
/// карточке, если обновление не удалось; при смене периода ([setMonths]) старые данные другого периода не показываются.
class ChartCubit<T> extends Cubit<Section<T>> {
  ChartCubit({required this._loader, this._months = defaultChartMonths})
    : super(Section<T>.loading());

  final Future<T> Function(int months) _loader;
  int _months;

  Future<void>? _running;

  /// Сколько месяцев сейчас запрошено (у карточек без периода значение не используется).
  int get months => _months;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  /// Новый период: прежние данные другого периода убираются, запрос идёт заново.
  Future<void> setMonths(int months) {
    if (isClosed || months == _months) return Future<void>.value();
    _months = months;
    _running =
        null; // ответ на прежний период уже не нужен (см. проверку в _run)
    _emit(Section<T>.loading());
    return _fetch();
  }

  Future<void> _fetch() {
    if (isClosed) return Future<void>.value();
    final running = _running;
    if (running != null) return running;
    _emit(state.started());
    late final Future<void> run;
    run = _run(_months).whenComplete(() {
      if (identical(_running, run)) _running = null;
    });
    _running = run;
    return run;
  }

  Future<void> _run(int months) async {
    try {
      final value = await _loader(months);
      // за время запроса период сменили: это ответ на прежний
      if (months != _months) return;
      _emit(state.loaded(value));
    } on ApiAccessClosed {
      if (months == _months) _emit(state.stopped());
    } on Object catch (e) {
      if (months == _months) {
        _emit(state.failed(classifyFailure(e, hasQuota: false)));
      }
    }
  }

  void _emit(Section<T> next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}

/// Расходы по статьям за прошлый месяц: отдельный Cubit детали «Расходы по статьям» (переключатель «прошлый месяц / этот»).
/// Создаётся лениво, на первом выборе прошлого месяца: пока его не выбрали, запроса нет. Главная карточка расходов от него не
/// зависит (она показывает этот месяц и берёт [ChartCubit] с `ExpensesChart`).
class ExpensesLastMonthCubit extends ChartCubit<ExpensesChart> {
  ExpensesLastMonthCubit({required super.loader});
}
