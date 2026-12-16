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
///
/// Если экран открыт сдвигом маршрута, данные не строятся, пока страница въезжает (анимация маршрута идёт вперёд): на это время виден
/// скелетон, а когда переход закончился, он перетекает в данные за [contentFade]. Так тяжёлый экран строится после сдвига, а не посреди
/// него (иначе кадры перехода рвутся). Сигнал берётся у анимации маршрута, без таймеров; без движения ([motionDuration] равна нулю)
/// ожидания нет, а уже въехавшая страница (возврат, повторное построение) данные не придерживает.
class SectionView<T> extends StatefulWidget {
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
  State<SectionView<T>> createState() => _SectionViewState<T>();
}

class _SectionViewState<T> extends State<SectionView<T>> {
  Animation<double>? _animation;
  bool _decided = false;

  /// Страница ещё въезжает: данные придержаны.
  bool _entering = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    final animation = route?.animation;
    if (_decided || route == null || animation == null) return;
    _decided = true;
    _animation = animation..addStatusListener(_onStatus);
    // страница, построенная вне экрана (первый кадр нового маршрута), считается въезжающей: её анимация там ещё «завершена»
    _entering =
        motionDuration(context, detailPushDuration) > Duration.zero &&
        (animation.status == AnimationStatus.forward || route.offstage);
  }

  void _onStatus(AnimationStatus status) {
    if (_entering && status != AnimationStatus.forward && mounted) {
      setState(() => _entering = false);
    }
  }

  @override
  void dispose() {
    _animation?.removeStatusListener(_onStatus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = motionDuration(context, contentFade);
    final phase = _phase();
    // Смена фазы (загрузка, сбой, данные, пусто) идёт перекрёстным затуханием; высота меняется плавно за то же время, поэтому
    // содержимое под телом экрана не прыгает. Обновление данных внутри одной фазы ничего не анимирует: ключ фазы тот же.
    final switcher = AnimatedSwitcher(
      duration: duration,
      switchInCurve: contentFadeCurve,
      switchOutCurve: contentFadeCurve,
      layoutBuilder: _topLayout,
      child: KeyedSubtree(key: ValueKey<_Phase>(phase), child: _body(phase)),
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

  _Phase _phase() {
    final section = widget.section;
    // данные пришли, а страница ещё въезжает: пока виден скелетон
    if (section.data != null) return _entering ? _Phase.loading : _Phase.data;
    if (section.failure != null) return _Phase.failure;
    if (section.loading) return _Phase.loading;
    return _Phase.none;
  }

  Widget _body(_Phase phase) {
    final section = widget.section;
    switch (phase) {
      case _Phase.data:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            widget.builder(section.data as T),
            if (section.failure != null)
              SectionProblem(
                failure: section.failure!,
                stale: true,
                onRetry: widget.onRetry,
              ),
          ],
        );
      case _Phase.failure:
        return DetailCard(
          children: [
            SectionProblem(
              failure: section.failure!,
              stale: false,
              onRetry: widget.onRetry,
            ),
          ],
        );
      case _Phase.loading:
        return DetailCard(children: [widget.skeleton]);
      case _Phase.none:
        return const SizedBox.shrink();
    }
  }
}

enum _Phase { data, failure, loading, none }
