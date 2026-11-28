import 'package:flutter/widgets.dart';

import 'brand_motion.dart';

/// Радиус скругления карточки «Обзора» (и конечный радиус схлопывающегося фона приветствия).
const double heroCardRadius = 24;

/// Размер названия компании в шапке карточки.
const double heroTitleSize = 20;

/// Форма схлопывания на кадр (с SH, старта пружины): прямоугольник в координатах экрана, радиус, усиление свечений фона и интенсивность
/// оранжевого свечения по краю. Заливка непрозрачная и бирюзовая (градиент бренда со свечениями) на каждом кадре. Публикует слой
/// приветствия, рисует карточка «Обзора» сама (так её содержимое лежит поверх формы, а не под ней).
class BloomPaint {
  const BloomPaint({
    required this.rect,
    required this.radius,
    this.glowGain = 1,
    this.edge = 0,
  });

  final Rect rect;
  final double radius;

  /// Усиление свечений фона (1 — спокойное; после успеха 1,7 и плавно к 1 за 900 мс от SH).
  final double glowGain;

  /// Интенсивность оранжевого свечения по краю (`edgeIntensityAt`); 0 — нет.
  final double edge;
}

/// Сцена схлопывания в карточку «Обзора»: ключи реальных виджетов карточки (карточка, слот логотипа, заголовок) и сигналы, по
/// которым карточка и «Обзор» проявляются. Слой приветствия читает положение карточки из настоящего виджета КАЖДЫЙ кадр (карточка
/// может ещё менять высоту).
class HeroStage {
  final GlobalKey cardKey = GlobalKey(debugLabel: 'hero-card');
  final GlobalKey logoKey = GlobalKey(debugLabel: 'hero-logo');
  final GlobalKey titleKey = GlobalKey(debugLabel: 'hero-title');

  /// Проявление «Обзора»: `null` — как обычно (всё видно), меньше нуля — приветствие ещё закрывает его, всё скрыто, иначе секунды от
  /// SH (старта пружины).
  final ValueNotifier<double?> reveal = ValueNotifier<double?>(null);

  /// Секунды от старта плашки над «ı» (SH + 800 мс: масштаб по X пружиной); `null` — не идёт (всё как обычно: плашка на месте).
  final ValueNotifier<double?> landing = ValueNotifier<double?>(null);

  /// Фон карточки во время расцвета; `null` — карточка рисует свой обычный градиент.
  final ValueNotifier<BloomPaint?> bloom = ValueNotifier<BloomPaint?>(null);

  /// Прямоугольник виджета по [key] в координатах [relativeTo]; `null`, пока виджета нет, он не размечен или не присоединён.
  static Rect? rectOf(GlobalKey key, RenderObject relativeTo) {
    final object = key.currentContext?.findRenderObject();
    if (object is! RenderBox || !object.attached || !object.hasSize) {
      return null;
    }
    if (!relativeTo.attached) return null;
    return object.localToGlobal(Offset.zero, ancestor: relativeTo) &
        object.size;
  }
}

/// Сцена в дереве: любой экран под слоем приветствия берёт её отсюда (каскад «Обзора» и нижняя панель).
class IntroScope extends InheritedWidget {
  const IntroScope({super.key, required this.stage, required super.child});

  final HeroStage stage;

  static HeroStage? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<IntroScope>()?.stage;

  @override
  bool updateShouldNotify(IntroScope old) => old.stage != stage;
}

/// Элемент каскада: пока приветствие закрывает «Обзор», скрыт; после SH заголовок и блоки выезжают снизу на [rise] (времена в `brand_motion.dart`). Без сцены или без приветствия виден всегда (прозрачность 1, сдвиг 0).
class CascadeItem extends StatelessWidget {
  const CascadeItem({
    super.key,
    required this.index,
    required this.child,
    this.rise = cascadeRise,
  });

  final int index;
  final double rise;
  final Widget child;

  /// Доля проявления элемента [index] на [seconds] от SH (0…1): заголовок (0) с [cascadeTitleStart], блоки под карточкой с [cascadeStart] и
  /// шагом [cascadeStep] (блок k = index − 1), каждый [cascadeItemDuration].
  static double progress(int index, double seconds) {
    final startMicros = index == 0
        ? cascadeTitleStart.inMicroseconds
        : cascadeStart.inMicroseconds +
              (index - 1) * cascadeStep.inMicroseconds;
    return ((seconds - startMicros / 1e6) /
            (cascadeItemDuration.inMicroseconds / 1e6))
        .clamp(0.0, 1.0);
  }

  /// Блоки под карточкой (индекс от 1) невидимы, пока нижний край формы ниже верха блока минус [cascadeFormGap]: карточка-форма на отскоке
  /// заходит на их место, а блоки лежат в списке над ней (форма рисуется внутри карточки), и без этого блок рисовался бы поверх
  /// бирюзового. Доля 0…1: 0, пока край формы ниже, плавно до 1 за [cascadeFormFade] выше. [formBottom] — нижний край формы (`null` — формы
  /// уже нет), [top] — верх блока в координатах экрана.
  static double formGate(double? formBottom, double top) {
    if (formBottom == null) return 1;
    return ((top - cascadeFormGap - formBottom) / cascadeFormFade).clamp(
      0.0,
      1.0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final stage = IntroScope.maybeOf(context);
    if (stage == null) return child;
    return ListenableBuilder(
      listenable: Listenable.merge([stage.reveal, stage.bloom]),
      child: child,
      builder: (context, child) {
        final seconds = stage.reveal.value;
        if (seconds == null) return child!;
        final p = Curves.easeOutCubic.transform(progress(index, seconds));
        var gate = 1.0;
        final form = stage.bloom.value;
        if (index > 0 && form != null) {
          // верх блока по прошлой раскладке (блок сам не двигается, сдвиг рисует Transform внутри)
          final box = context.findRenderObject();
          gate = box is RenderBox && box.attached && box.hasSize
              ? formGate(form.rect.bottom, box.localToGlobal(Offset.zero).dy)
              : 0.0;
        }
        final visible = p * gate;
        return IgnorePointer(
          ignoring: visible < 1,
          child: Opacity(
            opacity: visible,
            child: Transform.translate(
              offset: Offset(0, rise * (1 - p)),
              child: child,
            ),
          ),
        );
      },
    );
  }
}
