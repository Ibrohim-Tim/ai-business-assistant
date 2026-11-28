import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show ValueListenable, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/brand/brand_motion.dart';
import '../../../app/brand/face_id_icon.dart';
import '../../../app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import '../../../app/theme.dart';
import '../domain/pin_rules.dart';

// Собственная цифровая клавиатура и пять точек для кода входа. Цвета только из `BrandColors`. Введённые цифры никуда не сохраняются и
// не логируются, на экране они точки. Выезд клавиш волной и их уход при успехе не анимируются изнутри: их ведут два времени,
// которые отдаёт слой приветствия (`entrance` и `success`, миллисекунды от начала этапа), поэтому тесты ведут их поддельными часами.

/// Диаметр клавиши на широком экране; на узком (ширина − 2 × [pinKeySideMargin] − 2 × [pinKeyGapX]) / 3, но не меньше [pinKeyMinSize].
const double pinKeySize = 83;
const double pinKeyMinSize = 64;
const double pinKeySideMargin = 36;

/// Зазоры между клавишами: по вертикали и по горизонтали.
const double pinKeyGapY = 12;
const double pinKeyGapX = 18;

/// Размер цифры на клавише.
const double pinKeyFontSize = 30;

/// Диаметр точки и зазор между ними.
const double pinDotSize = 14;
const double pinDotGap = 16;

/// Встряска при ошибке: длительность, число колебаний и размах в логических пикселях.
const Duration pinShakeDuration = Duration(milliseconds: 420);
const int pinShakeSwings = 4;
const double pinShakeAmplitude = 12;

/// Показ неверного кода (8К): смещения дрожи точек по горизонтали за [pinShakeDuration] (ease-out), точки очищаются через
/// [pinErrorClear] от начала дрожи (без движения: [pinErrorClearStill] кораллом), подпись ошибки держится [pinErrorTitleDuration],
/// подсказка появляется за [pinHintIn], уходит за [pinHintOut] (первая следующая цифра или через [pinHintDuration] от ошибки), сдвиг
/// появления [pinHintRise].
const List<double> pinShakeOffsets = [-12, 10, -8, 5, 0];
const Duration pinErrorClear = Duration(milliseconds: 550);
const Duration pinErrorClearStill = Duration(milliseconds: 300);
const Duration pinErrorTitleDuration = Duration(milliseconds: 2000);
const Duration pinHintDuration = Duration(milliseconds: 3300);
const Duration pinHintIn = Duration(milliseconds: 250);
const Duration pinHintOut = Duration(milliseconds: 300);
const double pinHintRise = 4;

/// Смещение точек на доле [t] (0…1) времени дрожи: ease-out по времени и ломаная через [pinShakeOffsets] (пять равных отрезков от 0).
double pinShakeOffsetAt(double t) {
  final u = Curves.easeOut.transform(t.clamp(0.0, 1.0));
  final seg = u * pinShakeOffsets.length;
  final i = seg.floor().clamp(0, pinShakeOffsets.length - 1);
  final from = i == 0 ? 0.0 : pinShakeOffsets[i - 1];
  return from + (pinShakeOffsets[i] - from) * (seg - i);
}

/// Предел масштаба цифр на клавишах: крупнее они не помещались бы в круг.
const double pinKeyTextMaxScale = 1.3;

/// Подпись клавиши для чтения с экрана.
String pinKeyLabel(String digit) => digit;
const String pinDeleteLabel = 'Удалить';
const String pinFaceIdLabel = 'Face ID';

/// «Введено 3 из 5» для точек.
String pinDotsLabel(int entered) => 'введено $entered из $pinLength';

/// Диаметр клавиши на экране шириной [width].
double pinKeySizeFor(double width) => math.max(
  pinKeyMinSize,
  math.min(pinKeySize, (width - 2 * pinKeySideMargin - 2 * pinKeyGapX) / 3),
);

/// Итог обработки введённого кода родителем.
enum PinPadVerdict {
  /// Код принят: экран сейчас сменится, точки остаются заполненными, ввод закрыт.
  accepted,

  /// Код отвергнут (неверный, слишком простой, не совпал): встряска, вибрация, точки очищаются.
  rejected,
}

/// Раскладка блока с жёстко заданными размерами (экран приветствия 8Е): диаметр клавиши, шаги между клавишами, размер подписи, высоты
/// подписи и точек (от верха подписи до верха точек и от верха точек до верха первого ряда), диаметр точки и шаг между точками,
/// отступ подписи и точек слева. Без неё размеры берутся от ширины, а подпись и точки по центру (экраны создания кода).
class PinPadLayout {
  const PinPadLayout({
    required this.keySize,
    required this.gapX,
    required this.gapY,
    required this.titleSize,
    required this.titleBox,
    required this.dotsBox,
    required this.dotSize,
    required this.dotGap,
    required this.headerLeft,
    this.hintTop = 0,
    this.hintSize = 14,
  });

  final double keySize;
  final double gapX;
  final double gapY;
  final double titleSize;
  final double titleBox;
  final double dotsBox;
  final double dotSize;
  final double dotGap;
  final double headerLeft;

  /// Подсказка о попытках под точками: верх от верха точек и размер текста.
  final double hintTop;
  final double hintSize;
}

/// Пять точек, клавиши 0-9, слева внизу текст [leftLabel] («Забыли код?»), справа внизу значок Face ID (пока ничего не набрано) или
/// «Удалить» (когда набрано). Когда набраны все цифры, зовёт [onComplete]; пока ответ не пришёл, ввод закрыт.
class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.onComplete,
    this.enabled = true,
    this.title,
    this.leftLabel,
    this.onLeft,
    this.showFaceId = false,
    this.faceIdEnabled = true,
    this.onFaceId,
    this.onTyping,
    this.entrance,
    this.success,
    this.layout,
    this.errorTitle,
    this.lockedTitle,
    this.errorHint,
  });

  /// Код набран (ровно [pinLength] цифр).
  final Future<PinPadVerdict> Function(String pin) onComplete;

  /// Ввод разрешён (выключен на паузе после неверных вводов и пока родитель занят).
  final bool enabled;

  /// Подпись над точками («Введите код»).
  final String? title;

  /// Текст слева внизу («Забыли код?») и его действие; без текста место пустое.
  final String? leftLabel;
  final VoidCallback? onLeft;

  /// Значок Face ID справа внизу, пока ничего не набрано; [faceIdEnabled] выключает нажатие (идёт запрос). Не зависит от [enabled]:
  /// Face ID работает и на паузе после неверных вводов.
  final bool showFaceId;
  final bool faceIdEnabled;
  final VoidCallback? onFaceId;

  /// Нажата цифра или «Удалить»: родитель убирает прежнюю ошибку.
  final VoidCallback? onTyping;

  /// Миллисекунды с момента, когда клавиатуре пора выезжать; `null` — клавиатура уже на месте. Клавиши выезжают волной.
  final ValueListenable<double?>? entrance;

  /// Миллисекунды с момента успеха; `null` — успеха нет. Точки по очереди зеленеют, клавиши уходят вниз волной, от ряда точек идёт
  /// кольцо.
  final ValueListenable<double?>? success;

  /// Жёсткая раскладка (экран приветствия); `null` — размеры от ширины. Только с ней работает новый показ ошибки (8К): точки кораллом и
  /// дрожь, подпись [errorTitle] на [pinErrorTitleDuration], подсказка [errorHint] под точками; без неё прежний (экраны создания кода).
  final PinPadLayout? layout;

  /// Подпись вместо [title] после неверного кода (на [pinErrorTitleDuration] от ошибки); `null` — подпись не меняется.
  final String? errorTitle;

  /// Подпись, пока ввод закрыт паузой («Подождите N с»): держится, пока не `null`, цвет коралловый.
  final String? lockedTitle;

  /// Подсказка под точками после ошибки (сколько попыток осталось); `null` — без подсказки. Читается при каждой сборке.
  final String? errorHint;

  @override
  State<PinPad> createState() => PinPadState();
}

class PinPadState extends State<PinPad> with TickerProviderStateMixin {
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: pinShakeDuration,
  );
  late final AnimationController _hintFade = AnimationController(
    vsync: this,
    duration: pinHintIn,
    reverseDuration: pinHintOut,
  )..addListener(() => setState(() {}));
  String _entered = '';
  bool _waiting = false;

  /// Показ ошибки (8К, только с [PinPad.layout]): точки кораллом, подпись ошибки, подсказка; таймеры гасят каждую часть.
  bool _error = false;
  bool _titleError = false;
  bool _hintShown = false;
  Timer? _clearTimer;
  Timer? _titleTimer;
  Timer? _hintTimer;

  /// Сколько цифр сейчас набрано (для тестов и для подписи точек).
  int get enteredCount => _entered.length;

  @override
  void dispose() {
    _clearTimer?.cancel();
    _titleTimer?.cancel();
    _hintTimer?.cancel();
    _hintFade.dispose();
    _shake.dispose();
    super.dispose();
  }

  bool get _canType => widget.enabled && !_waiting && _successMs == null;

  double? get _successMs => widget.success?.value;

  void _digit(String digit) {
    if (!_canType || _entered.length >= pinLength) return;
    unawaited(HapticFeedback.selectionClick());
    widget.onTyping?.call();
    _hideHint();
    setState(() => _entered += digit);
    if (_entered.length == pinLength) unawaited(_complete());
  }

  void _delete() {
    if (!_canType || _entered.isEmpty) return;
    unawaited(HapticFeedback.selectionClick());
    widget.onTyping?.call();
    setState(() => _entered = _entered.substring(0, _entered.length - 1));
  }

  Future<void> _complete() async {
    final pin = _entered;
    setState(() => _waiting = true);
    final PinPadVerdict verdict;
    try {
      verdict = await widget.onComplete(pin);
    } on Object {
      if (mounted) _reject();
      rethrow;
    }
    if (!mounted) return;
    if (verdict == PinPadVerdict.rejected) _reject();
  }

  /// Неверный код. С жёсткой раскладкой (8К): тактильная отдача, точки кораллом и дрожь (без движения: 300 мс кораллом), очистка через
  /// [pinErrorClear], подпись ошибки на [pinErrorTitleDuration], подсказка под точками на [pinHintDuration] или до первой цифры. Без неё
  /// прежнее: встряска, лёгкая вибрация и сразу очистка.
  void _reject() {
    final animate =
        moneyLoaderAnimationsEnabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (widget.layout == null) {
      unawaited(HapticFeedback.lightImpact());
      setState(() {
        _entered = '';
        _waiting = false;
      });
      if (animate) unawaited(_shake.forward(from: 0));
      return;
    }
    unawaited(HapticFeedback.heavyImpact());
    setState(() {
      _error = true;
      _waiting = true;
      _titleError = true;
      _hintShown = true;
    });
    if (animate) unawaited(_shake.forward(from: 0));
    _hintFade.forward(from: 0);
    _clearTimer?.cancel();
    _clearTimer = Timer(animate ? pinErrorClear : pinErrorClearStill, () {
      if (!mounted) return;
      setState(() {
        _entered = '';
        _error = false;
        _waiting = false;
      });
    });
    _titleTimer?.cancel();
    _titleTimer = Timer(pinErrorTitleDuration, () {
      if (mounted) setState(() => _titleError = false);
    });
    _hintTimer?.cancel();
    _hintTimer = Timer(pinHintDuration, _hideHint);
  }

  /// Подсказка уходит за [pinHintOut] (первая же следующая цифра или истёк срок).
  void _hideHint() {
    if (!_hintShown) return;
    _hintTimer?.cancel();
    _hintFade.reverse().whenComplete(() {
      if (mounted && _hintFade.isDismissed) setState(() => _hintShown = false);
    });
  }

  /// Сбрасывает набранное без встряски (родитель сам решил начать заново).
  void clear() {
    if (!mounted) return;
    setState(() {
      _entered = '';
      _waiting = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final merged = Listenable.merge([
      if (widget.entrance != null) widget.entrance!,
      if (widget.success != null) widget.success!,
    ]);
    final layout = widget.layout;
    if (layout != null) {
      return ListenableBuilder(
        listenable: merged,
        builder: (context, _) => _pad(context, layout.keySize),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 3 * pinKeySize + 2 * pinKeyGapX + 2 * pinKeySideMargin;
        final size = pinKeySizeFor(width);
        return ListenableBuilder(
          listenable: merged,
          builder: (context, _) => _pad(context, size),
        );
      },
    );
  }

  Widget _pad(BuildContext context, double size) {
    final layout = widget.layout;
    final enabled = _canType;
    final success = _successMs;
    final entrance = widget.entrance?.value;
    Widget wave(int index, Widget child) => _KeyMotion(
      index: index,
      entrance: entrance,
      success: success,
      child: child,
    );
    final digits = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
    ];
    final rows = <Widget>[];
    for (var r = 0; r < 3; r++) {
      rows.add(
        _KeyRow(
          gap: layout?.gapX ?? pinKeyGapX,
          children: [
            for (var c = 0; c < 3; c++)
              wave(
                r * 3 + c,
                _DigitKey(
                  digit: digits[r][c],
                  size: size,
                  fontSize: layout == null
                      ? pinKeyFontSize
                      : pinKeyFontSize * size / pinKeySize,
                  enabled: enabled,
                  onTap: () => _digit(digits[r][c]),
                ),
              ),
          ],
        ),
      );
    }
    final canDelete = _entered.isNotEmpty;
    rows.add(
      _KeyRow(
        gap: layout?.gapX ?? pinKeyGapX,
        children: [
          wave(
            9,
            SizedBox(
              width: size,
              height: size,
              child: widget.leftLabel == null
                  ? null
                  : _TextKey(
                      label: widget.leftLabel!,
                      onTap: widget.onLeft,
                      enabled: widget.onLeft != null && success == null,
                    ),
            ),
          ),
          wave(
            10,
            _DigitKey(
              digit: '0',
              size: size,
              fontSize: layout == null
                  ? pinKeyFontSize
                  : pinKeyFontSize * size / pinKeySize,
              enabled: enabled,
              onTap: () => _digit('0'),
            ),
          ),
          wave(
            11,
            SizedBox(
              width: size,
              height: size,
              child: canDelete
                  ? _IconKey(
                      size: size,
                      label: pinDeleteLabel,
                      enabled: enabled,
                      onTap: _delete,
                      child: const Icon(
                        Icons.backspace_outlined,
                        color: BrandColors.white,
                        size: 26,
                      ),
                    )
                  : (widget.showFaceId
                        ? _IconKey(
                            size: size,
                            label: pinFaceIdLabel,
                            enabled: widget.faceIdEnabled && success == null,
                            onTap: widget.onFaceId ?? () {},
                            child: const FaceIdIcon(
                              size: 34,
                              color: BrandColors.white,
                            ),
                          )
                        : null),
            ),
          ),
        ],
      ),
    );
    if (layout != null) {
      // жёсткая раскладка: подпись, точки и подсказка слева; места подписи и подсказки зарезервированы заранее (раскладка не прыгает
      // при смене текста), верх точек и верх клавиш там, где в эталоне
      final locked = widget.lockedTitle;
      final titleText =
          locked ?? (_titleError ? widget.errorTitle : null) ?? widget.title;
      final coral =
          locked != null || (_titleError && widget.errorTitle != null);
      final hint = widget.errorHint;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: layout.titleBox,
            child: Padding(
              padding: EdgeInsets.only(left: layout.headerLeft),
              child: Align(
                alignment: Alignment.topLeft,
                child: titleText == null
                    ? null
                    : Text(
                        titleText,
                        key: const ValueKey('pin-title'),
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: coral
                                  ? BrandColors.errorCoral
                                  : BrandColors.loginLabel,
                              fontSize: layout.titleSize,
                              fontWeight: FontWeight.w400,
                            ),
                      ),
              ),
            ),
          ),
          SizedBox(
            height: layout.dotsBox,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: layout.headerLeft,
                  top: 0,
                  child: _Dots(
                    count: _entered.length,
                    shake: _shake,
                    success: success,
                    size: layout.dotSize,
                    gap: layout.dotGap,
                    error: _error,
                    newShake: true,
                  ),
                ),
                if (_hintShown && hint != null)
                  Positioned(
                    left: layout.headerLeft,
                    top: layout.hintTop,
                    child: Semantics(
                      liveRegion: true,
                      container: true,
                      child: Opacity(
                        opacity: _hintFade.value,
                        child: Transform.translate(
                          offset: Offset(
                            0,
                            pinHintRise * (1 - _hintFade.value),
                          ),
                          child: Text(
                            hint,
                            key: const ValueKey('pin-hint'),
                            style: TextStyle(
                              fontSize: layout.hintSize,
                              color: BrandColors.errorCoral,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) SizedBox(height: layout.gapY),
            rows[i],
          ],
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              widget.title!,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: BrandColors.loginLabel,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        _Dots(count: _entered.length, shake: _shake, success: success),
        const SizedBox(height: 28),
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: pinKeyGapY),
          rows[i],
        ],
      ],
    );
  }
}

/// Доля выезда клавиши [index] на [ms] после начала волны (0…1): каждая следующая стартует на [keyWaveStep] позже, идёт
/// [keyWaveDuration].
@visibleForTesting
double keyEnterProgress(int index, double ms) {
  final start = index * keyWaveStep.inMicroseconds / 1000;
  return ((ms - start) / (keyWaveDuration.inMicroseconds / 1000)).clamp(
    0.0,
    1.0,
  );
}

/// Доля ухода клавиши [index] на [ms] после успеха: порядок обратный (последняя уходит первой), шаг [successKeyStep], длительность
/// [successKeyDuration].
@visibleForTesting
double keyExitProgress(int index, double ms) {
  final start = (11 - index) * successKeyStep.inMicroseconds / 1000;
  return ((ms - start) / (successKeyDuration.inMicroseconds / 1000)).clamp(
    0.0,
    1.0,
  );
}

/// Выезд клавиши волной ([entrance]) и уход вниз при успехе ([success]): масштаб, сдвиг и прозрачность по номеру клавиши.
class _KeyMotion extends StatelessWidget {
  const _KeyMotion({
    required this.index,
    required this.entrance,
    required this.success,
    required this.child,
  });

  final int index;
  final double? entrance;
  final double? success;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    var scale = 1.0;
    var alpha = 1.0;
    var dy = 0.0;
    final e = entrance;
    if (e != null) {
      final q = keyEnterProgress(index, e);
      scale =
          keyWaveStartScale +
          (1 - keyWaveStartScale) * Curves.easeOutBack.transform(q);
      alpha = Curves.easeOut.transform((q * 2.5).clamp(0.0, 1.0));
    }
    final s = success;
    if (s != null) {
      final q = Curves.easeInCubic.transform(keyExitProgress(index, s));
      dy = 320 * q;
      alpha *= 1 - q;
    }
    if (alpha <= 0) {
      return IgnorePointer(child: Opacity(opacity: 0, child: child));
    }
    return Transform.translate(
      offset: Offset(0, dy),
      child: Transform.scale(
        scale: scale,
        child: Opacity(opacity: alpha.clamp(0.0, 1.0), child: child),
      ),
    );
  }
}

class _KeyRow extends StatelessWidget {
  const _KeyRow({required this.children, this.gap = pinKeyGapX});

  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) SizedBox(width: gap),
        children[i],
      ],
    ],
  );
}

/// Круглая клавиша: заливка и рамка бренда, подпись для чтения с экрана.
class _KeyShell extends StatelessWidget {
  const _KeyShell({
    required this.size,
    required this.label,
    required this.enabled,
    required this.onTap,
    required this.child,
  });

  final double size;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    enabled: enabled,
    label: label,
    onTap: enabled ? onTap : null,
    excludeSemantics: true,
    child: SizedBox(
      width: size,
      height: size,
      child: Material(
        type: MaterialType.circle,
        color: BrandColors.loginCellFill,
        // Нажатие и волна обрезаются по кругу диаметром клавиши (`customBorder`), без прямоугольного слоя: при `containedInkWell`
        // без формы волна обрезалась бы по прямоугольнику поля нажатия.
        child: InkResponse(
          onTap: enabled ? onTap : null,
          containedInkWell: true,
          customBorder: const CircleBorder(),
          radius: size / 2,
          highlightShape: BoxShape.circle,
          splashColor: BrandColors.yellow.withValues(alpha: 0.35),
          highlightColor: BrandColors.yellow.withValues(alpha: 0.2),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: BrandColors.loginCellBorder),
            ),
            child: Center(
              child: Opacity(opacity: enabled ? 1 : 0.45, child: child),
            ),
          ),
        ),
      ),
    ),
  );
}

class _DigitKey extends StatelessWidget {
  const _DigitKey({
    required this.digit,
    required this.size,
    required this.enabled,
    required this.onTap,
    this.fontSize = pinKeyFontSize,
  });

  final String digit;
  final double size;
  final double fontSize;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return _KeyShell(
      size: size,
      label: pinKeyLabel(digit),
      enabled: enabled,
      onTap: onTap,
      child: MediaQuery(
        data: media.copyWith(
          textScaler: media.textScaler.clamp(
            maxScaleFactor: pinKeyTextMaxScale,
          ),
        ),
        child: Text(
          digit,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
            fontSize: fontSize,
            color: BrandColors.white,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// Круглая клавиша со значком («Удалить», Face ID); нажатие и подпись как у цифр.
class _IconKey extends StatelessWidget {
  const _IconKey({
    required this.size,
    required this.label,
    required this.enabled,
    required this.onTap,
    required this.child,
  });

  final double size;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => _KeyShell(
    size: size,
    label: label,
    enabled: enabled,
    onTap: onTap,
    child: child,
  );
}

/// Текстовая «клавиша» слева внизу («Забыли код?»): цель нажатия не меньше диаметра клавиши, подпись сжимается по ширине.
class _TextKey extends StatelessWidget {
  const _TextKey({
    required this.label,
    required this.onTap,
    required this.enabled,
  });

  final String label;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    enabled: enabled,
    label: label,
    onTap: enabled ? onTap : null,
    excludeSemantics: true,
    child: InkResponse(
      onTap: enabled ? onTap : null,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: BrandColors.loginLabel,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Пять точек; встряска сдвигает их по горизонтали, успех по очереди красит их зелёным и пускает кольцо. Для чтения с экрана одна
/// подпись «введено N из 5» (живая область).
class _Dots extends StatelessWidget {
  const _Dots({
    required this.count,
    required this.shake,
    required this.success,
    this.size = pinDotSize,
    this.gap = pinDotGap,
    this.error = false,
    this.newShake = false,
  });

  final double size;
  final double gap;

  /// Неверный код (8К): все точки кораллом (заливка и рамка).
  final bool error;

  /// Дрожь по [pinShakeOffsets] (8К) вместо прежней затухающей синусоиды.
  final bool newShake;

  final int count;
  final Animation<double> shake;
  final double? success;

  /// Зелёная ли точка [i] на [ms] после успеха.
  static bool greenAt(int i, double? ms) =>
      ms != null && ms >= i * successDotStep.inMicroseconds / 1000;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    label: pinDotsLabel(success != null ? pinLength : count),
    excludeSemantics: true,
    child: AnimatedBuilder(
      animation: shake,
      builder: (context, child) {
        final t = shake.value;
        final dx = newShake
            ? pinShakeOffsetAt(t)
            : math.sin(t * math.pi * 2 * pinShakeSwings) *
                  (1 - t) *
                  pinShakeAmplitude;
        return Transform.translate(
          key: const ValueKey('pin-dots-shake'),
          offset: Offset(dx, 0),
          child: child,
        );
      },
      child: CustomPaint(
        painter: _RingPainter(success),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < pinLength; i++) ...[
              if (i > 0) SizedBox(width: gap),
              Container(
                key: ValueKey(
                  greenAt(i, success)
                      ? 'pin-dot-green-$i'
                      : error
                      ? 'pin-dot-error-$i'
                      : (i < count ? 'pin-dot-filled-$i' : 'pin-dot-empty-$i'),
                ),
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: greenAt(i, success)
                      ? BrandColors.successGreen
                      : error
                      ? BrandColors.errorCoral
                      : (i < count
                            ? BrandColors.white
                            : BrandColors.transparent),
                  border: Border.all(
                    color: greenAt(i, success)
                        ? BrandColors.successGreen
                        : error
                        ? BrandColors.errorCoral
                        : BrandColors.white,
                    width: 1.5,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Кольцо от ряда точек при успехе кодом: расходится и гаснет за [successRingDuration].
class _RingPainter extends CustomPainter {
  const _RingPainter(this.success);

  final double? success;

  @override
  void paint(Canvas canvas, Size size) {
    final ms = success;
    if (ms == null) return;
    final q = (ms / (successRingDuration.inMicroseconds / 1000)).clamp(
      0.0,
      1.0,
    );
    if (q <= 0 || q >= 1) return;
    final radius =
        size.width /
        2 *
        (1 + (successRingScaleEnd - 1) * Curves.easeOut.transform(q));
    canvas.drawCircle(
      size.center(Offset.zero),
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = BrandColors.successGreen.withValues(alpha: 0.6 * (1 - q)),
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.success != success;
}
