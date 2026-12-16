import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/ui/chunked_column.dart';
import '../../../app/masked_text.dart';

import '../../../app/capped_scale.dart';
import '../../../app/more_row.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../../../core/format/plural.dart';
import '../../../core/state/section.dart';
import '../../../app/ui/detail_page.dart' show ChartDetailPage, DetailCard;
import '../bloc/review_cubit.dart';
import '../data/expenses_models.dart';
import 'expenses_messages.dart';
import 'expenses_widgets.dart';
import '../../../app/section_view.dart';

/// Подпись платежей без поставщика (та же, что у сервера): запоминать для них нечего.
const String noSupplierLabel = 'Без поставщика';

/// «Требует проверки»: платежи без категории (новые сверху) и кнопка «Назначить» у каждого. Выбор статьи открывается листом со списком
/// статей клиента и переключателем «Запомнить для этого поставщика».
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  /// Платёж, по которому идёт сохранение: вторая кнопка в это время не работает.
  String? _saving;

  Future<void> _assign(PaymentRow row, List<String> categories) async {
    if (_saving != null) return;
    final choice =
        await showModalBottomSheet<({String category, bool remember})>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => _CategorySheet(
            categories: categories,
            canRemember: row.counterparty != noSupplierLabel,
          ),
        );
    if (choice == null || !mounted) return;
    setState(() => _saving = row.key);
    final result = await context.read<ReviewCubit>().assign(
      row.key,
      choice.category,
      remember: choice.remember,
    );
    if (!mounted) return;
    setState(() => _saving = null);
    if (result == AssignResult.failed) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text(assignFailedText)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ReviewCubit>();
    return BlocBuilder<ReviewCubit, Section<ExpenseReview>>(
      builder: (context, state) => ChartDetailPage(
        longList: true,
        title: reviewTitle,
        back: expensesChildBack(expensesBaseOf(context, isRoot: false)),
        onRefresh: cubit.refresh,
        children: [
          SectionView<ExpenseReview>(
            section: state,
            onRetry: cubit.load,
            builder: (data) => _Body(
              data: data,
              saving: _saving,
              onAssign: (row) => _assign(row, data.categories),
            ),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.data,
    required this.saving,
    required this.onAssign,
  });

  final ExpenseReview data;
  final String? saving;
  final void Function(PaymentRow) onAssign;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    if (data.items.isEmpty) {
      return DetailCard(
        children: [Text(reviewEmptyText, key: const Key('review-empty'))],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CappedScale(
          child: Text(
            reviewIntro,
            style: theme.textTheme.bodyMedium?.copyWith(color: p.textSecondary),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          reviewCountText(data.totalCount, data.totalKopecks),
          key: const Key('review-count'),
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          key: const Key('review-list'),
          children: [
            ChunkedColumn(
              count: data.items.length,
              itemBuilder: (_, i) {
                final row = data.items[i];
                return _PaymentTile(
                  row: row,
                  busy: saving == row.key,
                  onAssign: () => onAssign(row),
                );
              },
            ),
          ],
        ),
        if (data.items.length < data.totalCount)
          MoreRow(
            key: const Key('review-more'),
            text: morePayments(data.totalCount - data.items.length),
            onTap: context.read<ReviewCubit>().loadMore,
          ),
      ],
    );
  }
}

class _PaymentTile extends StatelessWidget {
  const _PaymentTile({
    required this.row,
    required this.busy,
    required this.onAssign,
  });

  final PaymentRow row;
  final bool busy;
  final VoidCallback onAssign;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final amount = formatKopecks(row.amountKopecks);
    final date = formatLongDate(row.date);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            label: context.masked('$date, ${paymentLine(row)}, $amount'),
            excludeSemantics: true,
            child: SplitRow(
              left: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(row.counterparty, style: theme.textTheme.bodyLarge),
                  Text(
                    '$date · ${row.docKind}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ),
              right: Text(
                amount,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              key: Key('assign-${row.key}'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: busy ? null : onAssign,
              child: Text(busy ? savingText : assignAction),
            ),
          ),
        ],
      ),
    );
  }
}

/// Лист выбора статьи: список статей клиента (строки не ниже 48 pt) и переключатель «Запомнить для этого поставщика».
class _CategorySheet extends StatefulWidget {
  const _CategorySheet({required this.categories, required this.canRemember});

  final List<String> categories;
  final bool canRemember;

  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  bool _remember = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                screenPadding,
                0,
                screenPadding,
                8,
              ),
              child: CappedScale(
                child: Semantics(
                  header: true,
                  child: Text(
                    assignSheetTitle,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ),
            ),
            if (widget.canRemember)
              SwitchListTile(
                key: const Key('remember-switch'),
                title: const Text(rememberLabel),
                value: _remember,
                onChanged: (v) => setState(() => _remember = v),
              ),
            Flexible(
              child: widget.categories.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(screenPadding),
                      child: Text(noCategoriesText),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final c in widget.categories)
                          ListTile(
                            key: Key('choose-$c'),
                            minTileHeight: 48,
                            title: Text(c),
                            onTap: () =>
                                Navigator.of(context)
                                    .pop((category: c, remember: _remember)),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
