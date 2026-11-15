import 'package:flutter/material.dart';

import 'skeleton.dart';

/// Готовые раскладки заглушек по форме будущего содержимого. Высоты подобраны по настоящим карточкам (при обычном шрифте), чтобы
/// страница не прыгала, когда придут данные; тесты сверяют их с настоящими карточками с допуском. Все раскладки — серые блоки
/// [SkeletonBar] внутри одного [Skeleton] (одна подпись «Загрузка», одна бегущая полоса на раскладку).

/// Расстояния внутри раскладок.
const SizedBox _gap8 = SizedBox(height: 8);
const SizedBox _gap16 = SizedBox(height: 16);

/// Строки таблицы или списка: [count] серых полос; с [split] в каждой строке слева длинная («имя»), справа короткая («сумма»);
/// с [notes] под каждой строкой ещё короткая полоса («срок, просрочка»).
class SkeletonRows extends StatelessWidget {
  const SkeletonRows({
    super.key,
    required this.count,
    this.rowHeight = 14,
    this.gap = 10,
    this.split = false,
    this.notes = false,
  });

  final int count;
  final double rowHeight;
  final double gap;
  final bool split;
  final bool notes;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < count; i++) ...[
        if (i > 0) SizedBox(height: gap),
        if (split)
          Row(
            children: [
              Expanded(
                flex: 5,
                child: SkeletonBar(height: rowHeight, widthFactor: 0.7),
              ),
              const SizedBox(width: 16),
              Expanded(flex: 2, child: SkeletonBar(height: rowHeight)),
            ],
          )
        else
          SkeletonBar(height: rowHeight, widthFactor: i.isEven ? 1 : 0.8),
        if (notes) ...[_gap8, const SkeletonBar(height: 14, widthFactor: 0.5)],
      ],
    ],
  );
}

/// Карточка «Главное сегодня» на «Обзоре»: заголовок, крупное число, две строки текста. Заголовок блока над карточкой настоящий.
class InsightCardSkeleton extends StatelessWidget {
  const InsightCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const SkeletonCard(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SkeletonBar(height: 14, widthFactor: 0.4),
        _gap8,
        SkeletonBar(height: 20, widthFactor: 0.55),
        _gap8,
        SkeletonBar(height: 12),
        SizedBox(height: 6),
        SkeletonBar(height: 12, widthFactor: 0.7),
      ],
    ),
  );
}

/// Карточка баланса на «Обзоре»: подпись, крупное число, строка изменения.
class BalanceCardSkeleton extends StatelessWidget {
  const BalanceCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const SkeletonCard(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SkeletonBar(height: 14, widthFactor: 0.4),
        SizedBox(height: 10),
        SkeletonBar(height: 32, widthFactor: 0.6),
        SizedBox(height: 10),
        SkeletonBar(height: 14, widthFactor: 0.5),
      ],
    ),
  );
}

/// Карточка срока на «Сроках»: название, сумма, дата, пояснение.
class DeadlineCardSkeleton extends StatelessWidget {
  const DeadlineCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const SkeletonCard(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SkeletonBar(height: 20, widthFactor: 0.6),
        _gap8,
        SkeletonBar(height: 28, widthFactor: 0.4),
        _gap8,
        SkeletonBar(height: 14, widthFactor: 0.5),
        _gap8,
        SkeletonBar(height: 14, widthFactor: 0.7),
      ],
    ),
  );
}

/// Содержимое карточки «Графиков» под настоящим заголовком карточки (заголовок в рамке настоящий, серой полосой он не дублируется):
/// крупное число, строка под ним, область графика высотой [areaHeight] (0 — без области) и [rows] строк значений (0 — без них).
class ChartCardSkeleton extends StatelessWidget {
  const ChartCardSkeleton({super.key, this.areaHeight = 200, this.rows = 5});

  final double areaHeight;
  final int rows;

  @override
  Widget build(BuildContext context) => Skeleton(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SkeletonBar(height: 28, widthFactor: 0.45),
        _gap8,
        const SkeletonBar(height: 14, widthFactor: 0.7),
        if (areaHeight > 0) ...[_gap16, SkeletonBar.area(height: areaHeight)],
        if (rows > 0) ...[_gap16, SkeletonRows(count: rows)],
      ],
    ),
  );
}

/// Содержимое экрана деталей «Графиков» (внутри карточки [DetailCard] под настоящим заголовком экрана): крупное число, текст,
/// область графика высотой [areaHeight] и таблица из [rows] строк «название и значение».
class DetailSkeleton extends StatelessWidget {
  const DetailSkeleton({super.key, this.areaHeight = 300, this.rows = 10});

  final double areaHeight;
  final int rows;

  @override
  Widget build(BuildContext context) => Skeleton(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SkeletonBar(height: 28, widthFactor: 0.5),
        _gap8,
        const SkeletonBar(height: 14, widthFactor: 0.8),
        if (areaHeight > 0) ...[_gap16, SkeletonBar.area(height: areaHeight)],
        if (rows > 0) ...[
          _gap16,
          SkeletonRows(count: rows, rowHeight: 18, gap: 14, split: true),
        ],
      ],
    ),
  );
}

/// Список должников (две карточки настоящего экрана в одной заглушке): крупная сумма, две строки, заголовок списка и [rows] строк
/// «имя и сумма» со строкой «срок, просрочка» под каждой.
class DebtorsSkeleton extends StatelessWidget {
  const DebtorsSkeleton({super.key, this.rows = 5});

  final int rows;

  @override
  Widget build(BuildContext context) => Skeleton(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SkeletonBar(height: 28, widthFactor: 0.5),
        _gap8,
        const SkeletonBar(height: 14, widthFactor: 0.8),
        _gap8,
        const SkeletonBar(height: 14, widthFactor: 0.6),
        const SizedBox(height: 24),
        const SkeletonBar(height: 20, widthFactor: 0.35),
        const SizedBox(height: 12),
        SkeletonRows(
          count: rows,
          rowHeight: 18,
          gap: 34,
          split: true,
          notes: true,
        ),
      ],
    ),
  );
}
