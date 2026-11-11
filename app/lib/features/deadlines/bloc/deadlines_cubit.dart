import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/state/section.dart';
import '../data/deadlines_api.dart';
import 'deadlines_state.dart';

/// Экран «Сроки»: [load] и [refresh] запускают один цикл; пока он идёт, повторный вызов новых запросов не создаёт.
/// `401`, `403 subscription_inactive` и `503 subscription_unavailable` (всё [ApiAccessClosed]) состояния не рисуют (сессию уже закончил [ApiClient], роутер уводит на экран кода); после [close] запросов и
/// состояний нет. Последний удачный ответ остаётся на экране, если обновление не удалось.
class DeadlinesCubit extends Cubit<DeadlinesState> {
  DeadlinesCubit({required this._api}) : super(const Section.loading());

  final DeadlinesApi _api;

  Future<void>? _running;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  Future<void> _fetch() {
    if (isClosed) return Future<void>.value();
    final running = _running;
    if (running != null) return running;
    _emit(state.started());
    final run = _run().whenComplete(() => _running = null);
    _running = run;
    return run;
  }

  Future<void> _run() async {
    try {
      final report = await _api.deadlines();
      _emit(state.loaded(report));
    } on ApiAccessClosed {
      _emit(state.stopped());
    } on Object catch (e) {
      _emit(state.failed(classifyFailure(e, hasQuota: false)));
    }
  }

  void _emit(DeadlinesState next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}
