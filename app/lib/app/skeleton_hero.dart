import 'package:flutter/material.dart';

import 'skeleton.dart';
import 'theme.dart';

/// Заглушка плиток карточки компании наверху «Обзора»: [rows] рядов по две плитки на фирменном градиенте. Блоки — тёмное стекло
/// плиток ([BrandColors.heroTileFill]), поверх них общий бегущий блик [Skeleton]; серого цвета темы здесь нет, потому что карточка
/// всегда фирменная. Размеры плиток и отступы передаёт карточка.
class HeroTilesSkeleton extends StatelessWidget {
  const HeroTilesSkeleton({
    super.key,
    required this.rows,
    required this.tileHeight,
    required this.gap,
    required this.rowGap,
    required this.radius,
  });

  final int rows;
  final double tileHeight;
  final double gap;
  final double rowGap;
  final double radius;

  @override
  Widget build(BuildContext context) => Skeleton(
    child: Column(
      children: [
        for (var row = 0; row < rows; row++)
          Padding(
            padding: EdgeInsets.only(top: row == 0 ? 0 : rowGap),
            child: Row(
              children: [
                for (var col = 0; col < 2; col++) ...[
                  if (col > 0) SizedBox(width: gap),
                  Expanded(
                    child: Container(
                      height: tileHeight,
                      decoration: BoxDecoration(
                        color: BrandColors.heroTileFill,
                        borderRadius: BorderRadius.circular(radius),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    ),
  );
}
