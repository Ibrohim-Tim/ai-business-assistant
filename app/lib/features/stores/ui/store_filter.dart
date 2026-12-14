import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/state/section.dart';
import '../bloc/stores_cubits.dart';
import '../data/stores_models.dart';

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
        if (data == null || !data.hasSplit) return const SizedBox.shrink();
        return BlocBuilder<StoreFilterCubit, String?>(
          builder: (context, selected) {
            final store = data.store(selected);
            return Padding(
              padding: const EdgeInsets.only(top: cardGap),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const StoreFilterBar(),
                  if (store != null && note != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: cardGap),
                      child: Text(
                        key: const Key('store-scope-note'),
                        'Выбран «${store.name}»: $note',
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
    return BlocBuilder<StoreFilterCubit, String?>(
      builder: (context, selected) => selected == null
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
