import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../data/overview_api.dart';
import 'overview_state.dart';

/// Экран «Обзор»: карточка и баланс грузятся одновременно и независимо друг от друга.
///
/// - [load] и [refresh] запускают один и тот же цикл (первая загрузка и «Повторить» / pull-to-refresh);
///   пока цикл идёт, повторный вызов новых запросов не создаёт и возвращает то же ожидание;
/// - `401` состояния не рисует: [ApiClient] уже сообщил `AuthCubit`, роутер уведёт на экран кода;
///   секция просто перестаёт грузиться ([Section.isIdle]), данные остаются как были;
/// - `429` — только у карточки (у отчётов квоты нет); у баланса он считается обычным отказом сервера;
/// - после [close] запросы не начинаются и состояний не выпускается.
class OverviewCubit extends Cubit<OverviewState> {
  OverviewCubit({required this._api}) : super(const OverviewState.initial());

  final OverviewApi _api;

  Future<void>? _running;

  Future<void> load() => _fetch();

  Future<void> refresh() => _fetch();

  Future<void> _fetch() {
    if (isClosed) return Future<void>.value();
    final running = _running;
    if (running != null) return running;

    _emit(
      state.copyWith(
        insight: state.insight.started(),
        balance: state.balance.started(),
      ),
    );
    final run = Future.wait<void>([_loadInsight(), _loadBalance()])
        .then<void>((_) {})
        .whenComplete(() => _running = null);
    _running = run;
    return run;
  }

  Future<void> _loadInsight() async {
    try {
      final card = await _api.dailyInsight();
      _emit(state.copyWith(insight: state.insight.loaded(card)));
    } on ApiUnauthorized {
      _emit(state.copyWith(insight: state.insight.stopped()));
    } on Object catch (e) {
      _emit(
        state.copyWith(
          insight: state.insight.failed(_classify(e, hasQuota: true)),
        ),
      );
    }
  }

  Future<void> _loadBalance() async {
    try {
      final balance = await _api.balance();
      _emit(state.copyWith(balance: state.balance.loaded(balance)));
    } on ApiUnauthorized {
      _emit(state.copyWith(balance: state.balance.stopped()));
    } on Object catch (e) {
      _emit(
        state.copyWith(
          balance: state.balance.failed(_classify(e, hasQuota: false)),
        ),
      );
    }
  }

  /// Тип ошибки без текстов ответа. [hasQuota]: `429` значим только для секции с квотой.
  static SectionFailure _classify(Object error, {required bool hasQuota}) =>
      switch (error) {
        ApiNetworkError() => SectionFailure.network,
        ApiTimeout() => SectionFailure.timeout,
        ApiRateLimited() when hasQuota => SectionFailure.rateLimited,
        ApiRateLimited() ||
        ApiServerError() ||
        ApiRejected() ||
        ApiRedirect() => SectionFailure.server,
        ApiBadResponse() => SectionFailure.badResponse,
        _ => SectionFailure.unexpected,
      };

  /// Не выпускает состояние после [close] и повтор текущего (первый `emit` Cubit пропускает даже равное
  /// состояние, а лишняя перерисовка экрану ни к чему).
  void _emit(OverviewState next) {
    if (isClosed || next == state) return;
    emit(next);
  }
}
