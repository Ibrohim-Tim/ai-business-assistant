import 'package:equatable/equatable.dart';

import '../../../core/state/section.dart';
import '../data/overview_models.dart';

export '../../../core/state/section.dart';

class OverviewState extends Equatable {
  const OverviewState({required this.insight, required this.balance});

  const OverviewState.initial()
    : insight = const Section.loading(),
      balance = const Section.loading();

  final Section<InsightCard> insight;
  final Section<BalanceSummary> balance;

  bool get isLoading => insight.loading || balance.loading;

  OverviewState copyWith({
    Section<InsightCard>? insight,
    Section<BalanceSummary>? balance,
  }) => OverviewState(
    insight: insight ?? this.insight,
    balance: balance ?? this.balance,
  );

  @override
  List<Object?> get props => [insight, balance];
}
