import '../../../app/router.dart'
    show
        homeBalancePath,
        homeExpensesPath,
        homePaymentsPath,
        homeProfitPath,
        homeReceivablesPath;
import '../data/overview_models.dart';

/// Куда ведёт карточка «Обзора» по правилу её флага; `null` — карточка без нажатия.
///
/// Нажимаются только карточки с находкой по правилу, для которого есть подробности: просроченная дебиторка, кассовый разрыв,
/// запас хода, снижение прибыли и изменение расходов по статье. Без перехода остаются сезонное предупреждение (прогноз), незнакомое
/// и пустое правило, а также спокойная и пустая карточки: что бы ни прислал сервер в `rule`, там, где находки нет, вести некуда.
String? insightDetailPath(InsightCard card) {
  if (card.showsAsEmpty || card.variant == InsightVariant.calm) return null;
  return switch (card.rule) {
    InsightRule.receivableOverdue => homeReceivablesPath,
    InsightRule.cashGap30d => homePaymentsPath,
    InsightRule.runway => homeBalancePath,
    InsightRule.profitDecline => homeProfitPath,
    InsightRule.categoryChange => homeExpensesPath,
    InsightRule.seasonalOutlook || InsightRule.unknown => null,
  };
}
