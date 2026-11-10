import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';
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
              header: const _Header(),
              footer: _LogoutButton(loggingOut: _loggingOut, onLogout: _logout),
            ),
          ),
        ),
      ),
    );
  }
}

/// Название клиента и сфера: не больше двух строк каждое, с многоточием; полный текст остаётся в дереве семантики
/// (`Text` отдаёт его читалке целиком, обрезка только на экране).
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: BlocBuilder<AuthCubit, AuthState>(
        builder: (context, state) {
          final profile = state is AuthAuthenticated ? state.profile : null;
          return CappedScale(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  profile?.name ?? '',
                  key: const Key('company-name'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineLarge,
                ),
                if (profile != null && profile.industry.isNotEmpty)
                  Text(
                    profile.industry,
                    key: const Key('company-industry'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.subtitle,
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// «Выйти» в конце списка, после всех карточек (на этапе B уйдёт в «Ещё»). Не в шапке: на крупном шрифте кнопка с
/// рамкой в шапке съедала место карточки.
class _LogoutButton extends StatelessWidget {
  const _LogoutButton({required this.loggingOut, required this.onLogout});

  final bool loggingOut;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton(
        key: const Key('logout'),
        onPressed: loggingOut ? null : onLogout,
        child: const ButtonLabel('Выйти'),
      ),
    ),
  );
}

class _Body extends StatelessWidget {
  const _Body({
    required this.state,
    required this.header,
    required this.footer,
  });

  final OverviewState state;

  /// Кнопка «Выйти» после всех карточек.
  final Widget footer;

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
      padding: const EdgeInsets.fromLTRB(screenPadding, 0, screenPadding, 24),
      children: [
        header,
        if (sharedDate != null) _Freshness(sharedDate),
        const SizedBox(height: cardGap),
        _InsightSection(section: state.insight, showDate: sharedDate == null),
        const SizedBox(height: cardGap),
        _BalanceSection(section: state.balance, showDate: sharedDate == null),
        footer,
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
    child: CappedScale(
      child: Text(
        freshnessText(formatLongDate(date)),
        key: const Key('freshness'),
        style: Theme.of(context).subtitle,
      ),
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
      return _WithHeading(
        child: _Loaded(
          date: showDate ? card.asOf : null,
          failure: section.failure,
          // Пусто, только если сервер так сказал (no_data) и нет ни тревоги, ни остальных флагов; любая другая карточка
          // без даты рисуется как есть (см. [InsightCard.showsAsEmpty]).
          child: card.showsAsEmpty
              ? const _EmptyBox()
              : InsightCardView(card: card),
        ),
      );
    }
    final empty = !section.loading && section.failure == null;
    // После `401` секция ничего не рисует, и заголовок над пустотой не нужен.
    if (empty) return const SizedBox.shrink();
    return _WithHeading(
      child: _NoData(
        section: section,
        skeletonKey: const Key('insight-skeleton'),
        skeletonHeight: 120,
      ),
    );
  }
}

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
              style: Theme.of(context).subtitle,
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
    this.title,
    required this.skeletonKey,
    required this.skeletonHeight,
  });

  final Section<T> section;

  /// Заголовок внутри карточки ошибки; у блока «Главное сегодня» его нет (заголовок над карточкой).
  final String? title;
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
            borderRadius: BorderRadius.circular(cardRadius),
          ),
        ),
      );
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
                child: const ButtonLabel(retryLabel),
              ),
            ),
        ],
      ),
    );
  }
}
