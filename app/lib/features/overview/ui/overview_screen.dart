import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import 'package:go_router/go_router.dart';

import '../../../app/capped_scale.dart';
import '../../../app/skeleton_layouts.dart';
import '../../../app/tab_title_bar.dart';
import '../../../app/pull_to_refresh.dart';
import '../../../app/brand/hero_stage.dart';
import '../../../app/router.dart'
    show
        debtsUri,
        homeBalancePath,
        homeExpensesPath,
        homePaymentsPath,
        homeProfitPath,
        homeReceivablesPath,
        deadlinesPath;
import '../../../app/section_problem.dart';
import '../../../app/shell.dart' show NavBarScope, navBarHeight;
import '../../../app/stale_data_notice.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/time/app_clock.dart';
import '../../../core/time/data_staleness.dart';
import '../bloc/overview_cubit.dart';
import '../bloc/overview_state.dart';
import '../data/overview_models.dart';
import 'balance_view.dart';
import '../data/highlights_models.dart';
import '../../stores/bloc/stores_cubits.dart';
import '../../stores/ui/store_filter.dart';
import 'withdrawals_line.dart';
import 'hero_card.dart';
import 'insight_target.dart';
import 'insight_view.dart';
import 'overview_messages.dart';

/// Главный экран «Обзор»: карточка и баланс, каждая секция сама по себе (загрузка, пусто, успех, ошибка).
///
/// Cubit создаёт маршрут `/home` и закрывает вместе с ним, поэтому при блокировке данные уничтожаются, а после
/// разблокировки загружаются заново. Имя клиента, сфера и «Выйти» на вкладке «Ещё».
class OverviewScreen extends StatefulWidget {
  const OverviewScreen({
    super.key,
    this.companyName,
    this.stage,
    this.controlCard,
  });

  /// Карточка «Контроль учёта» (число важных замечаний): грузится отдельным запросом вне секций, которые ждёт приветствие; `null` — карточки нет.
  final Widget? controlCard;

  /// Название компании для шапки карточки наверху (`ClientProfile.name`); `null` — шапка без названия.
  final String? companyName;

  /// Сцена схлопывания приветствия в карточку (положение карточки, слот логотипа и заголовка, проявление содержимого).
  final HeroStage? stage;

  @override
  State<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends State<OverviewScreen> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: TabTitleOverlay(
          title: overviewTitle,
          controller: _scroll,
          child: _OnStoreChange(
            child: PullToRefresh(
              onRefresh: () => context.read<OverviewCubit>().refresh(),
              child: BlocBuilder<OverviewCubit, OverviewState>(
                builder: (context, state) => _Body(
                  state: state,
                  header: const _Header(),
                  companyName: widget.companyName,
                  stage: widget.stage,
                  controlCard: widget.controlCard,
                  controller: _scroll,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Смена магазина общего фильтра обновляет плитки: остальные блоки «Обзора» от магазина не зависят.
class _OnStoreChange extends StatelessWidget {
  const _OnStoreChange({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!StoreFilterBar.available(context)) return child;
    return BlocListener<StoreFilterCubit, Set<String>>(
      listener: (context, _) =>
          context.read<OverviewCubit>().refreshHighlights(),
      child: child,
    );
  }
}

/// Заголовок экрана «Обзор» (макет 12); название клиента и сфера лежат на вкладке «Ещё».
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: Semantics(
      container: true,
      header: true,
      child: CappedScale(
        child: Text(
          overviewTitle,
          key: const Key('overview-title'),
          style: Theme.of(context).textTheme.headlineLarge,
        ),
      ),
    ),
  );
}

/// Слот карточки «Контроль учёта» в расписании проявления блоков «Обзора» (после плиток и строки изъятий, перед карточкой дня).
const int controlSlot = 2;

class _Body extends StatelessWidget {
  const _Body({
    required this.state,
    required this.header,
    required this.companyName,
    required this.stage,
    required this.controller,
    this.controlCard,
  });

  final ScrollController controller;

  final Widget? controlCard;

  final OverviewState state;
  final String? companyName;
  final HeroStage? stage;

  /// Заголовок лежит внутри прокрутки: при крупном шрифте он не вытесняет содержимое.
  final Widget header;

  @override
  Widget build(BuildContext context) {
    final insightDate = state.insight.data?.asOf;
    final balanceDate = state.balance.data?.asOf;
    // Одна строка свежести, только если даты обеих секций есть и равны; иначе у каждой секции своя.
    final sharedDate = insightDate != null && insightDate == balanceDate
        ? insightDate
        : null;
    // дата в шапке карточки: она есть, пока в карточке есть плитки
    final highlights = state.highlights.data;
    final heroDate = highlights == null || highlights.tiles.isEmpty
        ? null
        : highlights.asOf;

    final slotShift = controlCard == null ? 0 : 1;
    return ListView(
      controller: controller,
      physics: const AlwaysScrollableScrollPhysics(),
      // Пока поверх «Обзора» подробности (панель вкладок скрыта), окно списка выше на высоту панели: тот же запас снизу держит
      // длину прокрутки прежней, и «назад» возвращает список на то же место.
      padding: EdgeInsets.fromLTRB(
        screenPadding,
        0,
        screenPadding,
        24 + (NavBarScope.visibleOf(context) ? 0 : navBarHeight),
      ),
      children: [
        CascadeItem(index: 0, child: header),
        const SizedBox(height: cardGap),
        OverviewHeroCard(
          key: const Key('hero-card'),
          section: state.highlights,
          companyName: companyName,
          stage: stage,
          onOpen: (target) => _openHighlight(context, target),
        ),
        // место под строку свежести есть всегда (пустое, пока дат нет): иначе, когда даты приходят, всё ниже сдвигается по списку, а
        // элементы без ключей пересоздаются, в том числе плашка магазинов (она моргала)
        CascadeItem(
          index: 1,
          child: sharedDate == null
              ? const SizedBox.shrink()
              : _Freshness(
                  sharedDate,
                  // шапка карточки уже называет эту дату: вторая такая же строка «Данные на …» была бы дублем
                  cardShowsDate: sharedDate == heroDate,
                ),
        ),
        // общий фильтр магазина: плитки поступлений, прибыли и расходов делятся по магазину, остальное по всей компании
        if (StoreFilterBar.available(context))
          const CascadeItem(
            index: 1,
            child: StoreScopeBlock(
              note: 'плитки поступлений, прибыли и расходов по нему, остальное по всей компании.',
            ),
          ),
        if (state.highlights.data?.withdrawals case final line?) ...[
          const SizedBox(height: cardGap),
          CascadeItem(
            index: 1,
            child: WithdrawalsLineCard(
              line: line,
              onOpen: () => _openHighlight(context, HighlightTarget.balance),
            ),
          ),
        ],
        const SizedBox(height: cardGap),
        // карточка «Контроль учёта» сама рисует нижний отступ и только когда есть важные находки; у неё свой слот расписания проявления
        // (индекс 2), блоки ниже сдвигаются на один слот; без карточки расписание прежнее
        if (controlCard != null)
          CascadeItem(index: controlSlot, child: controlCard!),
        CascadeItem(
          index: 2 + slotShift,
          child: _InsightSection(
            section: state.insight,
            showDate: sharedDate == null,
          ),
        ),
        const SizedBox(height: cardGap),
        CascadeItem(
          index: 3 + slotShift,
          child: _BalanceSection(
            section: state.balance,
            showDate: sharedDate == null,
          ),
        ),
      ],
    );
  }
}

/// Куда ведёт плитка с целью [target]: путь подробностей под `/home/…` или вкладка «Сроки»; `null` — перехода нет (незнакомая цель). Плитки без перехода не нажимаются и в карточке (`heroDefaultOpenable`), это второй замок.
String? highlightPath(HighlightTarget target) => switch (target) {
  HighlightTarget.balance => homeBalancePath,
  HighlightTarget.expenses => homeExpensesPath,
  HighlightTarget.receivables => homeReceivablesPath,
  HighlightTarget.payments => homePaymentsPath,
  HighlightTarget.profit => homeProfitPath,
  HighlightTarget.deadlines => deadlinesPath,
  HighlightTarget.payables => debtsUri('/home/debts', 'suppliers'),
  HighlightTarget.unknown => null,
};

/// Нажатие по плитке карточки: переход по [highlightPath].
void _openHighlight(BuildContext context, HighlightTarget target) {
  final path = highlightPath(target);
  if (path != null) context.go(path);
}

/// Дата данных устарела относительно сегодняшнего дня по Москве (часы приложения).
bool _isStale(BuildContext context, CalendarDate date) =>
    isDataStale(date, context.read<AppClock>().moscowToday());

/// Одна строка свежести под заголовком. Если данные устарели, на её месте плашка «Данные на … Они могли устареть»
/// ([StaleDataNotice]): дата в ней та же, второй «Данные на …» рядом нет.
class _Freshness extends StatelessWidget {
  const _Freshness(this.date, {this.cardShowsDate = false});

  final CalendarDate date;

  /// Шапка карточки уже показывает эту дату: обычная строка свежести не нужна (предупреждение об устаревших данных остаётся).
  final bool cardShowsDate;

  @override
  Widget build(BuildContext context) {
    if (_isStale(context, date)) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: StaleDataNotice(asOf: date),
      );
    }
    if (cardShowsDate) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: CappedScale(
        child: Text(
          freshnessText(formatLongDate(date)),
          key: const Key('freshness'),
          style: Theme.of(context).subtitle,
        ),
      ),
    );
  }
}

class _InsightSection extends StatelessWidget {
  const _InsightSection({required this.section, required this.showDate});

  final Section<InsightCard> section;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final card = section.data;
    if (card != null) {
      return _WithHeading(
        child: _Loaded(
          date: showDate ? card.asOf : null,
          failure: section.failure,
          // Пусто, только если сервер так сказал (no_data) и нет ни тревоги, ни остальных флагов; любая другая карточка
          // без даты рисуется как есть (см. [InsightCard.showsAsEmpty]).
          child: card.showsAsEmpty
              ? const _EmptyBox()
              : InsightCardView(
                  card: card,
                  onOpen: _openFor(context, insightDetailPath(card)),
                ),
        ),
      );
    }
    final empty = !section.loading && section.failure == null;
    // После `401` секция ничего не рисует, и заголовок над пустотой не нужен.
    if (empty) return const SizedBox.shrink();
    return _WithHeading(
      child: _NoData(
        section: section,
        skeleton: const InsightCardSkeleton(key: Key('insight-skeleton')),
      ),
    );
  }
}

/// Переход в подробности «Обзора» (`/home/…`): экран открывается поверх «Обзора», «назад» возвращает его с прежней прокруткой.
/// Без пути перехода нет.
VoidCallback? _openFor(BuildContext context, String? path) =>
    path == null ? null : () => context.go(path);

/// Заголовок блока «Главное сегодня» над карточкой (макет), одинаково в любом состоянии секции.
class _WithHeading extends StatelessWidget {
  const _WithHeading({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        container: true,
        header: true,
        child: CappedScale(
          child: Text(
            insightTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ),
      const SizedBox(height: 8),
      child,
    ],
  );
}

class _BalanceSection extends StatelessWidget {
  const _BalanceSection({required this.section, required this.showDate});

  final Section<BalanceSummary> section;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final balance = section.data;
    if (balance != null) {
      return _Loaded(
        date: showDate ? balance.asOf : null,
        failure: section.failure,
        child: balance.hasData
            ? BalanceView(
                balanceKopecks: balance.balanceKopecks!,
                change30dKopecks: balance.change30dKopecks,
                onOpen: _openFor(context, homeBalancePath),
              )
            : const _EmptyBox(title: balanceTitle),
      );
    }
    return _NoData(
      section: section,
      title: balanceTitle,
      skeleton: const BalanceCardSkeleton(key: Key('balance-skeleton')),
    );
  }
}

/// Секция с данными: сами данные, при необходимости подпись «Данные на …» и пометка, что обновить не удалось.
class _Loaded extends StatelessWidget {
  const _Loaded({
    required this.date,
    required this.failure,
    required this.child,
  });

  final CalendarDate? date;
  final SectionFailure? failure;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final failure = this.failure;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        child,
        if (date != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _isStale(context, date!)
                ? StaleDataNotice(asOf: date)
                : Text(
                    freshnessText(formatLongDate(date!)),
                    style: Theme.of(context).subtitle,
                  ),
          ),
        if (failure != null)
          SectionProblem(
            failure: failure,
            stale: true,
            onRetry: () => context.read<OverviewCubit>().load(),
          ),
      ],
    );
  }
}

/// Секция без данных: загрузка, ошибка или ничего (после `401` экран ничего не рисует).
class _NoData<T> extends StatelessWidget {
  const _NoData({required this.section, this.title, required this.skeleton});

  final Section<T> section;

  /// Заголовок внутри карточки ошибки; у блока «Главное сегодня» его нет (заголовок над карточкой).
  final String? title;

  /// Заглушка загрузки по форме карточки секции (с ключом, по которому тесты ждут загрузку).
  final Widget skeleton;

  @override
  Widget build(BuildContext context) {
    final failure = section.failure;
    if (failure != null) {
      return _Box(
        title: title,
        child: SectionProblem(
          failure: failure,
          stale: false,
          onRetry: () => context.read<OverviewCubit>().load(),
        ),
      );
    }
    if (section.loading) {
      return skeleton;
    }
    return const SizedBox.shrink();
  }
}

class _Box extends StatelessWidget {
  const _Box({this.title, required this.child});

  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(
        context,
        color: theme.colorScheme.surface,
        borderColor: theme.colorScheme.outlineVariant,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            CappedScale(
              child: Text(
                title!,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          child,
        ],
      ),
    );
  }
}

class _EmptyBox extends StatelessWidget {
  const _EmptyBox({this.title});

  final String? title;

  @override
  Widget build(BuildContext context) => _Box(
    title: title,
    child: Text(noDataText, style: Theme.of(context).textTheme.bodyLarge),
  );
}
