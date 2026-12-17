import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';
import '../../../app/more_row.dart';
import '../../../app/router.dart' show taxPath;
import '../../../app/stale_data_notice.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/month_grid.dart';
import '../../../core/format/plural.dart';
import '../../../core/notifications/reminder_scheduler.dart';
import '../../../core/storage/settings_store.dart';
import '../../../core/time/app_clock.dart';
import '../../../app/ui/detail_page.dart'
    show ChartDetailPage, DetailBack, DetailCard;
import '../../../app/ui/option_switch.dart' show OptionSwitch;
import '../../money/bloc/money_cubit.dart';
import '../../money/ui/money_screen.dart' show Disclaimer, MoneyEmpty;
import '../../settings/bloc/reminder_prefs_cubit.dart';
import '../../settings/bloc/reminder_sync.dart';
import '../../settings/bloc/settings_cubit.dart';
import '../../settings/data/reminder_prefs.dart';
import '../../settings/ui/settings_messages.dart'
    show reminderLabel, remindersDeniedText, remindersUnavailableText;
import '../../settings/ui/settings_screen.dart' show chooseReminders;
import '../bloc/tax_cubits.dart';
import '../data/tax_models.dart';
import '../domain/tax_view.dart' show taxCalendarFilters;
import '../domain/calendar_view.dart';
import 'month_swipe.dart';
import '../../../app/section_view.dart';

const _taxBack = DetailBack(
  label: 'Налоги',
  semanticLabel: 'Назад к налогам',
  fallbackPath: taxPath,
);

/// Сколько сроков показывает список «Все ближайшие сроки» до строки «Ещё N».
const int calendarListVisible = 3;

String _dateKey(CalendarDate d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Color _dotColor(BuildContext context, DotKind k) {
  final p = context.palette;
  return switch (k) {
    DotKind.known => p.calmText,
    DotKind.estimate => p.warnText,
    DotKind.unknown => p.textSecondary,
  };
}

String _dotWord(DotKind k) => switch (k) {
  DotKind.known => 'сумма известна',
  DotKind.estimate => 'оценка',
  DotKind.unknown => 'без суммы',
};

/// «Налоговый календарь»: месячная сетка со сроками (точка по виду суммы), карточки сроков выбранной даты с личным напоминанием и список
/// «Все ближайшие сроки». Общий выбор напоминаний «Настроек» остаётся и действует на все сроки без личной настройки.
class TaxCalendarScreen extends StatelessWidget {
  const TaxCalendarScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocConsumer<TaxCalendarCubit, MoneySelection<String, TaxCalendar>>(
        // после каждой загрузки расписание напоминаний пересчитывается: сроки в данных могли измениться
        listenWhen: (a, b) =>
            b.section.data != null && a.section.data != b.section.data,
        listener: (context, _) => context.read<ReminderSync>().sync(),
        builder: (context, state) {
          final c = context.read<TaxCalendarCubit>();
          return ChartDetailPage(
            longList: true,
            title: 'Налоговый календарь',
            back: _taxBack,
            onRefresh: c.load,
            children: [
              // фильтр вне календаря: данные грузятся заново, а выбор остаётся при загрузке
              OptionSwitch<String>(
                options: taxCalendarFilters,
                selected: state.key,
                onSelect: c.select,
                label: 'Что показывать в календаре',
                keyOf: (key) => 'tax-calendar-$key',
              ),
              const SizedBox(height: cardGap),
              SectionView(
                section: state.section,
                onRetry: c.load,
                builder: (data) => data.asOf == null
                    ? MoneyEmpty(data.message)
                    : _CalendarBody(data: data),
              ),
            ],
          );
        },
      );
}

class _CalendarBody extends StatefulWidget {
  const _CalendarBody({required this.data});

  final TaxCalendar data;

  @override
  State<_CalendarBody> createState() => _CalendarBodyState();
}

class _CalendarBodyState extends State<_CalendarBody> {
  late CalendarMonths _months;
  late CalendarDate _today;
  late YearMonth _month;
  CalendarDate? _selected;
  bool _expanded = false;
  bool _ready = false;

  void _init() {
    final data = widget.data;
    _today = context.read<AppClock>().moscowToday();
    final dates = data.items.map((i) => i.dueDate).toList();
    _months = calendarMonthRange(asOf: data.asOf!, dueDates: dates);
    _selected = defaultSelectedDate(today: _today, dueDates: dates);
    _month = initialMonth(months: _months, today: _today, selected: _selected);
    // нет будущих сроков: в месяце «сегодня» выбирается последний прошедший, как после листания
    _selected = selectedForMonth(
      month: _month,
      today: _today,
      dueDates: dates,
      current: _selected,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_ready) {
      _init();
      _ready = true;
    }
  }

  @override
  void didUpdateWidget(_CalendarBody old) {
    super.didUpdateWidget(old);
    if (old.data == widget.data) return;
    // после обновления данных границы листания пересчитываются, выбор остаётся, пока такой срок есть в показанном месяце
    final dates = widget.data.items.map((i) => i.dueDate).toList();
    _months = calendarMonthRange(asOf: widget.data.asOf!, dueDates: dates);
    _month = _months.clamp(_month);
    _selected = selectedForMonth(
      month: _month,
      today: _today,
      dueDates: dates,
      current: _selected,
    );
  }

  void _select(CalendarDate d) => setState(() {
    _selected = d;
    final m = YearMonth.of(d);
    if (_months.contains(m)) _month = m;
  });

  /// Листание (стрелки и свайп, один путь): после смены месяца выбор переносится на ближайший срок показанного месяца (`selectedForMonth`),
  /// сроков нет — выбор снимается. Нажатие на дату или срок ([_select]) выбирает именно её и переключает месяц на её месяц.
  void _shift(int n) => setState(() {
    final next = _month.addMonths(n);
    if (!_months.contains(next)) return;
    _month = next;
    _selected = selectedForMonth(
      month: next,
      today: _today,
      dueDates: widget.data.items.map((i) => i.dueDate),
    );
  });

  @override
  Widget build(BuildContext context) {
    final byDate = itemsByDate(widget.data.items);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: context.palette.textSecondary,
    );
    final sorted = [...widget.data.items]
      ..sort((a, b) {
        final c = _dateKey(a.dueDate).compareTo(_dateKey(b.dueDate));
        return c != 0 ? c : a.title.compareTo(b.title);
      });
    final visible = _expanded || sorted.length <= calendarListVisible
        ? sorted
        : sorted.take(calendarListVisible).toList();
    final canBack = _months.contains(_month.addMonths(-1));
    final canForward = _months.contains(_month.addMonths(1));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: widget.data.asOf, bottomGap: cardGap),
        // месяц, сетка и легенда лежат в карточке: на светлой теме она белая и не сливается с фоном экрана
        DetailCard(
          key: const Key('cal-card'),
          children: [
            _MonthHeader(
              month: _month,
              canBack: canBack,
              canForward: canForward,
              onBack: () => _shift(-1),
              onForward: () => _shift(1),
            ),
            const SizedBox(height: 8),
            MonthSwipe(
              key: const Key('cal-swipe'),
              month: _month,
              canBack: canBack,
              canForward: canForward,
              onShift: _shift,
              child: _Grid(
                month: _month,
                today: _today,
                selected: _selected,
                byDate: byDate,
                onSelect: _select,
              ),
            ),
            const SizedBox(height: 8),
            const _Legend(),
          ],
        ),
        const SizedBox(height: cardGap),
        if (_selected != null) ...[
          Text(
            '${formatDayMonth(_selected!)}, ${weekdayName(_selected!)}',
            key: const Key('cal-selected-title'),
            mask: false,
            style: theme.textTheme.titleSmall?.copyWith(
              color: context.palette.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          if ((byDate[_selected] ?? const []).isEmpty)
            Text(
              'В этот день сроков нет.',
              key: const Key('cal-no-deadlines'),
              mask: false,
              style: muted,
            )
          else
            for (final item in byDate[_selected]!) ...[
              _DeadlineCard(item: item),
              const SizedBox(height: 8),
            ],
          const SizedBox(height: 8),
        ],
        Text(
          'Все ближайшие сроки',
          mask: false,
          style: theme.textTheme.titleSmall?.copyWith(
            color: context.palette.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        DetailCard(
          key: const Key('cal-list'),
          children: [
            if (sorted.isEmpty) const Text('В этом окне сроков нет.'),
            for (final item in visible)
              _ListRow(item: item, onTap: () => _select(item.dueDate)),
            if (sorted.length > calendarListVisible)
              MoreRow(
                key: const Key('cal-more'),
                text: moreDeadlines(sorted.length - calendarListVisible),
                expanded: _expanded,
                onTap: () => setState(() => _expanded = true),
                onCollapse: () => setState(() => _expanded = false),
              ),
          ],
        ),
        const SizedBox(height: cardGap),
        const _RemindersRow(),
        const SizedBox(height: cardGap),
        Text(
          'Известная сумма взята из учёта, оценка — расчёт УСН по данным на сегодня. У отчётов суммы нет.',
          style: muted,
        ),
        const SizedBox(height: 8),
        Disclaimer(widget.data.disclaimer),
      ],
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({
    required this.month,
    required this.canBack,
    required this.canForward,
    required this.onBack,
    required this.onForward,
  });

  final YearMonth month;
  final bool canBack;
  final bool canForward;
  final VoidCallback onBack;
  final VoidCallback onForward;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget arrow(
      String key,
      IconData icon,
      bool on,
      VoidCallback tap,
      String s,
    ) => Semantics(
      button: true,
      enabled: on,
      label: s,
      excludeSemantics: true,
      child: IconButton(
        key: Key(key),
        onPressed: on ? tap : null,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: Icon(
          icon,
          color: on ? p.text : p.textSecondary.withValues(alpha: 0.4),
        ),
      ),
    );
    return Row(
      children: [
        arrow(
          'cal-prev',
          Icons.chevron_left_rounded,
          canBack,
          onBack,
          'Предыдущий месяц',
        ),
        Expanded(
          child: Text(
            monthTitle(month),
            key: const Key('cal-month-title'),
            textAlign: TextAlign.center,
            mask: false,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        arrow(
          'cal-next',
          Icons.chevron_right_rounded,
          canForward,
          onForward,
          'Следующий месяц',
        ),
      ],
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({
    required this.month,
    required this.today,
    required this.selected,
    required this.byDate,
    required this.onSelect,
  });

  final YearMonth month;
  final CalendarDate today;
  final CalendarDate? selected;
  final Map<CalendarDate, List<TaxCalendarItem>> byDate;
  final ValueChanged<CalendarDate> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final weeks = monthGrid(month);
    return Column(
      children: [
        Row(
          children: [
            for (final w in weekdayShort)
              Expanded(
                child: Center(
                  child: Text(
                    w,
                    mask: false,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: p.textSecondary),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (final week in weeks)
          Row(
            children: [
              for (final day in week)
                Expanded(
                  child: day == null
                      ? const SizedBox(height: 52)
                      : _DayCell(
                          date: month.dayOf(day),
                          isToday: month.dayOf(day) == today,
                          isSelected: month.dayOf(day) == selected,
                          dots: dotsOf(byDate[month.dayOf(day)] ?? const []),
                          onTap: () => onSelect(month.dayOf(day)),
                        ),
                ),
            ],
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.isToday,
    required this.isSelected,
    required this.dots,
    required this.onTap,
  });

  final CalendarDate date;
  final bool isToday;
  final bool isSelected;
  final List<DotKind> dots;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // залитая выбранная дата: число и точки цветом экрана на заливке цвета текста (пара проверена контрастом проекта)
    final bg = p.background;
    final words = dots.map(_dotWord).join(', ');
    return Semantics(
      button: true,
      selected: isSelected,
      label:
          '${formatDayMonth(date)}${isToday ? ', сегодня' : ''}${words.isEmpty ? '' : ', сроки: $words'}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: Key('cal-day-${_dateKey(date)}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 52,
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: isSelected ? p.text : null,
            borderRadius: BorderRadius.circular(10),
            border: isToday && !isSelected
                ? Border.all(color: p.text, width: 1.5)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${date.day}',
                mask: false,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: isSelected ? bg : p.text,
                  fontWeight: isSelected || isToday
                      ? FontWeight.w700
                      : FontWeight.w400,
                ),
              ),
              SizedBox(
                height: 8,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final k in dots)
                      Container(
                        key: Key('cal-dot-${_dateKey(date)}-${k.name}'),
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 1),
                        decoration: BoxDecoration(
                          color: isSelected ? bg : _dotColor(context, k),
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: p.textSecondary);
    Widget item(Widget mark, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        const SizedBox(width: 4),
        Text(text, mask: false, style: style),
      ],
    );
    Widget dot(DotKind k) => Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: _dotColor(context, k),
        shape: BoxShape.circle,
      ),
    );
    return Wrap(
      key: const Key('cal-legend'),
      spacing: 14,
      runSpacing: 6,
      children: [
        for (final k in DotKind.values) item(dot(k), _dotWord(k)),
        item(
          Icon(
            Icons.notifications_none_rounded,
            size: 16,
            color: p.textSecondary,
          ),
          'напоминание',
        ),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.tag);

  final TaxAmountTag tag;

  @override
  Widget build(BuildContext context) {
    final kind = dotKindOf(tag);
    final color = _dotColor(context, kind);
    final word = switch (kind) {
      DotKind.known => 'известно',
      DotKind.estimate => 'оценка',
      DotKind.unknown => 'без суммы',
    };
    // цвет вида суммы только у точки; текст цвета текста экрана: на подкрашенной заливке контраст не просядет в обеих темах
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: context.palette.textSecondary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            word,
            key: Key('cal-tag-${kind.name}'),
            mask: false,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: context.palette.text),
          ),
        ],
      ),
    );
  }
}

String _amountLine(BuildContext context, TaxCalendarItem item) {
  if (item.amount != null) {
    final text = context.maskedRubles(item.amount!);
    return item.tag == TaxAmountTag.estimate ? 'около $text' : text;
  }
  return item.isPayment
      ? 'сумма пока неизвестна'
      : 'Отчёт или уведомление: суммы нет';
}

class _DeadlineCard extends StatelessWidget {
  const _DeadlineCard({required this.item});

  final TaxCalendarItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final key = deadlineKey(item.title, item.dueDate);
    return Container(
      key: Key('cal-card-${_dateKey(item.dueDate)}-${item.title}'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  item.title,
                  mask: false,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _Tag(item.tag),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _amountLine(context, item),
            key: const Key('cal-card-amount'),
            style: item.amount != null
                ? theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  )
                : theme.textTheme.bodyMedium?.copyWith(color: p.textSecondary),
          ),
          const Divider(height: 24),
          _ReminderRow(reminderKey: key, due: item.dueDate),
        ],
      ),
    );
  }
}

/// Строка «Напомнить» в карточке срока: когда придёт напоминание и переключатель; выбор дней и возврат «как в настройках» по нажатию на подпись.
class _ReminderRow extends StatelessWidget {
  const _ReminderRow({required this.reminderKey, required this.due});

  final String reminderKey;
  final CalendarDate due;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return BlocBuilder<ReminderPrefsCubit, Map<String, PersonalReminder>>(
      builder: (context, prefs) => BlocBuilder<SettingsCubit, AppSettings>(
        builder: (context, settings) {
          final eff = effectiveReminder(
            personal: prefs[reminderKey],
            general: settings.reminders,
          );
          final subtitle = eff.on
              ? reminderWhen(eff.days, due)
              : (eff.personal ? 'выключено' : 'выключено в настройках');
          return Row(
            children: [
              Expanded(
                child: InkWell(
                  key: const Key('cal-reminder-when'),
                  onTap: () =>
                      _choose(context, prefs[reminderKey], settings.reminders),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Напомнить',
                          mask: false,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                subtitle,
                                key: const Key('cal-reminder-subtitle'),
                                mask: false,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: p.textSecondary,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 20,
                              color: p.textSecondary,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Switch(
                key: const Key('cal-reminder-switch'),
                value: eff.on,
                onChanged: (on) => _toggle(context, on, settings.reminders),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<bool> _allowed(BuildContext context) async {
    final sync = context.read<ReminderSync>();
    final messenger = ScaffoldMessenger.of(context);
    final permission = await sync.requestPermission();
    if (permission == ReminderPermission.granted) return true;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            permission == ReminderPermission.denied
                ? remindersDeniedText
                : remindersUnavailableText,
          ),
        ),
      );
    return false;
  }

  Future<void> _toggle(
    BuildContext context,
    bool on,
    ReminderChoice general,
  ) async {
    final prefs = context.read<ReminderPrefsCubit>();
    if (!on) {
      await prefs.set(reminderKey, const PersonalReminder.off());
      return;
    }
    if (!await _allowed(context)) return;
    final days = personalDaysFor(general);
    await prefs.set(reminderKey, PersonalReminder.on(days));
  }

  Future<void> _choose(
    BuildContext context,
    PersonalReminder? current,
    ReminderChoice general,
  ) async {
    final prefs = context.read<ReminderPrefsCubit>();
    final picked = await showModalBottomSheet<_Choice>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => _ReminderSheet(current: current, general: general),
    );
    if (picked == null) return;
    if (picked.inherit) {
      await prefs.set(reminderKey, null);
      return;
    }
    if (!context.mounted || !await _allowed(context)) return;
    await prefs.set(reminderKey, PersonalReminder.on(picked.days));
  }
}

class _Choice {
  const _Choice.inherit() : inherit = true, days = 0;
  const _Choice.days(this.days) : inherit = false;

  final bool inherit;
  final int days;
}

class _ReminderSheet extends StatelessWidget {
  const _ReminderSheet({required this.current, required this.general});

  final PersonalReminder? current;
  final ReminderChoice general;

  @override
  Widget build(BuildContext context) {
    Widget option(String key, String label, bool selected, _Choice value) =>
        ListTile(
          key: Key(key),
          title: Text(label, mask: false),
          trailing: selected ? const Icon(Icons.check) : null,
          onTap: () => Navigator.of(context).pop(value),
        );
    // на низком окне (альбомная ориентация, 360 pt) пять строк не помещаются в лист: список прокручивается
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            option(
              'cal-choice-inherit',
              'Как в настройках (${reminderLabel(general).toLowerCase()})',
              current == null,
              const _Choice.inherit(),
            ),
            for (final d in PersonalReminder.choices)
              option(
                'cal-choice-$d',
                reminderChoiceLabel(d),
                current != null && current!.on && current!.days == d,
                _Choice.days(d),
              ),
          ],
        ),
      ),
    );
  }
}

class _ListRow extends StatelessWidget {
  const _ListRow({required this.item, required this.onTap});

  final TaxCalendarItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return BlocBuilder<ReminderPrefsCubit, Map<String, PersonalReminder>>(
      builder: (context, prefs) => BlocBuilder<SettingsCubit, AppSettings>(
        builder: (context, settings) {
          final eff = effectiveReminder(
            personal: prefs[deadlineKey(item.title, item.dueDate)],
            general: settings.reminders,
          );
          final amount = item.amount != null
              ? (item.tag == TaxAmountTag.estimate
                    ? 'около ${context.maskedRubles(item.amount!)}'
                    : context.maskedRubles(item.amount!))
              : (item.isPayment ? 'сумма пока неизвестна' : 'без суммы');
          return InkWell(
            key: Key('cal-list-${_dateKey(item.dueDate)}-${item.title}'),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 56),
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${shortDate(item.dueDate)} · ${item.title}',
                          mask: false,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            Text(
                              amount,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: p.textSecondary,
                              ),
                            ),
                            if (item.tag == TaxAmountTag.estimate)
                              _Tag(item.tag),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Semantics(
                    label: eff.on
                        ? 'Напоминание включено'
                        : 'Напоминание выключено',
                    excludeSemantics: true,
                    child: Icon(
                      eff.on
                          ? Icons.notifications_active_outlined
                          : Icons.notifications_off_outlined,
                      key: Key(eff.on ? 'cal-bell-on' : 'cal-bell-off'),
                      color: eff.on ? p.accent : p.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Общий выбор напоминаний из «Настроек» (один `SettingsCubit`): действует на все сроки без личной настройки.
class _RemindersRow extends StatelessWidget {
  const _RemindersRow();

  @override
  Widget build(BuildContext context) => BlocBuilder<SettingsCubit, AppSettings>(
    builder: (context, settings) => Container(
      decoration: cardDecoration(context),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          key: const Key('tax-reminders'),
          title: const Text('Напоминания о сроках', mask: false),
          subtitle: Text(reminderLabel(settings.reminders), mask: false),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => chooseReminders(context),
        ),
      ),
    ),
  );
}
