import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/masked_text.dart';
import '../../../app/router.dart' show morePath, storePath, storesPath;
import '../../../app/stale_data_notice.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/state/section.dart';
import '../../charts/ui/chart_colors.dart';
import '../../charts/ui/chart_details.dart'
    show ChartDetailPage, DetailBack, DetailCard, DetailValueRow;
import '../../expenses/ui/expenses_widgets.dart' show OptionSwitch, sectionBody;
import '../../money/bloc/money_cubit.dart';
import '../../money/domain/money_view.dart' show formatWholeRubles;
import '../../money/ui/money_screen.dart' show MoneyEmpty;
import '../bloc/stores_cubits.dart';
import '../data/stores_models.dart';

const _moreBack = DetailBack(
  label: 'Ещё',
  semanticLabel: 'Назад к разделу «Ещё»',
  fallbackPath: morePath,
);
const _storesBack = DetailBack(
  label: 'Магазины',
  semanticLabel: 'Назад к магазинам',
  fallbackPath: storesPath,
);

/// Подпись «тест»: разбивка по магазинам, отделам и сотрудникам тестовая (настоящие суммы поделены правилами, названия выдуманы).
const String testLabel = 'тест';
const String testNote =
    'Разбивка по магазинам тестовая: суммы настоящие, делит их правило, названия выдуманы.';

const List<(String, String)> storeRanges = [
  ('month', 'Месяц'),
  ('year', 'Год'),
  ('all', 'Всё'),
];

String _rub(BuildContext context, int kopecks) =>
    context.masked(formatWholeRubles(kopecks));

/// Метка «тест» рядом с названием.
class TestBadge extends StatelessWidget {
  const TestBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      key: const Key('test-badge'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: p.cardBorder),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        testLabel,
        mask: false,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: p.textSecondary),
      ),
    );
  }
}

/// Общий фильтр магазина: «Все магазины» или один магазин; лист выбора со строкой о том, где фильтр действует.
class StoreFilterBar extends StatelessWidget {
  const StoreFilterBar({super.key});

  /// Фильтр подключён: справочники и выбор магазина есть над экраном (без них, в тестах других экранов, строки фильтра нет).
  static bool available(BuildContext context) {
    try {
      context.read<DimensionsCubit>();
      context.read<StoreFilterCubit>();
      return true;
    } on Exception {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<DimensionsCubit, Section<Dimensions>>(
        builder: (context, dims) {
          final data = dims.data;
          if (data == null || !data.hasSplit) return const SizedBox.shrink();
          return BlocBuilder<StoreFilterCubit, String?>(
            builder: (context, selected) {
              final store = data.store(selected);
              return Padding(
                padding: const EdgeInsets.only(bottom: cardGap),
                child: OutlinedButton(
                  key: const Key('store-filter'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    alignment: Alignment.centerLeft,
                  ),
                  onPressed: () => _chooseStore(context, data, selected),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          store?.name ?? 'Все магазины',
                          mask: false,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.expand_more, size: 20),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );

  Future<void> _chooseStore(
    BuildContext context,
    Dimensions data,
    String? selected,
  ) async {
    final filter = context.read<StoreFilterCubit>();
    final picked = await showModalBottomSheet<_Pick>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => _StoreSheet(data: data, selected: selected),
    );
    if (picked != null) await filter.select(picked.id);
  }
}

class _Pick {
  const _Pick(this.id);
  final String? id;
}

class _StoreSheet extends StatelessWidget {
  const _StoreSheet({required this.data, required this.selected});

  final Dimensions data;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget option(
      String key,
      String? id,
      String label, {
      bool test = false,
      String? note,
    }) => ListTile(
      key: Key(key),
      title: Text(label, mask: false),
      subtitle: note == null ? null : Text(note, mask: false),
      trailing: id == selected
          ? const Icon(Icons.check)
          : (test ? const TestBadge() : null),
      onTap: () => Navigator.of(context).pop(_Pick(id)),
    );
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            screenPadding,
            16,
            screenPadding,
            16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Магазин', mask: false, style: theme.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                'Фильтр действует на «Расходы» и «Магазины». Остальные экраны показывают все магазины.',
                mask: false,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.palette.textSecondary,
                ),
              ),
              const SizedBox(height: 8),
              option('store-option-all', null, 'Все магазины'),
              for (final s in data.stores)
                option(
                  'store-option-${s.code}',
                  s.id,
                  s.name,
                  test: true,
                  note: s.isClosed
                      ? 'закрыт ${formatLongDateBreakable(s.closedOn!)}'
                      : null,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _closedNote(StoreInfo s) =>
    s.isClosed ? 'Закрыт ${formatLongDateBreakable(s.closedOn!)}' : 'Работает';

/// «Магазины»: выручка по месяцам по магазинам столбцами и список магазинов с выручкой, расходами и прибылью за период.
class StoresScreen extends StatelessWidget {
  const StoresScreen({super.key});

  @override
  Widget build(BuildContext context) => BlocListener<StoreFilterCubit, String?>(
    listener: (context, _) => context.read<StoresOverviewCubit>().load(),
    child:
        BlocBuilder<
          StoresOverviewCubit,
          MoneySelection<String, StoresOverview>
        >(
          builder: (context, state) {
            final c = context.read<StoresOverviewCubit>();
            return ChartDetailPage(
              title: 'Магазины',
              back: _moreBack,
              onRefresh: c.load,
              children: [
                const StoreFilterBar(),
                OptionSwitch<String>(
                  options: storeRanges,
                  selected: state.key,
                  onSelect: c.select,
                  label: 'Период магазинов',
                  keyOf: (key) => 'stores-range-$key',
                ),
                const SizedBox(height: cardGap),
                sectionBody(
                  state.section,
                  onRetry: c.load,
                  builder: (data) => data.asOf == null || !data.hasSplit
                      ? MoneyEmpty(data.message)
                      : _StoresBody(data: data),
                ),
              ],
            );
          },
        ),
  );
}

class _StoresBody extends StatelessWidget {
  const _StoresBody({required this.data});

  final StoresOverview data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: context.palette.textSecondary,
    );
    final dims = context.read<DimensionsCubit>().state.data;
    final order = [for (final s in dims?.stores ?? const <StoreInfo>[]) s.id];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        DetailCard(
          title: 'Выручка по месяцам',
          children: [
            Text(data.label, style: muted),
            const SizedBox(height: 8),
            StoreRevenueBars(
              key: const Key('stores-bars'),
              months: data.months,
              order: order,
            ),
            const SizedBox(height: 8),
            _Legend(
              stores: dims?.stores ?? const [],
              order: order,
              months: data.months,
            ),
            const SizedBox(height: 4),
            Text(testNote, style: muted),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: data.filtered ? 'Магазин' : 'Магазины за период',
          children: [
            if (data.stores.isEmpty)
              const Text('В этом периоде магазины не работали.'),
            for (final s in data.stores)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: DetailValueRow(
                  key: Key('store-${s.info.code}'),
                  label: context.masked(s.info.name),
                  value: _rub(context, s.revenue),
                  notes: [
                    '${_closedNote(s.info)}, сотрудников: ${s.employees}',
                    'Расходы ${_rub(context, s.expenses)}',
                    'Прибыль ${_rub(context, s.profit)}',
                    testLabel,
                  ],
                  onOpen: () => context.push('$storePath?id=${s.info.id}'),
                ),
              ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: data.filtered ? 'Итог по магазину' : 'Итог по компании',
          children: [
            DetailValueRow(
              label: 'Выручка',
              value: _rub(context, data.totalRevenue),
            ),
            if (!data.filtered)
              DetailValueRow(
                label: 'Склад и офис',
                value: _rub(context, data.shared),
                notes: const [
                  'Расходы, которые не относятся к одному магазину',
                ],
              ),
            DetailValueRow(
              label: 'Расходы',
              value: _rub(context, data.totalExpenses),
            ),
            DetailValueRow(
              label: 'Прибыль',
              value: _rub(context, data.totalProfit),
            ),
          ],
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({
    required this.stores,
    required this.order,
    required this.months,
  });

  final List<StoreInfo> stores;
  final List<String> order;
  final List<StoreMonth> months;

  @override
  Widget build(BuildContext context) {
    final used = {
      for (final m in months)
        for (final p in m.parts) p.storeId,
    };
    final colors = context.chartColors.categories;
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        for (final s in stores)
          if (used.contains(s.id))
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 12,
                  height: 12,
                  color: colors[order.indexOf(s.id) % colors.length],
                ),
                const SizedBox(width: 6),
                Text(s.code, mask: false),
              ],
            ),
      ],
    );
  }
}

/// Выручка по месяцам по магазинам столбцами стопкой. Рисует только то, что пришло с сервера; цвет магазина — по его месту в справочнике.
class StoreRevenueBars extends StatelessWidget {
  const StoreRevenueBars({
    super.key,
    required this.months,
    required this.order,
  });

  final List<StoreMonth> months;
  final List<String> order;

  @override
  Widget build(BuildContext context) {
    if (months.isEmpty) return const Text('Выручки в этом периоде нет.');
    final palette = context.chartColors;
    return ExcludeSemantics(
      child: SizedBox(
        height: 170,
        width: double.infinity,
        child: CustomPaint(
          painter: _BarsPainter(
            months: months,
            order: order,
            colors: palette.categories,
            axis: palette.axisText,
            gap: palette.segmentGap,
            cardColor: palette.marker,
          ),
        ),
      ),
    );
  }
}

const List<String> _monthsShort = [
  'янв',
  'фев',
  'мар',
  'апр',
  'мая',
  'июн',
  'июл',
  'авг',
  'сен',
  'окт',
  'ноя',
  'дек',
];

/// Сегменты столбца снизу вверх: в порядке магазинов справочника, чтобы место и цвет магазина не менялись от месяца к месяцу.
List<MonthPart> orderedParts(List<MonthPart> parts, List<String> order) => [
  ...parts,
]..sort((a, b) => order.indexOf(a.storeId).compareTo(order.indexOf(b.storeId)));

/// Подпись месяца под столбцом: «янв 25».
String monthTick(String month) {
  final parts = month.split('-');
  if (parts.length != 2) return month;
  final m = int.tryParse(parts[1]) ?? 1;
  return '${_monthsShort[(m - 1).clamp(0, 11)]} ${parts[0].substring(2)}';
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.months,
    required this.order,
    required this.colors,
    required this.axis,
    required this.gap,
    required this.cardColor,
  });

  final List<StoreMonth> months;
  final List<String> order;
  final List<Color> colors;
  final Color axis;
  final double gap;
  final Color cardColor;

  @override
  void paint(Canvas canvas, Size size) {
    const labelH = 18.0;
    final plotH = size.height - labelH;
    var maxTotal = 1;
    for (final m in months) {
      final t = m.parts.fold<int>(
        0,
        (s, p) => s + (p.revenue > 0 ? p.revenue : 0),
      );
      if (t > maxTotal) maxTotal = t;
    }
    final slot = size.width / months.length;
    final barW = (slot * 0.7).clamp(2.0, 28.0);
    for (var i = 0; i < months.length; i++) {
      final x = i * slot + (slot - barW) / 2;
      var y = plotH;
      final parts = orderedParts(months[i].parts, order);
      for (final p in parts) {
        if (p.revenue <= 0) continue;
        final h = plotH * p.revenue / maxTotal;
        final color =
            colors[(order.indexOf(p.storeId).clamp(0, 1 << 20)) %
                colors.length];
        canvas.drawRect(
          Rect.fromLTWH(x, y - h, barW, h),
          Paint()..color = color,
        );
        if (gap > 0) {
          canvas.drawRect(
            Rect.fromLTWH(x, y - h, barW, gap),
            Paint()..color = cardColor,
          );
        }
        y -= h;
      }
    }
    final ticks = <int>{0, months.length ~/ 2, months.length - 1};
    for (final i in ticks) {
      final tp = TextPainter(
        text: TextSpan(
          text: monthTick(months[i].month),
          style: TextStyle(fontSize: 11, color: axis),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (i * slot + slot / 2 - tp.width / 2).clamp(
        0.0,
        size.width - tp.width,
      );
      tp.paint(canvas, Offset(dx, plotH + 3));
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.months != months ||
      old.order != order ||
      old.colors != colors ||
      old.axis != axis;
}

/// «Магазин»: выручка, расходы, прибыль, сотрудники, расходы по статьям и сравнение со средним по магазинам.
class StoreScreen extends StatelessWidget {
  const StoreScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<StoreCardCubit, MoneySelection<String, StoreCard>>(
        builder: (context, state) {
          final c = context.read<StoreCardCubit>();
          return ChartDetailPage(
            title: state.section.data?.store?.name ?? 'Магазин',
            back: _storesBack,
            onRefresh: c.load,
            children: [
              OptionSwitch<String>(
                options: storeRanges,
                selected: state.key,
                onSelect: c.select,
                label: 'Период магазина',
                keyOf: (key) => 'store-range-$key',
              ),
              const SizedBox(height: cardGap),
              sectionBody(
                state.section,
                onRetry: c.load,
                builder: (data) => data.asOf == null || data.store == null
                    ? MoneyEmpty(data.message)
                    : _StoreBody(data: data),
              ),
            ],
          );
        },
      );
}

class _StoreBody extends StatelessWidget {
  const _StoreBody({required this.data});

  final StoreCard data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: context.palette.textSecondary,
    );
    final s = data.store!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        DetailCard(
          title: data.label,
          children: [
            Row(
              children: [
                Flexible(child: Text(s.address, style: muted)),
                const SizedBox(width: 8),
                const TestBadge(),
              ],
            ),
            Text('${_closedNote(s)}, ${s.areaM2} м²', style: muted),
            const SizedBox(height: 8),
            DetailValueRow(
              label: 'Выручка',
              value: _rub(context, data.revenue),
            ),
            DetailValueRow(
              label: 'Расходы',
              value: _rub(context, data.expenses),
            ),
            DetailValueRow(label: 'Прибыль', value: _rub(context, data.profit)),
            DetailValueRow(label: 'Сотрудников', value: '${data.employees}'),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Расходы по статьям',
          children: [
            if (data.categories.isEmpty)
              const Text('Расходов в этом периоде нет.'),
            for (final l in data.categories)
              DetailValueRow(
                label: context.masked(l.category),
                value: _rub(context, l.amount),
                notes: [
                  '${(l.shareBps / 100).toStringAsFixed(1).replaceAll('.', ',')}% расходов магазина',
                ],
              ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Сравнение',
          children: [
            DetailValueRow(
              key: const Key('store-per-m2'),
              label: 'Выручка на м²',
              value: _rub(context, data.perM2),
              notes: [
                if (data.storesInAverage > 0)
                  'В среднем по магазинам ${_rub(context, data.avgPerM2)}',
              ],
            ),
            DetailValueRow(
              key: const Key('store-per-employee'),
              label: 'Выручка на сотрудника',
              value: data.employees > 0
                  ? _rub(context, data.perEmployee)
                  : 'Нет данных',
              notes: [
                if (data.employees > 0 && data.avgPerEmployee > 0)
                  'В среднем по магазинам ${_rub(context, data.avgPerEmployee)}',
              ],
            ),
            const SizedBox(height: 4),
            Text(testNote, style: muted),
          ],
        ),
      ],
    );
  }
}

const List<(String, String)> employeeSorts = [
  ('name', 'Имя'),
  ('payroll', 'ФОТ'),
  ('position', 'Должность'),
];

/// «Сотрудники»: поиск, отдел, сортировка, ФОТ за месяц и группы по отделам. Видно только владельцу; ФИО выдуманные.
class EmployeesScreen extends StatefulWidget {
  const EmployeesScreen({super.key});

  @override
  State<EmployeesScreen> createState() => _EmployeesScreenState();
}

class _EmployeesScreenState extends State<EmployeesScreen> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<EmployeesCubit, EmployeesState>(
        builder: (context, state) {
          final c = context.read<EmployeesCubit>();
          final muted = Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: context.palette.textSecondary);
          return ChartDetailPage(
            title: 'Сотрудники',
            back: _moreBack,
            onRefresh: c.load,
            children: [
              Text(
                'Видно только владельцу',
                key: const Key('employees-owner-only'),
                mask: false,
                style: muted,
              ),
              const SizedBox(height: 8),
              // поле на карточке (как поле чата): подсказка на фоне экрана не дотягивала бы до 4,5:1
              Container(
                decoration: BoxDecoration(
                  color: context.palette.card,
                  borderRadius: BorderRadius.circular(controlRadius),
                ),
                child: TextField(
                  key: const Key('employees-search'),
                  controller: _controller,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    hintText: 'Найти сотрудника или должность',
                    prefixIcon: Icon(Icons.search),
                    filled: false,
                  ),
                  onChanged: c.setQuery,
                ),
              ),
              const SizedBox(height: cardGap),
              OptionSwitch<String>(
                options: employeeSorts,
                selected: state.sort,
                onSelect: c.setSort,
                label: 'Сортировка сотрудников',
                keyOf: (key) => 'employees-sort-$key',
              ),
              const SizedBox(height: cardGap),
              sectionBody(
                state.section,
                onRetry: c.load,
                builder: (data) => data.asOf == null || !data.hasSplit
                    ? MoneyEmpty(data.message)
                    : _EmployeesBody(
                        data: data,
                        selectedDepartment: state.departmentId,
                      ),
              ),
            ],
          );
        },
      );
}

class _EmployeesBody extends StatelessWidget {
  const _EmployeesBody({required this.data, required this.selectedDepartment});

  final EmployeesReport data;
  final String? selectedDepartment;

  @override
  Widget build(BuildContext context) {
    final c = context.read<EmployeesCubit>();
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: context.palette.textSecondary,
    );
    final byDept = <String, List<EmployeeInfo>>{};
    for (final e in data.employees) {
      byDept.putIfAbsent(e.departmentId, () => []).add(e);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        DetailCard(
          title: 'ФОТ за ${data.label.toLowerCase()}',
          children: [
            DetailValueRow(
              key: const Key('employees-payroll'),
              label: 'Сотрудников: ${data.employees.length}',
              value: _rub(context, data.payroll),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  key: const Key('employees-dept-all'),
                  label: const Text('Все отделы', mask: false),
                  selected: selectedDepartment == null,
                  onSelected: (_) => c.setDepartment(null),
                ),
                for (final g in data.departments)
                  ChoiceChip(
                    key: Key('employees-dept-${g.departmentId}'),
                    label: Text(g.name, mask: false),
                    selected: selectedDepartment == g.departmentId,
                    onSelected: (_) => c.setDepartment(g.departmentId),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(testNote, style: muted),
          ],
        ),
        for (final g in data.departments) ...[
          const SizedBox(height: cardGap),
          DetailCard(
            title: '${g.name}: ${g.count} чел.',
            children: [
              DetailValueRow(
                label: 'ФОТ отдела',
                value: _rub(context, g.payroll),
              ),
              for (final e in byDept[g.departmentId] ?? const <EmployeeInfo>[])
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: DetailValueRow(
                    key: Key('employee-${e.id}'),
                    label: context.masked(e.name),
                    value: _rub(context, e.payroll),
                    notes: [
                      e.position,
                      if (e.firedOn != null)
                        'Уволен ${formatLongDateBreakable(e.firedOn!)}',
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
