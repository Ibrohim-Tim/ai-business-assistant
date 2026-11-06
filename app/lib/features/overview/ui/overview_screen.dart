import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/format/calendar_date.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../../auth/bloc/auth_state.dart';
import '../bloc/overview_cubit.dart';
import '../bloc/overview_state.dart';
import '../data/overview_models.dart';
import 'balance_view.dart';
import 'insight_view.dart';
import 'overview_messages.dart';

/// Главный экран «Обзор»: карточка и баланс, каждая секция сама по себе (загрузка, пусто, успех, ошибка).
///
/// Cubit создаёт маршрут `/home` и закрывает вместе с ним, поэтому при блокировке данные уничтожаются, а после
/// разблокировки загружаются заново. В шапке имя клиента и «Выйти».
class OverviewScreen extends StatefulWidget {
  const OverviewScreen({super.key});

  @override
  State<OverviewScreen> createState() => _OverviewScreenState();
}

class _OverviewScreenState extends State<OverviewScreen> {
  bool _loggingOut = false;

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    await context.read<AuthCubit>().logout();
    if (mounted) setState(() => _loggingOut = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => context.read<OverviewCubit>().refresh(),
          child: BlocBuilder<OverviewCubit, OverviewState>(
            builder: (context, state) => _Body(
              state: state,
              header: _Header(loggingOut: _loggingOut, onLogout: _logout),
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.loggingOut, required this.onLogout});

  final bool loggingOut;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: BlocBuilder<AuthCubit, AuthState>(
        builder: (context, state) {
          final profile = state is AuthAuthenticated ? state.profile : null;
          // Wrap, а не Row: длинное название занимает всю ширину, а «Выйти» уходит на следующую строку, вместо
          // того чтобы сжимать название до узкой колонки.
          return Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(profile?.name ?? '', style: theme.textTheme.titleLarge),
                  if (profile != null && profile.industry.isNotEmpty)
                    Text(profile.industry, style: theme.textTheme.bodyMedium),
                ],
              ),
              FilledButton(
                onPressed: loggingOut ? null : onLogout,
                child: const Text('Выйти'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.state, required this.header});

  final OverviewState state;

  /// Шапка лежит внутри прокрутки: при крупном шрифте и длинном названии компании она не вытесняет содержимое
  /// и не вылезает за экран.
  final Widget header;

  @override
  Widget build(BuildContext context) {
    final insightDate = state.insight.data?.asOf;
    final balanceDate = state.balance.data?.asOf;
    // Одна строка свежести, только если даты обеих секций есть и равны; иначе у каждой секции своя.
    final sharedDate = insightDate != null && insightDate == balanceDate
        ? insightDate
        : null;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        header,
        if (sharedDate != null) _Freshness(sharedDate),
        const SizedBox(height: 8),
        _InsightSection(section: state.insight, showDate: sharedDate == null),
        const SizedBox(height: 16),
        _BalanceSection(section: state.balance, showDate: sharedDate == null),
      ],
    );
  }
}

class _Freshness extends StatelessWidget {
  const _Freshness(this.date);

  final CalendarDate date;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text(
      freshnessText(formatLongDate(date)),
      key: const Key('freshness'),
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}

class _InsightSection extends StatelessWidget {
  const _InsightSection({required this.section, required this.showDate});

  final Section<InsightCard> section;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final card = section.data;
    if (card != null) {
      return _Loaded(
        date: showDate ? card.asOf : null,
        failure: section.failure,
        // Пусто, если сервер так сказал (no_data) или даты данных нет вовсе (as_of null при любом status),
        // кроме тревоги сервера и непустого или нечитаемого others: их текст не прячется (см. [InsightCard.showsAsEmpty]).
        child: card.showsAsEmpty
            ? const _EmptyBox(title: insightTitle)
            : InsightCardView(card: card),
      );
    }
    return _NoData(
      section: section,
      title: insightTitle,
      skeletonKey: const Key('insight-skeleton'),
      skeletonHeight: 120,
    );
  }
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
              )
            : const _EmptyBox(title: balanceTitle),
      );
    }
    return _NoData(
      section: section,
      title: balanceTitle,
      skeletonKey: const Key('balance-skeleton'),
      skeletonHeight: 104,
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
            child: Text(
              freshnessText(formatLongDate(date!)),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (failure != null) _Problem(failure: failure, stale: true),
      ],
    );
  }
}

/// Секция без данных: загрузка, ошибка или ничего (после `401` экран ничего не рисует).
class _NoData<T> extends StatelessWidget {
  const _NoData({
    required this.section,
    required this.title,
    required this.skeletonKey,
    required this.skeletonHeight,
  });

  final Section<T> section;
  final String title;
  final Key skeletonKey;
  final double skeletonHeight;

  @override
  Widget build(BuildContext context) {
    final failure = section.failure;
    if (failure != null) {
      return _Box(
        title: title,
        child: _Problem(failure: failure, stale: false),
      );
    }
    if (section.loading) {
      return Semantics(
        label: 'Загрузка',
        child: Container(
          key: skeletonKey,
          height: skeletonHeight,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

class _EmptyBox extends StatelessWidget {
  const _EmptyBox({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => _Box(
    title: title,
    child: Text(noDataText, style: Theme.of(context).textTheme.bodyLarge),
  );
}

/// Ошибка секции с кнопкой «Повторить» (кроме исчерпанной квоты). [stale]: данные ещё на экране.
class _Problem extends StatelessWidget {
  const _Problem({required this.failure, required this.stale});

  final SectionFailure failure;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(top: stale ? 8 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.error_outline,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  stale ? staleText(failure) : failureText(failure),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          if (canRetry(failure))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton(
                onPressed: () => context.read<OverviewCubit>().load(),
                child: const Text(retryLabel),
              ),
            ),
        ],
      ),
    );
  }
}
