import 'package:flutter/material.dart';

import '../core/state/section.dart';
import '../features/charts/ui/chart_details.dart' show DetailCard;
import 'section_problem.dart';
import 'skeleton_layouts.dart';

/// Тело экрана по секции данных: единственное место, где решается, что видно при «данные / данные и сбой обновления / сбой / загрузка /
/// доступ закрыт».
///
/// - данные есть: рисует [builder]; если обновление не удалось, под данными строка [SectionProblem] с `stale: true`;
/// - данных нет, есть сбой: карточка с [SectionProblem] и «Повторить»;
/// - данных нет, идёт загрузка: карточка с [skeleton] (по форме содержимого экрана);
/// - ничего из этого (секция остановлена: сессия или подписка закончены): пусто, экран уводит роутер.
class SectionView<T> extends StatelessWidget {
  const SectionView({
    super.key,
    required this.section,
    required this.onRetry,
    required this.builder,
    this.skeleton = const DetailSkeleton(),
  });

  final Section<T> section;
  final VoidCallback onRetry;
  final Widget Function(T data) builder;
  final Widget skeleton;

  @override
  Widget build(BuildContext context) {
    final data = section.data;
    if (data != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          builder(data),
          if (section.failure != null)
            SectionProblem(
              failure: section.failure!,
              stale: true,
              onRetry: onRetry,
            ),
        ],
      );
    }
    if (section.failure != null) {
      return DetailCard(
        children: [
          SectionProblem(
            failure: section.failure!,
            stale: false,
            onRetry: onRetry,
          ),
        ],
      );
    }
    if (section.loading) {
      return DetailCard(children: [skeleton]);
    }
    return const SizedBox.shrink();
  }
}
