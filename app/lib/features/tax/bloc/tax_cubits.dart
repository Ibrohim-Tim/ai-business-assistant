import '../../money/bloc/money_cubit.dart';
import '../data/tax_api.dart';
import '../data/tax_models.dart';

/// Три экрана «Налогов» берут тот же `Cubit` загрузки с ключом (период или фильтр), что и «Деньги»: стёртая сессия (`403`) молча
/// опустошает секцию, ошибки без текстов ответа.
class TaxOverviewCubit extends MoneyCubit<String, TaxOverview> {
  TaxOverviewCubit(TaxApi api) : super('overview', (_) => api.overview());
}

class TaxUsnCubit extends MoneyCubit<String, TaxUsn> {
  TaxUsnCubit(TaxApi api, String period) : super(period, api.usn);
}

class TaxCalendarCubit extends MoneyCubit<String, TaxCalendar> {
  TaxCalendarCubit(TaxApi api) : super('all', api.calendar);
}
