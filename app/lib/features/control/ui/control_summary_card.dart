import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import '../../../app/theme.dart';
import '../../../core/state/section.dart';
import '../bloc/control_cubit.dart';
import 'control_messages.dart';

/// Карточка на «Обзоре»: «N важных замечаний к учёту», ведёт в «Контроль учёта». Рисуется, только когда есть открытые важные находки;
/// пока грузится, не удалась или важных нет, на месте ничего. Грузится отдельным запросом, вне секций, которые ждёт приветствие.
class ControlSummaryCard extends StatelessWidget {
  const ControlSummaryCard({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ControlSummaryCubit, Section<int>>(
        builder: (context, state) {
          final n = state.data;
          if (n == null || n <= 0) return const SizedBox.shrink();
          final p = context.palette;
          final theme = Theme.of(context);
          final text = summaryCardText(n);
          return Padding(
            padding: const EdgeInsets.only(bottom: cardGap),
            child: Semantics(
              container: true,
              button: true,
              label: context.masked('$controlTitle. $text'),
              excludeSemantics: true,
              onTap: onOpen,
              child: Material(
                color: p.alertBackground,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(cardRadius),
                  side: BorderSide(color: p.alertBorder),
                ),
                child: InkWell(
                  key: const Key('control-summary-card'),
                  borderRadius: BorderRadius.circular(cardRadius),
                  onTap: onOpen,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Icon(Icons.fact_check_outlined, color: p.alertText),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  controlTitle,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: p.alertText,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  text,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: p.alertText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right, color: p.alertText),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
