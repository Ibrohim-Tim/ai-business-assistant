import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';
import '../../../app/theme.dart';
import '../../../core/state/section.dart';
import '../bloc/stores_cubits.dart';
import '../data/stores_models.dart';
import '../domain/store_selection.dart';
import 'store_plate.dart';

/// Подпись «тест»: разбивка по магазинам, отделам и сотрудникам тестовая (настоящие суммы поделены правилами, названия выдуманы).
const String testLabel = 'тест';
const String testNote =
    'Разбивка по магазинам тестовая: суммы настоящие, делит их правило, названия выдуманы.';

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

/// Общий фильтр магазинов: плашка выбора ([StorePlate]) под заголовком экрана; выбор общий для экранов и переживает перезапуск. Клиенту
/// без разбивки и с одним магазином плашки нет.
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
          if (data == null || !data.hasChoice) return const SizedBox.shrink();
          return BlocBuilder<StoreFilterCubit, Set<String>>(
            builder: (context, selected) => Padding(
              padding: const EdgeInsets.only(bottom: cardGap),
              child: StorePlate(
                dims: data,
                applied: selected,
                onApply: (ids) => context.read<StoreFilterCubit>().select(ids),
              ),
            ),
          );
        },
      );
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
    return BlocBuilder<DimensionsCubit, Section<Dimensions>>(
      builder: (context, dims) {
        final data = dims.data;
        if (data == null || !data.hasChoice) return const SizedBox.shrink();
        return BlocBuilder<StoreFilterCubit, Set<String>>(
          builder: (context, selected) {
            final chosen = normalizeSelection(data, selected);
            return Padding(
              padding: const EdgeInsets.only(top: cardGap),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const StoreFilterBar(),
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
        );
      },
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
