import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import '../../../app/capped_scale.dart';
import '../../../app/skeleton_layouts.dart';
import '../../../app/pull_to_refresh.dart';
import '../../../app/section_problem.dart';
import '../../../app/stale_data_notice.dart';
import '../../../app/tab_title_bar.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../../../core/time/data_staleness.dart' show staleDataAfterDays;
import '../bloc/deadlines_cubit.dart';
import '../bloc/deadlines_state.dart';
import '../data/deadlines_models.dart';
import 'deadlines_messages.dart';

/// Экран «Сроки»: сроки отчётности и налогов по хронологии, ближайший выделен. Загрузка, пусто и ошибка с «Повторить» —
/// состояния одной секции; последний удачный ответ остаётся на экране, если обновление не удалось. Если дата данных старше
/// [staleDataAfterDays] суток по Москве, над списком плашка «Данные могли устареть» ([StaleDataNotice]).
class DeadlinesScreen extends StatefulWidget {
  const DeadlinesScreen({super.key});

  @override
  State<DeadlinesScreen> createState() => _DeadlinesScreenState();
}

class _DeadlinesScreenState extends State<DeadlinesScreen> {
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
          title: deadlinesTitle,
          controller: _scroll,
          child: PullToRefresh(
            onRefresh: () => context.read<DeadlinesCubit>().refresh(),
            child: BlocBuilder<DeadlinesCubit, DeadlinesState>(
              builder: (context, state) => ListView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(
                  screenPadding,
                  20,
                  screenPadding,
                  24,
                ),
                children: [
                  const _Header(),
                  const SizedBox(height: cardGap),
                  ..._body(context, state),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, DeadlinesState state) {
    final report = state.data;
    final onRetry = context.read<DeadlinesCubit>().load;
    if (report != null) {
      return [
        // Плашка над списком: дата данных старше порога (или её нет/свежая: тогда ничего). Остаётся и когда обновить не удалось.
        StaleDataNotice(asOf: report.asOf, bottomGap: cardGap),
        if (report.isEmpty)
          const _MessageCard(text: noDeadlinesText)
        else
          for (final item in report.items) ...[
            _DeadlineCard(item: item, asOf: report.asOf),
            const SizedBox(height: cardGap),
          ],
        if (state.failure != null)
          SectionProblem(
            failure: state.failure!,
            stale: true,
            onRetry: onRetry,
          ),
      ];
    }
    if (state.failure != null) {
      return [
        _Box(
          child: SectionProblem(
            failure: state.failure!,
            stale: false,
            onRetry: onRetry,
          ),
        ),
      ];
    }
    if (state.loading) {
      return [
        for (var i = 0; i < 2; i++) ...[
          DeadlineCardSkeleton(key: Key('deadline-skeleton-$i')),
          const SizedBox(height: cardGap),
        ],
      ];
    }
    return const [];
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CappedScale(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            header: true,
            child: Text(deadlinesTitle, style: theme.textTheme.headlineLarge),
          ),
          const SizedBox(height: 4),
          Text(deadlinesSubtitle, style: theme.subtitle),
        ],
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: cardDecoration(context),
    child: child,
  );
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) =>
      _Box(child: Text(text, style: Theme.of(context).textTheme.bodyLarge));
}

/// Карточка срока: дата крупно, «через N дней», название и сумма. Ближайший: подложка и рамка акцентом и слово
/// «Ближайший» (цвет не единственный признак). Читается одним предложением.
class _DeadlineCard extends StatelessWidget {
  const _DeadlineCard({required this.item, required this.asOf});

  final DeadlineItem item;
  final CalendarDate? asOf;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = item.daysUntilDue;
    return MergeSemantics(
      child: Container(
        key: Key('deadline-${item.dueDate}-${item.title}'),
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: cardDecoration(
          context,
          color: item.isNearest
              ? context.palette.accentTint
              : context.palette.card,
          borderColor: item.isNearest
              ? context.palette.accent
              : context.palette.cardBorder,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CappedScale(
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    deadlineDateText(item, asOf),
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: 17,
                      height: 22 / 17,
                    ),
                  ),
                  if (item.isNearest) const _NearestBadge(),
                ],
              ),
            ),
            if (days != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  daysUntilText(days),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w400,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                item.title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                item.amountKopecks == null
                    ? unknownAmountText
                    : formatKopecks(item.amountKopecks!),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 14,
                  height: 20 / 14,
                  color: context.palette.noteText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NearestBadge extends StatelessWidget {
  const _NearestBadge();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: context.palette.accentFill,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      nearestLabel,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        fontSize: 12,
        height: 16 / 12,
        fontWeight: FontWeight.w600,
        color: context.palette.onAccent,
      ),
    ),
  );
}
