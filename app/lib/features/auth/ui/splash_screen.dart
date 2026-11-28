import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ChangeNotifier, ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../../app/brand/brand_hero.dart';
import '../../../app/brand/brand_motion.dart';
import '../../../app/brand/niysa_logo.dart';
import '../../../app/money_loader.dart'
    show moneyLoaderAnimationsEnabled, moneyLoaderLabel;
import '../../../app/theme.dart';

/// Ширина надписи на заставке: как у нативной заставки (iOS `LaunchScreen`, Android `launch_background`), чтобы при смене кадра
/// она не прыгала.
const double splashWordmarkWidth = 220;

/// Честный прогресс заставки на [elapsed] от показа. Пока состояние не готово ([readyAt] — `null`), он плавно идёт к
/// [splashProgressCap] и не достигает его; когда готово — за [splashFinishRun] добегает до 1. Искусственных пауз нет.
double splashProgressAt(Duration elapsed, {Duration? readyAt}) {
  final ms = elapsed.inMicroseconds / 1000;
  final tau = splashProgressTau.inMicroseconds / 1000;
  double before(double t) => splashProgressCap * (1 - math.exp(-t / tau));
  if (readyAt == null || elapsed < readyAt) return before(ms);
  final readyMs = readyAt.inMicroseconds / 1000;
  final base = before(readyMs);
  final q = ((ms - readyMs) / (splashFinishRun.inMicroseconds / 1000)).clamp(
    0.0,
    1.0,
  );
  return base + (1 - base) * Curves.easeOut.transform(q);
}

/// Заставка закончена: состояние готово, прогресс добежал и прошло не меньше [splashMinShow].
bool splashFinishedAt(Duration elapsed, {Duration? readyAt}) =>
    readyAt != null &&
    elapsed >= readyAt + splashFinishRun &&
    elapsed >= splashMinShow;

/// Держит заставку холодного старта: состояние сессии готово, и заставка отыграла. Роутер до этого ведёт на заставку, что бы ни
/// решило состояние (возврат из фона без холодного старта заставку не видит: там состояние уже не `AuthStarting`).
class SplashGate extends ChangeNotifier {
  SplashGate({bool cold = true}) : _done = !cold;

  bool _done;
  final ValueNotifier<bool> ready = ValueNotifier<bool>(false);

  /// Заставка отыграла (или её не было).
  bool get done => _done;

  /// Состояние сессии вышло из `AuthStarting`.
  void markReady() {
    if (!ready.value) ready.value = true;
  }

  /// Заставка закончила показ.
  void finish() {
    if (_done) return;
    _done = true;
    notifyListeners();
  }
}

/// Заставка загрузки (состояние `AuthStarting`, холодный старт): фон как у нативной заставки, слово «Niysa» по центру. Первый кадр
/// совпадает с `LaunchScreen.storyboard` (то же слово 220 pt по центру экрана, все буквы и плашка непрозрачны, без анимации
/// появления); новое здесь только тонкая дорожка честного прогресса под словом. Не короче [splashMinShow]; закончив, сообщает
/// [SplashGate.finish].
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, this.gate});

  final SplashGate? gate;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final ValueNotifier<Duration> _elapsed = ValueNotifier<Duration>(
    Duration.zero,
  );
  Duration? _readyAt;
  bool _motion = true;

  /// Заставка не играет (её уже показали, или в тестах анимации выключены): слово на месте, дорожки нет.
  bool get _still => widget.gate?.done ?? false;

  @override
  void initState() {
    super.initState();
    widget.gate?.ready.addListener(_onReady);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion =
        moneyLoaderAnimationsEnabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (_still) return;
    if (!_motion) {
      // без движения: ждём только готовности состояния
      widget.gate?.ready.addListener(_finishNow);
      _finishNow();
      return;
    }
    if (!_ticker.isActive) unawaited(_ticker.start());
    _onReady();
  }

  void _finishNow() {
    if (widget.gate?.ready.value ?? false) {
      scheduleMicrotask(() => widget.gate?.finish());
    }
  }

  void _onReady() {
    final gate = widget.gate;
    if (gate != null && gate.ready.value && _readyAt == null) {
      _readyAt = _elapsed.value;
    }
  }

  void _tick(Duration elapsed) {
    _elapsed.value = elapsed;
    _onReady();
    final ready = _readyAt;
    if (splashFinishedAt(elapsed, readyAt: ready)) {
      _ticker.stop();
      widget.gate?.finish();
    }
  }

  @override
  void dispose() {
    widget.gate?.ready.removeListener(_onReady);
    widget.gate?.ready.removeListener(_finishNow);
    _ticker.dispose();
    _elapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wordmarkHeight = NiysaWordmark.heightFor(splashWordmarkWidth);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: BrandColors.teal,
        body: LayoutBuilder(
          builder: (context, constraints) => Stack(
            fit: StackFit.expand,
            children: [
              Center(
                // Слово с первого кадра то же, что на LaunchScreen (все буквы и плашка над «ı» на месте, без появления): шов запуска
                // не виден; анимируется только дорожка под ним.
                child: BrandWordmarkHero(width: splashWordmarkWidth),
              ),
              if (!_still)
                Positioned(
                  left: 0,
                  right: 0,
                  top:
                      constraints.maxHeight / 2 +
                      wordmarkHeight / 2 +
                      splashTrackGap,
                  child: Center(
                    child: _Track(elapsed: _elapsed, readyAt: () => _readyAt),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Тонкая дорожка прогресса под словом.
class _Track extends StatelessWidget {
  const _Track({required this.elapsed, required this.readyAt});

  final ValueListenable<Duration> elapsed;
  final Duration? Function() readyAt;

  @override
  Widget build(BuildContext context) => Semantics(
    label: moneyLoaderLabel,
    excludeSemantics: true,
    child: ValueListenableBuilder<Duration>(
      valueListenable: elapsed,
      builder: (context, t, _) {
        final p = splashProgressAt(t, readyAt: readyAt());
        return SizedBox(
          width: splashTrackWidth,
          height: splashTrackHeight,
          child: Stack(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: BrandColors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(splashTrackHeight),
                ),
                child: const SizedBox.expand(),
              ),
              FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: p,
                child: DecoratedBox(
                  key: const Key('splash-progress'),
                  decoration: BoxDecoration(
                    color: BrandColors.white,
                    borderRadius: BorderRadius.circular(splashTrackHeight),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
