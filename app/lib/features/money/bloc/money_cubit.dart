import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../../../core/state/section.dart';
import '../data/money_api.dart';
import '../data/money_models.dart';

typedef MoneySelection<K, T> = ({K key, Section<T> section});

class MoneyCubit<K, T> extends Cubit<MoneySelection<K, T>> {
  MoneyCubit(K key, this._fetch)
    : super((key: key, section: Section<T>(loading: true)));

  final Future<T> Function(K) _fetch;
  int _generation = 0;

  Future<void> select(K key) async {
    if (key != state.key && !isClosed) {
      emit((key: key, section: Section<T>(loading: true)));
      await load();
    }
  }

  Future<void> load() async {
    if (isClosed) return;
    final key = state.key;
    final generation = ++_generation;
    emit((key: key, section: state.section.started()));
    try {
      final data = await _fetch(key);
      if (isClosed || generation != _generation) return;
      emit((key: key, section: state.section.loaded(data)));
    } on ApiAccessClosed {
      if (isClosed || generation != _generation) return;
      emit((key: key, section: Section<T>()));
    } on Object catch (error) {
      if (isClosed || generation != _generation) return;
      emit((
        key: key,
        section: state.section.failed(
          error is FormatException || error is TypeError
              ? SectionFailure.badResponse
              : classifyFailure(error, hasQuota: false),
        ),
      ));
    }
  }
}

class ForecastCubit extends MoneyCubit<int, MoneyForecast> {
  ForecastCubit(MoneyApi api, int horizon) : super(horizon, api.forecast);
}

class MoneyFlowCubit extends MoneyCubit<String, MoneyFlow> {
  MoneyFlowCubit(MoneyApi api) : super('this_month', api.flow);
}
