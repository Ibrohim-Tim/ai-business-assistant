import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/brand/brand_motion.dart'
    show contentFade, contentFadeCurve;
import '../../../app/masked_text.dart';
import '../../../app/brand_transitions.dart' show motionDuration;
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/state/section.dart';
import '../bloc/stores_cubits.dart';
import '../data/stores_models.dart';
import '../domain/store_selection.dart';
import 'store_plate.dart';

/// Подпись «тест»: разбивка по магазинам, отделам и сотрудникам тестовая (настоящие суммы поделены правилами, названия выдуманы).
const String testLabel = 'тест';
const String testNote =
    'Разбивка по магазинам тестовая: суммы настоящие, делит их правило, названия выдуманы.';

/// Подпись способа у клиента, чья выручка по магазинам взята из продаж баз магазинов (`method = sales`): расходов, прибыли и сотрудников по
/// магазинам в данных нет, выручка не равна деньгам на счёте (разницу показывает сверка).
const String salesNote =
    'Выручка по продажам магазинов из их учётных баз, а не по деньгам на счёте.';

/// Вместо «Сотрудников: 0» в карточке магазина, когда в данных у магазина сотрудников нет (ноль без данных не показываем).
const String storeNoEmployeesNote = 'Данных о сотрудниках пока нет';

/// «Данные до 20 июня 2026»: загруженные продажи магазина кончаются раньше конца периода.
String dataUntilNote(CalendarDate date) => 'Данные до ${formatLongDate(date)}';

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

/// Присутствие плашки магазинов на экране, одно для всех четырёх экранов («Обзор», «Графики», «Расходы», «Магазины»).
///
/// Пока справочники не пришли, плашки нет и места под неё нет. Когда пришли и выбор есть (магазинов больше одного), плашка один раз
/// проявляется и вместе с отступом плавно раздвигает соседей ([contentFade]); без движения появляется сразу. Дальше она не скрывается ни
/// при обновлении справочников, ни при ошибке обновления, ни при пустом ответе без данных (последние справочники помнятся здесь): уходит
/// только когда сервер сам сказал, что выбора больше нет. Экран, открытый уже при готовых справочниках (возврат на вкладку, «назад»),
/// показывает её сразу, без нового проявления.
class _PlateReveal extends StatefulWidget {
  const _PlateReveal({required this.builder});

  final Widget Function(BuildContext context, Dimensions dims) builder;

  @override
  State<_PlateReveal> createState() => _PlateRevealState();
}

class _PlateRevealState extends State<_PlateReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(vsync: this);
  late final Animation<double> _curve = CurvedAnimation(
    parent: _fade,
    curve: contentFadeCurve,
  );
  Dimensions? _dims;

  @override
  void initState() {
    super.initState();
    final known = context.read<DimensionsCubit>().state.data;
    if (known != null && known.hasChoice) {
      _dims = known;
      _fade.value = 1;
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  void _onData(Dimensions? data) {
    // нет данных (загрузка, сбой без прошлых данных): показанная плашка остаётся
    if (data == null) return;
    if (!data.hasChoice) {
      setState(() => _dims = null);
      _fade.value = 0;
      return;
    }
    setState(() => _dims = data);
    // проявление идёт один раз: у уже проявленной плашки (значение 1) обновление справочников ничего не запускает
    _fade.animateTo(1, duration: motionDuration(context, contentFade));
  }

  @override
  Widget build(BuildContext context) {
    final dims = _dims;
    return BlocListener<DimensionsCubit, Section<Dimensions>>(
      listenWhen: (a, b) => a.data != b.data,
      listener: (_, state) => _onData(state.data),
      child: dims == null
          ? const SizedBox.shrink()
          // высота растёт вместе с проявлением; обрезка только пока идёт проявление: готовую плашку ничто не режет, и свет движения
          // (он выходит за её край) виден целиком
          : AnimatedBuilder(
              animation: _curve,
              builder: (context, child) => ClipRect(
                clipBehavior: _fade.value < 1 ? Clip.hardEdge : Clip.none,
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: _curve.value,
                  child: child,
                ),
              ),
              child: FadeTransition(
                opacity: _curve,
                child: widget.builder(context, dims),
              ),
            ),
    );
  }
}

/// Строка с плашкой и нижним отступом.
class _PlateRow extends StatelessWidget {
  const _PlateRow({required this.dims});

  final Dimensions dims;

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<StoreFilterCubit, Set<String>>(
        builder: (context, selected) => Padding(
          padding: const EdgeInsets.only(bottom: cardGap),
          child: StorePlate(
            dims: dims,
            applied: selected,
            onApply: (ids) => context.read<StoreFilterCubit>().select(ids),
          ),
        ),
      );
}

/// Общий фильтр магазинов: плашка выбора ([StorePlate]) под заголовком экрана; выбор общий для экранов и переживает перезапуск. Клиенту
/// без разбивки и с одним магазином плашки нет, до ответа справочников её тоже нет ([_PlateReveal]).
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
      _PlateReveal(builder: (_, dims) => _PlateRow(dims: dims));
}

/// Блок «Магазин» на «Обзоре» и «Графиках»: строка фильтра и, когда магазин выбран, пояснение, что часть данных по всей компании. У клиента
/// без разбивки и там, где экранов магазинов нет, блока нет.
class StoreScopeBlock extends StatelessWidget {
  const StoreScopeBlock({super.key, this.note});

  /// Что именно делится по магазину на этом экране (без названия магазина).
  final String? note;

  @override
  Widget build(BuildContext context) {
    if (!StoreFilterBar.available(context)) return const SizedBox.shrink();
    return _PlateReveal(
      builder: (context, data) => BlocBuilder<StoreFilterCubit, Set<String>>(
        builder: (context, selected) {
          final chosen = normalizeSelection(data, selected);
          return Padding(
            padding: const EdgeInsets.only(top: cardGap),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _PlateRow(dims: data),
                if (chosen.isNotEmpty && note != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: cardGap),
                    child: Text(
                      key: const Key('store-scope-note'),
                      '${chosen.length == 1 ? 'Выбран «${data.store(chosen.single)?.name}»' : 'Выбрано ${selectionLabel(data, chosen)}'}: $note',
                      mask: false,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: context.palette.textSecondary),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

const String companyOnlyLabel = 'по всей компании';

/// Подпись «по всей компании» у блоков, которые не делятся по магазинам (остаток, долги, платежи), пока выбран магазин.
class CompanyOnlyNote extends StatelessWidget {
  const CompanyOnlyNote({super.key});

  @override
  Widget build(BuildContext context) {
    if (!StoreFilterBar.available(context)) return const SizedBox.shrink();
    return BlocBuilder<StoreFilterCubit, Set<String>>(
      builder: (context, selected) => selected.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                companyOnlyLabel,
                key: const Key('company-only-note'),
                mask: false,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: context.palette.textSecondary),
              ),
            ),
    );
  }
}
