import 'package:flutter/material.dart';

import '../core/state/section.dart';
import 'brand/brand_motion.dart';
import 'brand_transitions.dart' show motionDuration;
import 'ui/detail_page.dart' show DetailCard;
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
    final duration = motionDuration(context, contentFade);
    // Смена фазы (загрузка, сбой, данные, пусто) идёт перекрёстным затуханием; высота меняется плавно за то же время, поэтому
    // содержимое под телом экрана не прыгает. Обновление данных внутри одной фазы ничего не анимирует: ключ фазы тот же.
    final switcher = AnimatedSwitcher(
      duration: duration,
      switchInCurve: contentFadeCurve,
      switchOutCurve: contentFadeCurve,
      layoutBuilder: _topLayout,
      child: KeyedSubtree(
        key: ValueKey<_Phase>(_phaseOf(section)),
        child: _body(),
      ),
    );
    // без движения размер меняется сразу: `AnimatedSize` с нулевой длительностью перекладывает себя прямо в раскладке
    if (duration == Duration.zero) return switcher;
    return AnimatedSize(
      duration: duration,
      curve: contentFadeCurve,
      alignment: Alignment.topCenter,
      // только высота: ширина содержимого между фазами не должна менять размер по горизонтали
      child: SizedBox(width: double.infinity, child: switcher),
    );
  }

  /// Прежний ребёнок лежит поверх сверху вниз по ширине и не задаёт высоту: размер определяет новый, а `AnimatedSize` ведёт к нему плавно.
  static Widget _topLayout(Widget? current, List<Widget> previous) => Stack(
    alignment: Alignment.topCenter,
    children: [
      for (final p in previous) Positioned(top: 0, left: 0, right: 0, child: p),
      ?current,
    ],
  );

  static _Phase _phaseOf(Section section) {
    if (section.data != null) return _Phase.data;
    if (section.failure != null) return _Phase.failure;
    if (section.loading) return _Phase.loading;
    return _Phase.none;
  }

  Widget _body() {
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

enum _Phase { data, failure, loading, none }
