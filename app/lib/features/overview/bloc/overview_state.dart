import 'package:equatable/equatable.dart';

import '../../../core/state/section.dart';
import '../data/highlights_models.dart';
import '../data/overview_models.dart';

export '../../../core/state/section.dart';

/// Состояние «Обзора»: три независимые секции (карточка, баланс, плитки карточки компании), у каждой свои данные, ошибка и признак
/// загрузки. Секция плиток по умолчанию пустая (не грузится): так состояния без неё (в тестах) остаются прежними.
class OverviewState extends Equatable {
  const OverviewState({
    required this.insight,
    required this.balance,
    this.highlights = const Section<Highlights>(),
  });

  const OverviewState.initial()
    : insight = const Section.loading(),
      balance = const Section.loading(),
      highlights = const Section.loading();

  final Section<InsightCard> insight;
  final Section<BalanceSummary> balance;
  final Section<Highlights> highlights;

  /// Первая загрузка ещё не кончилась хотя бы в одной из трёх секций. По этому признаку приветствие решает, готов ли «Обзор»
  /// (`WelcomeGate`): «кончилась» значит данные, ошибка или закрытый доступ.
  bool get isLoading =>
      insight.loading || balance.loading || highlights.loading;

  OverviewState copyWith({
    Section<InsightCard>? insight,
    Section<BalanceSummary>? balance,
    Section<Highlights>? highlights,
  }) => OverviewState(
    insight: insight ?? this.insight,
    balance: balance ?? this.balance,
    highlights: highlights ?? this.highlights,
  );

  @override
  List<Object?> get props => [insight, balance, highlights];
}
