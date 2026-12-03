import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import '../../../app/skeleton_layouts.dart';
import '../../../core/format/money.dart';
import '../bloc/chart_cubit.dart';
import '../data/charts_models.dart';
import 'chart_cards.dart';
import 'chart_details.dart';
import 'chart_widgets.dart';
import 'charts_messages.dart';

/// Список должников одной корзины «Кто должен» (`/charts/receivables/<корзина>` и `/home/receivables/<корзина>`): итог корзины
/// и должники, сверху самые крупные; имя, сумма, срок оплаты, дни просрочки. Свой [ChartCubit] на открытие экрана (один запрос),
/// его даёт маршрут. Тексты `summary_text` и `speech_text` сервера показываются как есть; своих формулировок, прогнозов и оценок
/// нет. «Назад» ведёт на «Кто должен» (того же происхождения), не на вкладку.
class DebtorsScreen extends StatelessWidget {
  const DebtorsScreen({super.key, required this.bucket});

  final String bucket;

  @override
  Widget build(BuildContext context) => ChartDetailPage(
    title: agingBucketLabel(bucket),
    subtitle: _asOf(context.watch<ChartCubit<DebtorsChart>>().state.data),
    back: DetailBack.receivables(DetailOriginScope.of(context)),
    onRefresh: context.read<ChartCubit<DebtorsChart>>().refresh,
    children: [
      DetailData<ChartCubit<DebtorsChart>, DebtorsChart>(
        builder: (_, chart) => _DebtorsBody(chart: chart),
        skeleton: const DebtorsSkeleton(),
      ),
    ],
  );
}

String? _asOf(DebtorsChart? chart) =>
    chart?.asOf == null ? null : chartsAsOfText(chart!.asOf!);

class _DebtorsBody extends StatelessWidget {
  const _DebtorsBody({required this.chart});

  final DebtorsChart chart;

  @override
  Widget build(BuildContext context) {
    if (chart.isEmpty) {
      return DetailCard(
        children: [
          ChartSemantics(
            speech: chart.speechText,
            child: ChartCaption(chart.summaryText),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          children: [
            ChartSemantics(
              speech: chart.speechText,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ChartBigNumber(formatKopecks(chart.totalKopecks)),
                  const SizedBox(height: 4),
                  ChartCaption(chart.summaryText),
                  const SizedBox(height: 4),
                  // два числа разные: должников (контрагентов) и долгов (строк дебиторки), поэтому оба подписаны
                  ChartCaption(
                    '$debtorsCountLabel: ${chart.debtorsCount}. $debtsCountLabel: ${chart.debtsCount}.',
                    secondary: true,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DetailCard(
          title: debtorsListTitle,
          children: [
            for (var i = 0; i < chart.items.length; i++)
              _DebtorRow(key: Key('detail-row-$i'), debtor: chart.items[i]),
            if (chart.more != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  debtorsMoreText(chart.more!.count, chart.more!.amountKopecks),
                  key: const Key('detail-more'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Строка должника: имя (переносится целиком на любом масштабе, без многоточия; сервер уже режет его до 80 знаков), сумма, срок, просрочка. Для чтения с экрана
/// одна фраза с полным именем.
class _DebtorRow extends StatelessWidget {
  const _DebtorRow({super.key, required this.debtor});

  final Debtor debtor;

  @override
  Widget build(BuildContext context) {
    final overdue = debtorOverdueText(debtor.daysOverdue);
    return DetailValueRow(
      label: context.masked(debtor.name),
      value: context.masked(formatKopecks(debtor.amountKopecks)),
      notes: [debtorDueText(debtor.dueDate), ?overdue],
      semanticLabel: debtorSpeechText(
        debtor.name,
        debtor.amountKopecks,
        debtor.dueDate,
        debtor.daysOverdue,
      ),
    );
  }
}
