import 'package:flutter/material.dart';

import '../../../../app/brand/collapse_form.dart';
import '../../../../app/brand/brand_motion.dart';
import '../../../../app/brand/collapse_timeline.dart';
import '../../../../app/theme.dart';

/// Всё, что рисует слой приветствия на кадр: фон экрана со свечениями (до старта пружины; дальше форму рисует карточка «Обзора»), кольца успеха. Меняется
/// на месте (без выделений на кадр); перерисовка по [repaint].
class IntroPaintState {
  Rect screen = Rect.zero;

  /// Карточка «Обзора» приняла форму и рисует её сама (есть её виджет и опубликована форма); до этого форму рисует слой.
  bool Function() cardOwnsForm = _never;

  /// Идёт ли схлопывание; если нет, фон весь экран.
  bool collapsing = false;
  final CollapseFrame frame = CollapseFrame();

  /// Усиление свечений: 1 — спокойное, при успехе растёт до [glowSuccessGain]. Во время схлопывания не меняется (свечения не
  /// гаснут), а на расцвете плавно возвращается к 1 (`CollapseFrame.glowDecay`).
  double glowGain = 1;

  /// Миллисекунды от успеха Face ID (кольца от точки под системным окном); `null` — колец нет.
  double? faceRingMs;
}

bool _never() => false;

/// Кольцо [index] (0 или 1) успеха Face ID на [ms] от успеха: радиус и прозрачность; `null`, если кольца ещё нет или оно уже ушло.
/// Радиус растёт от [successRingBaseRadius] до [successRingBaseRadius] × [successRingScaleEnd] за [successRingDuration] (замедление), второе
/// кольцо стартует на [successRingStagger] позже, прозрачность падает от 0,7 до 0.
({double radius, double alpha})? faceRingAt(int index, double ms) {
  final q =
      ((ms - index * successRingStagger.inMicroseconds / 1000) /
              (successRingDuration.inMicroseconds / 1000))
          .clamp(0.0, 1.0);
  if (q <= 0 || q >= 1) return null;
  final scale = 1 + (successRingScaleEnd - 1) * Curves.easeOut.transform(q);
  return (radius: successRingBaseRadius * scale, alpha: 0.7 * (1 - q));
}

/// Усиление свечений кадра: до схлопывания текущее (успех растит его до [glowSuccessGain]); при схлопывании свечения не гаснут, а
/// усиление, с которого оно началось, возвращается к 1 за 900 мс от старта пружины (`CollapseFrame.glowDecay`), без скачка.
double introGlowGain(IntroPaintState s) => s.collapsing
    ? s.glowGain + (1 - s.glowGain) * s.frame.glowDecay
    : s.glowGain;

class IntroPainter extends CustomPainter {
  IntroPainter(this.state, {required Listenable repaint})
    : super(repaint: repaint);

  final IntroPaintState state;

  @override
  void paint(Canvas canvas, Size size) {
    final s = state;
    final frame = s.frame;
    final screen = Offset.zero & size;
    // Форму рисует один владелец за раз: слой приветствия, пока карточка «Обзора» её не приняла (до SH, а также если карточки нет), и
    // карточка после передачи (`cardOwnsForm`, проверяется при рисовании: после сборки кадра, поэтому передача происходит в том же
    // кадре, а не раньше первого рисунка карточки).
    if (!s.collapsing || !frame.blooming || !s.cardOwnsForm()) {
      paintCollapseForm(
        canvas,
        s.collapsing ? frame.background : screen,
        s.collapsing ? frame.backgroundRadius : 0.0,
        gain: introGlowGain(s),
        edge: s.collapsing ? frame.edge : 0,
      );
    }
    if (s.faceRingMs != null) _faceRings(canvas, size, s.faceRingMs!);
  }

  /// Два кольца от точки под системным окном Face ID: масштаб 1 → [successRingScaleEnd] с затуханием, второе с задержкой.
  void _faceRings(Canvas canvas, Size size, double ms) {
    final center = Offset(size.width / 2, successRingTop);
    for (var i = 0; i < 2; i++) {
      final ring = faceRingAt(i, ms);
      if (ring == null) continue;
      canvas.drawCircle(
        center,
        ring.radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = BrandColors.white.withValues(alpha: ring.alpha),
      );
    }
  }

  @override
  bool shouldRepaint(IntroPainter old) => old.state != state;
}
