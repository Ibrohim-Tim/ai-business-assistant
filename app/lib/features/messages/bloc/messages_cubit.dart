import '../../money/bloc/money_cubit.dart';
import '../data/messages_api.dart';
import '../data/messages_models.dart';

/// Ключ загрузки: период (для «Расчёта УСН») и «показать все».
typedef MessagesKey = ({String? period, bool all});

/// Сообщения одного экрана; без `MessagesApi` (сборка без реестра) их нет. Тот же `Cubit` загрузки, что у «Денег» и «Налогов»: стёртая сессия (`403`) молча опустошает секцию.
class MessagesCubit extends MoneyCubit<MessagesKey, ScreenMessages> {
  MessagesCubit(MessagesApi? api, String screen, {String? period})
    : super(
        (period: period, all: false),
        (key) async => api == null
            ? const ScreenMessages(items: [], more: 0)
            : api.screen(screen, period: key.period, all: key.all),
      );

  /// Сменился период расчёта: заново первые три.
  Future<void> selectPeriod(String period) =>
      select((period: period, all: false));

  /// «Свернуть»: снова первые три.
  Future<void> collapse() => select((period: state.key.period, all: false));

  /// «Ещё N»: все сообщения экрана.
  Future<void> showAll() => select((period: state.key.period, all: true));
}
