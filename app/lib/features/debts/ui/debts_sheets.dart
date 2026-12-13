import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/masked_text.dart';
import '../../../app/theme.dart';
import '../../../core/storage/settings_store.dart';
import '../../settings/bloc/settings_cubit.dart';
import '../../settings/ui/settings_screen.dart' show showChoiceSheet;
import '../data/debts_models.dart';
import 'debts_messages.dart';

DebtSort debtSortOf(ListSortChoice c) => switch (c) {
  ListSortChoice.amount => DebtSort.amount,
  ListSortChoice.date => DebtSort.age,
  ListSortChoice.name => DebtSort.name,
};

ListSortChoice listSortOf(DebtSort s) => switch (s) {
  DebtSort.amount => ListSortChoice.amount,
  DebtSort.age => ListSortChoice.date,
  DebtSort.name => ListSortChoice.name,
};

DebtFilter debtFilterOf(DebtsFilterChoice c) => switch (c) {
  DebtsFilterChoice.all => DebtFilter.all,
  DebtsFilterChoice.overdue => DebtFilter.overdue,
  DebtsFilterChoice.over30 => DebtFilter.over30,
  DebtsFilterChoice.large => DebtFilter.large,
};

DebtsFilterChoice filterChoiceOf(DebtFilter f) => switch (f) {
  DebtFilter.all => DebtsFilterChoice.all,
  DebtFilter.overdue => DebtsFilterChoice.overdue,
  DebtFilter.over30 => DebtsFilterChoice.over30,
  DebtFilter.large => DebtsFilterChoice.large,
};

/// Лист «Сортировка и фильтры»: сортировка, фильтр и два переключателя. Каждое изменение сразу применяется и запоминается (настройки
/// устройства), поэтому после закрытия экран уже показывает результат. Переключатель авансов только у стороны «Я должен».
Future<void> showDebtsFiltersSheet(
  BuildContext context, {
  required DebtSide side,
  required bool hasAdvances,
}) {
  final settings = context.read<SettingsCubit>();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => BlocProvider<SettingsCubit>.value(
      value: settings,
      child: _FiltersSheet(side: side, hasAdvances: hasAdvances),
    ),
  );
}

class _FiltersSheet extends StatelessWidget {
  const _FiltersSheet({required this.side, required this.hasAdvances});

  /// Переключатель авансов показывается, только если у стороны есть переплаты или он уже включён (иначе его нечем было бы выключить:
  /// при включённом скрытии сервер переплат не отдаёт).
  final bool hasAdvances;

  final DebtSide side;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BlocBuilder<SettingsCubit, AppSettings>(
      builder: (context, s) {
        final cubit = context.read<SettingsCubit>();
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              screenPadding,
              16,
              screenPadding,
              16,
            ),
            child: Column(
              key: const Key('debts-filters-sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CappedScale(
                  child: Semantics(
                    container: true,
                    header: true,
                    child: Text(
                      debtsFiltersButton,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _Group(
                  title: sheetSortTitle,
                  children: [
                    for (final v in DebtSort.values)
                      _OptionRow(
                        key: Key('sort-${v.code}'),
                        label: sortLabel(v),
                        selected: listSortOf(v) == s.listSort,
                        onTap: () => cubit.setListSort(listSortOf(v)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _Group(
                  title: sheetShowTitle,
                  children: [
                    for (final v in DebtFilter.values)
                      _OptionRow(
                        key: Key('filter-${v.code}'),
                        label: filterLabel(v),
                        mask: false,
                        selected: filterChoiceOf(v) == s.debtsFilter,
                        onTap: () =>
                            cubit.setDebtsView(filter: filterChoiceOf(v)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _SwitchRow(
                  key: const Key('hide-small'),
                  label: sheetHideSmall,
                  value: s.debtsHideSmall,
                  onChanged: (v) => cubit.setDebtsView(hideSmall: v),
                ),
                if (side == DebtSide.suppliers &&
                    (hasAdvances || s.debtsHideAdvances))
                  _SwitchRow(
                    key: const Key('hide-advances'),
                    label: sheetHideAdvances,
                    value: s.debtsHideAdvances,
                    onChanged: (v) => cubit.setDebtsView(hideAdvances: v),
                  ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('debts-filters-done'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const ButtonLabel(sheetDone),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CappedScale(
          child: Semantics(
            container: true,
            header: true,
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        ...children,
      ],
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.mask = true,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool mask;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(
            children: [
              Expanded(child: Text(label, mask: mask)),
              if (selected)
                Icon(
                  Icons.check_rounded,
                  size: scaledIconSize(context, 24),
                  color: context.palette.accent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      toggled: value,
      label: label,
      excludeSemantics: true,
      onTap: () => onChanged(!value),
      child: InkWell(
        onTap: () => onChanged(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(
            children: [
              Expanded(child: Text(label, mask: false)),
              const SizedBox(width: 12),
              ExcludeSemantics(
                child: Switch(value: value, onChanged: onChanged),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Лист выбора срока оплаты контрагента из готовых значений. Возвращает дни, `-1` — «как у всех» (сброс), `null` — закрыт без выбора.
Future<int?> showTermSheet(
  BuildContext context, {
  required int? current,
  required String title,
  required String resetLabel,
}) async {
  final picked = await showChoiceSheet<int>(
    context,
    title: title,
    options: [-1, ...termPresets],
    current: current ?? -1,
    labelOf: (v) => v == -1 ? resetLabel : daysText(v),
    keyPrefix: 'term',
  );
  return picked;
}
