import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';

import '../../../../app/brand/brand_motion.dart';
import '../../../../app/brand/collapse_timeline.dart';
import '../../../../app/brand/glow_backdrop.dart';
import '../../../../app/brand/hero_stage.dart';
import '../../../../app/brand/niysa_logo.dart';
import '../../../../app/capped_scale.dart';
import '../../../../app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import '../../../../app/theme.dart';
import '../../bloc/auth_cubit.dart';
import '../../bloc/auth_state.dart';
import '../../domain/greeting.dart';
import '../../domain/pin_attempts.dart';
import '../auth_messages.dart';
import '../pin_pad.dart';
import 'greeting_line.dart';
import '../splash_screen.dart' show SplashGate;
import 'intro_gate.dart';
import 'intro_geometry.dart';
import 'intro_painter.dart';

// Слой приветствия и разблокировки (этап 8Б). Стоит над навигатором (`MaterialApp.router(builder:)`), поэтому между экраном кода,
// успехом и схлопыванием в карточку «Обзора» нет склейки маршрутов. Экран разблокировки (`AuthLocked`) и есть приветствие: значок «Ni»,
// слова по времени суток, свечения фона, клавиатура. Face ID стартует сам, когда приветствие показано и сцена активна (один раз за
// блокировку). После успеха: эффект успеха, пауза, схлопывание «экран, полоса, карточка». Первый вход (после создания кода и
// предложения Face ID) показывает то же приветствие «Добро пожаловать» и то же схлопывание. Пока слой непрозрачен, «Обзор» под ним
// скрыт от касаний и от чтения с экрана.

/// Ключи для тестов и для охраны: корень слоя и его части.
const Key introLayerKey = Key('intro-layer');
const Key introKeyboardKey = Key('intro-keyboard');
const Key introWordsKey = Key('intro-words');
const Key introBadgeKey = Key('intro-badge');

enum IntroStage { off, greeting, success, waiting, collapse }

enum IntroKind { unlock, first }

/// Слой по умолчанию считает сцену активной, если жизненный цикл неизвестен или `resumed`.
bool defaultSceneActive() {
  final state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed;
}

class IntroLayer extends StatefulWidget {
  const IntroLayer({
    super.key,
    required this.auth,
    required this.gate,
    required this.child,
    this.sceneActive = defaultSceneActive,
    this.splash,
  });

  final AuthCubit auth;
  final IntroGate gate;
  final Widget child;

  /// Сцена активна: Face ID запрашивается только тогда.
  final bool Function() sceneActive;

  /// Заставка холодного старта: приветствие начинает показ (t = 0) только когда она закончилась; без неё (`null`) сразу.
  final SplashGate? splash;

  @override
  State<IntroLayer> createState() => IntroLayerState();
}

class IntroLayerState extends State<IntroLayer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_tick);

  final ValueNotifier<Duration> _clock = ValueNotifier<Duration>(Duration.zero);
  final IntroPaintState _paint = IntroPaintState();
  final ValueNotifier<double?> _entrance = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _success = ValueNotifier<double?>(null);
  StreamSubscription<AuthState>? _subscription;
  Timer? _pauseTimer;

  IntroStage _stage = IntroStage.off;
  IntroKind _kind = IntroKind.unlock;
  Duration _stageAt = Duration.zero;
  Duration _greetingAt = Duration.zero;
  Duration? _keyboardAt;
  AuthLocked _lock = const AuthLocked();
  bool _autoTried = false;

  /// Успех пришёл раньше конца показа приветствия: эффект успеха и схлопывание ждут его конца.
  bool _successPending = false;

  /// Экран блокировки пришёл, пока шла заставка: приветствие начнётся, когда она закончится.
  bool _splashPending = false;
  bool _sawBusy = false;
  bool _faceUnlock = false;
  String? _hint;
  String? _errorTitle;
  bool _confirmForgot = false;
  int _secondsLeft = 0;
  CollapseTimeline? _timeline;
  Duration _collapseAt = Duration.zero;
  bool _motion = false;

  /// Движение выключено системой («Уменьшить движение»), а анимации приложения включены: вместо хореографии плавная смена за
  /// [reducedMotionFade]. В тестах без анимаций (`moneyLoaderAnimationsEnabled == false`) слой уходит сразу.
  bool _reduced = false;
  double _reducedFade = 1;
  DayPart _dayPart = DayPart.morning;
  String? _name;
  Size _size = Size.zero;
  EdgeInsets _safe = EdgeInsets.zero;

  /// Текущая стадия (для тестов).
  IntroStage get stage => _stage;
  IntroKind get kind => _kind;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = widget.auth.stream.listen(_onState);
    widget.splash?.addListener(_onSplash);
    // Карточка приняла форму с SH (`reveal` от нуля) и держит её до конца схлопывания, в том числе после конца свечения по краю
    // (`bloom` уже `null`, карточка рисует обычный фон): иначе слой рисовал бы непрозрачную форму поверх её содержимого (8Л).
    _paint.cardOwnsForm = () {
      final reveal = widget.gate.stage.reveal.value;
      return reveal != null &&
          reveal >= 0 &&
          widget.gate.stage.cardKey.currentContext != null;
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onState(widget.auth.state);
    });
    _onState(widget.auth.state, initial: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion =
        moneyLoaderAnimationsEnabled &&
        !MediaQuery.disableAnimationsOf(context);
    _reduced =
        moneyLoaderAnimationsEnabled && MediaQuery.disableAnimationsOf(context);
    _size = MediaQuery.sizeOf(context);
    _safe = MediaQuery.paddingOf(context);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    widget.splash?.removeListener(_onSplash);
    _pauseTimer?.cancel();
    _ticker.dispose();
    _clock.dispose();
    _entrance.dispose();
    _success.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _maybeAutoFaceId();
  }

  Duration get _now => _clock.value;

  // ---- События сессии

  void _onState(AuthState state, {bool initial = false}) {
    if (!mounted && !initial) return;
    if (state is AuthLocked) {
      // холодный старт: пока играет заставка, приветствие не стартует (и не закрывает её); начнётся, когда заставка закончится
      final splash = widget.splash;
      if (_stage == IntroStage.off && splash != null && !splash.done) {
        _lock = state;
        _splashPending = true;
        return;
      }
      final restart =
          _stage == IntroStage.off ||
          _kind != IntroKind.unlock ||
          _stage != IntroStage.greeting;
      _lock = state;
      if (restart) _enter(IntroKind.unlock);
      _afterLockChange();
      _syncPause();
      _schedule();
      return;
    }
    if (_stage == IntroStage.off) {
      if (widget.auth.hasWelcome &&
          (state is AuthConnecting || state is AuthAuthenticated)) {
        _enter(IntroKind.first);
        _schedule();
      }
      return;
    }
    if (_kind == IntroKind.unlock &&
        _stage == IntroStage.greeting &&
        (state is AuthConnecting || state is AuthAuthenticated)) {
      // Показ приветствия не зависит от Face ID; успех раньше конца показа ждёт его конца, чтобы эмблема и слова были видны.
      if (_timed && !_showDone) {
        _successPending = true;
      } else {
        _startSuccess();
      }
      _schedule();
      return;
    }
    if (state is AuthAuthenticated) {
      _advance();
      _schedule();
      return;
    }
    if (state is! AuthConnecting) {
      // профиль не загрузился, сессия кончилась, выход и т. п.: слой уходит, дальше решает маршрут
      _abort();
      _schedule();
    }
  }

  /// Заставка закончилась: если экран блокировки уже ждал, приветствие начинает показ.
  void _onSplash() {
    if (!_splashPending || !(widget.splash?.done ?? true)) return;
    _splashPending = false;
    final state = widget.auth.state;
    if (state is AuthLocked) _onState(state);
  }

  /// Есть часы (ticker): движение или «Уменьшить движение»; без них (тесты без анимаций) всё по событиям.
  bool get _timed => _motion || _reduced;

  /// Показ приветствия закончен: эмблема появилась и все буквы обеих строк.
  bool get _showDone {
    final lines = _lines();
    final end = greetingLettersEnd(
      lines.first.runes.length,
      lines.second?.runes.length ?? 0,
    );
    return _now - _greetingAt >=
        (end > emblemInDuration ? end : emblemInDuration);
  }

  /// Время от начала показа приветствия (для тестов): не сбрасывается Face ID, клавиатурой и системным диалогом.
  @visibleForTesting
  Duration get greetingElapsed => _now - _greetingAt;

  void _afterLockChange() {
    final lock = _lock;
    if (!lock.faceId) _raiseKeyboard();
    // запрос Face ID кончился неудачей или отменой: поднимается клавиатура
    if (_sawBusy && !lock.busy) _raiseKeyboard();
    if (lock.busy) _sawBusy = true;
    _faceUnlock = lock.busy;
    _maybeAutoFaceId();
  }

  void _raiseKeyboard() {
    _keyboardAt ??= _now;
    _entrance.value = _motion ? 0 : null;
  }

  void _maybeAutoFaceId() {
    if (_stage != IntroStage.greeting ||
        _kind != IntroKind.unlock ||
        _autoTried ||
        !_lock.faceId ||
        _lock.busy ||
        !widget.sceneActive()) {
      return;
    }
    // Запрос уходит параллельно показу, не раньше [faceIdRequestDelay] после его начала: системное окно не прячет первые кадры.
    if (_timed && _now - _greetingAt < faceIdRequestDelay) return;
    _autoTried = true;
    if (_timed) {
      unawaited(widget.auth.unlockWithFaceId());
      return;
    }
    // без часов: после первого кадра приветствия окно Face ID встаёт поверх уже показанного слоя
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _stage == IntroStage.greeting) {
        unawaited(widget.auth.unlockWithFaceId());
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  // ---- Стадии

  void _enter(IntroKind kind) {
    _resetStage();
    // часы начинаются с нуля вместе с тикером: после схлопывания тикер остановлен, и прежнее значение часов относилось бы к прошлому
    // показу (приветствие на тёплом возврате было бы «в прошлом» и не показывалось)
    if (!_ticker.isActive) _clock.value = Duration.zero;
    _successPending = false;
    _kind = kind;
    _stage = IntroStage.greeting;
    _greetingAt = _now;
    _stageAt = _now;
    _autoTried = false;
    _sawBusy = false;
    _faceUnlock = false;
    _hint = null;
    _errorTitle = null;
    _confirmForgot = false;
    _keyboardAt = null;
    _name = widget.auth.greetingName;
    _dayPart = dayPartOf(() => widget.auth.now);
    widget.gate.covers.value = true;
    widget.gate.stage.reveal.value = -1;
    widget.gate.stage.landing.value = null;
    widget.gate.stage.bloom.value = null;
    _paint
      ..collapsing = false
      ..faceRingMs = null
      ..glowGain = 1;
    _paint.frame.reset();
    _success.value = null;
    if (kind == IntroKind.unlock && _lock.faceId == false) _raiseKeyboard();
    if (_timed && !_ticker.isActive) unawaited(_ticker.start());
  }

  void _resetStage() {
    _timeline = null;
    _pauseTimer?.cancel();
    _pauseTimer = null;
  }

  void _startSuccess() {
    _faceUnlockFinal = _faceUnlock;
    _autoTried = true;
    _stage = IntroStage.success;
    _stageAt = _now;
    if (!_motion) {
      _toWaiting();
      return;
    }
    if (_keyboardAt != null || !_faceUnlockFinal) {
      _success.value = 0;
    }
    if (_faceUnlockFinal) _paint.faceRingMs = 0;
    unawaited(HapticFeedback.lightImpact());
  }

  bool _faceUnlockFinal = false;

  /// Миллисекунды от начала схлопывания по часам слоя (для тестов).
  @visibleForTesting
  double get collapseMs => (_now - _collapseAt).inMicroseconds / 1000;

  /// Усиление свечений слоя сейчас (для тестов).
  @visibleForTesting
  double get glowGain => _paint.glowGain;

  void _toWaiting() {
    _stage = IntroStage.waiting;
    _stageAt = _now;
    _advance();
  }

  /// Продвигает стадии, которым хватает времени и данных.
  void _advance() {
    switch (_stage) {
      case IntroStage.greeting:
        _maybeAutoFaceId();
        if (_kind == IntroKind.unlock && _successPending && _showDone) {
          _successPending = false;
          _startSuccess();
          return;
        }
        if (_kind == IntroKind.first) {
          final lines = _lines();
          final done =
              !_motion ||
              _now - _greetingAt >=
                  greetingLettersEnd(
                        lines.first.runes.length,
                        lines.second?.runes.length ?? 0,
                      ) +
                      firstGreetingHold;
          if (done) _toWaiting();
        }
      case IntroStage.success:
        if (_now - _stageAt >= successGlowDuration + successPause) _toWaiting();
      case IntroStage.waiting:
        final authed = widget.auth.state is AuthAuthenticated;
        final waited = _now - _stageAt >= introDataWaitMax;
        if (authed && (!_motion || widget.gate.ready.value || waited)) {
          _startCollapse();
        }
      case IntroStage.collapse:
      case IntroStage.off:
        break;
    }
  }

  void _startCollapse() {
    if (widget.auth.hasWelcome) widget.auth.takeWelcome();
    if (_reduced) {
      // плавная смена вместо хореографии: «Обзор» открывается сразу, слой тает за [reducedMotionFade]
      _stage = IntroStage.collapse;
      _collapseAt = _now;
      _reducedFade = 1;
      widget.gate.covers.value = false;
      widget.gate.stage.reveal.value = null;
      widget.gate.stage.landing.value = null;
      widget.gate.stage.bloom.value = null;
      if (!_ticker.isActive) unawaited(_ticker.start());
      return;
    }
    if (!_motion) {
      _finish();
      return;
    }
    _stage = IntroStage.collapse;
    _collapseAt = _now;
    _paint.collapsing = true;
    _paint.frame.reset();
    _timeline = null;
    // первый кадр схлопывания считается сразу: иначе в кадре, где слой уже «в схлопывании», у него был бы пустой прямоугольник формы
    _tickCollapse(_now);
  }

  void _finish() {
    _stage = IntroStage.off;
    _reducedFade = 1;
    _timeline = null;
    _successPending = false;
    _paint
      ..collapsing = false
      ..faceRingMs = null;
    _success.value = null;
    _entrance.value = null;
    _keyboardAt = null;
    widget.gate.covers.value = false;
    widget.gate.stage.bloom.value = null;
    widget.gate.stage.landing.value = null;
    widget.gate.stage.reveal.value = null;
    _pauseTimer?.cancel();
    _ticker.stop();
  }

  void _abort() {
    if (_stage == IntroStage.off) return;
    _finish();
  }

  // ---- Время

  void _tick(Duration elapsed) {
    _clock.value = elapsed;
    final now = elapsed;
    // Свечения не гаснут: при успехе их непрозрачность растёт в [glowSuccessGain] раз за [successGlowDuration], потом схлопывание
    // везёт их в карточку (усиление возвращается к 1 на расцвете), во время схлопывания усиление не трогаем.
    if (_stage == IntroStage.success || _stage == IntroStage.waiting) {
      final q =
          (now - _stageAt).inMicroseconds / successGlowDuration.inMicroseconds;
      _paint.glowGain = glowGainAt(_stage == IntroStage.waiting ? 1 : q);
      final ms = (now - _stageAt).inMicroseconds / 1000;
      if (_success.value != null) _success.value = ms;
      if (_paint.faceRingMs != null) _paint.faceRingMs = ms;
    }
    final kb = _keyboardAt;
    if (kb != null && _entrance.value != null) {
      _entrance.value = (now - kb).inMicroseconds / 1000;
    }
    if (_stage == IntroStage.collapse && _reduced) {
      final q =
          (now - _collapseAt).inMicroseconds / reducedMotionFade.inMicroseconds;
      _reducedFade = 1 - q.clamp(0.0, 1.0);
      if (q >= 1) {
        _finish();
        if (mounted) setState(() {});
        return;
      }
    } else if (_stage == IntroStage.collapse) {
      _tickCollapse(now);
    } else {
      _advance();
    }
    if (mounted) setState(() {});
  }

  void _tickCollapse(Duration now) {
    final stage = widget.gate.stage;
    final root = context.findRenderObject();
    final screen = Offset.zero & _size;
    Rect? card;
    if (root != null) card = HeroStage.rectOf(stage.cardKey, root);
    // размеры карточки берут у настоящего виджета каждый кадр; запасной прямоугольник только до его первого кадра
    card ??= Rect.fromLTWH(
      16,
      _safe.top + 90,
      _size.width - 32,
      collapseCardHeight,
    );
    final previous = _timeline;
    if (previous == null ||
        previous.card != card ||
        previous.screen != screen) {
      _timeline = CollapseTimeline(screen: screen, card: card);
    }
    final ms = (now - _collapseAt).inMicroseconds / 1000;
    final frame = _paint.frame;
    _timeline!.frameAt(ms, frame);
    _paint.screen = screen;
    // сигналы «Обзору» и карточке: с SH форму рисует карточка (её содержимое лежит поверх), «Обзор» открывается от SH
    if (frame.blooming) {
      if (widget.gate.covers.value) widget.gate.covers.value = false;
      stage.reveal.value = frame.openSeconds;
      stage.bloom.value = ms < CollapseMoments.edgeEnd
          ? BloomPaint(
              rect: frame.background,
              radius: frame.backgroundRadius,
              glowGain:
                  _paint.glowGain + (1 - _paint.glowGain) * frame.glowDecay,
              edge: frame.edge,
            )
          : null;
    }
    stage.landing.value = frame.barSeconds >= 0 ? frame.barSeconds : null;
    if (frame.isDone) _finish();
  }

  void _schedule() {
    if (!mounted) return;
    if (_stage == IntroStage.off) {
      if (_ticker.isActive) _ticker.stop();
    } else if ((_motion ||
            (_reduced &&
                (_stage == IntroStage.collapse ||
                    _stage == IntroStage.greeting))) &&
        !_ticker.isActive) {
      unawaited(_ticker.start());
    }
    // в тестах и при «Уменьшить движение» часов нет: стадии продвигаются событиями
    if (!_motion) _advance();
    setState(() {});
  }

  // ---- Пауза после неверных вводов

  void _syncPause() {
    final until = _lock.pausedUntil;
    if (until == null) {
      _pauseTimer?.cancel();
      _pauseTimer = null;
      _secondsLeft = 0;
      return;
    }
    _recount(until);
    _pauseTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      final u = _lock.pausedUntil;
      if (u == null || !mounted) return;
      setState(() => _recount(u));
    });
  }

  void _recount(DateTime until) {
    final ms = until.difference(widget.auth.now).inMilliseconds;
    _secondsLeft = ms <= 0 ? 0 : (ms / 1000).ceil();
    if (_secondsLeft == 0) scheduleMicrotask(widget.auth.pauseElapsed);
  }

  // ---- Ввод кода

  Future<PinPadVerdict> _complete(String pin) async {
    final check = await widget.auth.submitPin(pin);
    if (!mounted) return PinPadVerdict.accepted;
    switch (check) {
      case PinCheck.correct:
      case PinCheck.wiped:
        return PinPadVerdict.accepted;
      case PinCheck.wrong:
        // неверный код: подпись «Неверный код», под точками «Осталось N попыток» (счётчик берётся из состояния, которое Cubit уже
        // обновил), на пятой ошибке пауза с подписью «Подождите N с» вместо подсказки
        final state = widget.auth.state;
        final failures = state is AuthLocked ? state.failures : 0;
        final paused = state is AuthLocked && state.pausedUntil != null;
        final seconds = paused
            ? math.max(
                1,
                (state.pausedUntil!.difference(widget.auth.now).inMilliseconds /
                        1000)
                    .ceil(),
              )
            : 0;
        setState(() {
          _errorTitle = pinWrongText;
          _hint = pinAttemptsHint(failures, paused: paused);
        });
        unawaited(
          SemanticsService.sendAnnouncement(
            View.of(context),
            pinWrongAnnouncement(
              failures,
              paused: paused,
              pauseSeconds: seconds,
            ),
            TextDirection.ltr,
          ),
        );
        return PinPadVerdict.rejected;
      case PinCheck.storageError:
        // не записалось в хранилище: подписи ошибки нет, причина в строке под точками
        setState(() {
          _errorTitle = null;
          _hint = pinStorageErrorText;
        });
        return PinPadVerdict.rejected;
      case PinCheck.paused:
      case PinCheck.ignored:
        return PinPadVerdict.rejected;
    }
  }

  void _onFaceIdButton() {
    unawaited(widget.auth.unlockWithFaceId());
  }

  // ---- Рисование

  @override
  Widget build(BuildContext context) {
    final on = _stage != IntroStage.off;
    final blooming = _stage == IntroStage.collapse && _paint.frame.blooming;
    final underlay = IntroScope(
      stage: widget.gate.stage,
      child: ExcludeSemantics(
        excluding: on && !blooming,
        child: IgnorePointer(ignoring: on, child: widget.child),
      ),
    );
    if (!on) return underlay;
    return Stack(
      fit: StackFit.expand,
      children: [
        underlay,
        Positioned.fill(child: _overlay(context)),
      ],
    );
  }

  Widget _overlay(BuildContext context) {
    final frame = _paint.frame;
    final collapsing = _stage == IntroStage.collapse;
    final fade =
        _kind == IntroKind.first && _motion && _stage == IntroStage.greeting
        ? (_now - _greetingAt).inMicroseconds / greetingEntryFade.inMicroseconds
        : 1.0;
    final reducedFade = collapsing && _reduced ? _reducedFade : 1.0;
    return Material(
      type: MaterialType.transparency,
      child: Opacity(
        opacity: (fade * reducedFade).clamp(0.0, 1.0),
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          child: Stack(
            key: introLayerKey,
            fit: StackFit.expand,
            children: [
              // фон, свечения, осколок и всё, что рисуется поверх «Обзора»
              ExcludeSemantics(
                child: CustomPaint(
                  painter: IntroPainter(_paint, repaint: _clock),
                  size: Size.infinite,
                ),
              ),
              // слова и эмблема уходят от начала схлопывания и ещё видны над формой после SH, пока не погаснут
              if (!(collapsing &&
                  frame.wordsAlpha <= 0 &&
                  frame.badgeAlpha <= 0))
                ..._content(context, collapsing ? frame : null),
              if (_confirmForgot) _forgotConfirm(context),
            ],
          ),
        ),
      ),
    );
  }

  ({String first, String? second}) _lines() {
    final lines = _kind == IntroKind.first
        ? welcomeLines(_name)
        : greetingLines(_dayPart, _name);
    return (first: lines.first, second: lines.second);
  }

  /// Геометрия экрана приветствия для текущего размера: эмблема, слова (имя сжимается или переносится по ширине) и верх клавиатуры.
  IntroGeometry _geometry(BuildContext context, TextStyle line2Style) {
    final capped = math.min(1.3, MediaQuery.textScalerOf(context).scale(1));
    final base = IntroGeometry.of(
      _size,
      textScale: capped,
      safeTop: _safe.top,
      safeBottom: _safe.bottom,
    );
    final second = _lines().second;
    if (second == null) return base;
    final fit = fitName(
      second,
      line2Style.copyWith(fontSize: base.line2Size),
      base.textWidth,
      textScaler: TextScaler.linear(capped),
    );
    return IntroGeometry.of(
      _size,
      textScale: capped,
      line2Size: fit.fontSize,
      line2Lines: fit.lines,
      safeTop: _safe.top,
      safeBottom: _safe.bottom,
    );
  }

  List<Widget> _content(BuildContext context, CollapseFrame? collapse) {
    final lines = _lines();
    final announcement = [lines.first, ?lines.second].join(' ');
    final elapsed = _now - _greetingAt;
    final theme = Theme.of(context).textTheme.displaySmall!;
    final line1Style = theme.copyWith(
      fontWeight: FontWeight.w400,
      height: greetingLine1Height,
      color: BrandColors.white,
      letterSpacing: 0,
    );
    final line2Style = theme.copyWith(
      fontWeight: FontWeight.w600,
      height: greetingLine2Height,
      color: BrandColors.white,
    );
    final geo = _geometry(context, line2Style);
    final second = lines.second;
    final fit = second == null
        ? null
        : fitName(
            second,
            line2Style.copyWith(fontSize: IntroGeometry.of(_size).line2Size),
            geo.textWidth,
            textScaler: TextScaler.linear(
              math.min(1.3, MediaQuery.textScalerOf(context).scale(1)),
            ),
          );

    // Без движения всё на месте сразу; «Уменьшить движение» — одно плавное появление [reducedMotionFade]; с движением — побуквенно
    // (слова) и масштаб с размытием (эмблема).
    final plainFade = _reduced && _stage == IntroStage.greeting
        ? (elapsed.inMicroseconds / reducedMotionFade.inMicroseconds).clamp(
            0.0,
            1.0,
          )
        : 1.0;
    final letters = _motion ? elapsed : null;
    final emblem = _motion
        ? emblemAt(elapsed)
        : (alpha: plainFade, scale: 1.0, blur: 0.0);

    final rise = collapse?.wordsRise ?? 0;
    final wordsFade = collapse?.wordsAlpha ?? 1;
    final badgeScale = (collapse?.badgeScale ?? 1) * emblem.scale;
    final badgeAlpha = (collapse?.badgeAlpha ?? 1) * emblem.alpha;

    Widget emblemBox = Container(
      key: introBadgeKey,
      width: geo.emblem.width,
      height: geo.emblem.height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: BrandColors.white.withValues(alpha: emblemFillAlpha),
        borderRadius: BorderRadius.circular(geo.emblemCorner),
        border: Border.all(
          color: BrandColors.white.withValues(alpha: emblemBorderAlpha),
          width: emblemBorderWidth,
        ),
      ),
      child: NiysaMonogram(width: geo.emblem.width * emblemMonogramFactor),
    );
    // одно размытие на всю эмблему (не на каждый элемент) и только пока оно заметно
    if (emblem.blur > 0.05) {
      emblemBox = ImageFiltered(
        imageFilter: ImageFilter.blur(
          sigmaX: emblem.blur,
          sigmaY: emblem.blur,
          tileMode: TileMode.decal,
        ),
        child: emblemBox,
      );
    }

    final showKeyboard =
        _kind == IntroKind.unlock && _keyboardAt != null && collapse == null;
    return [
      Positioned(
        left: geo.emblem.left,
        top: geo.emblem.top,
        child: Opacity(
          opacity: badgeAlpha.clamp(0.0, 1.0),
          child: Transform.scale(scale: badgeScale, child: emblemBox),
        ),
      ),
      Positioned(
        left: geo.left,
        top: geo.line1Top,
        width: geo.textWidth,
        child: Semantics(
          container: true,
          header: true,
          label: announcement,
          excludeSemantics: true,
          child: Opacity(
            opacity: (plainFade * wordsFade).clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, -rise),
              child: CappedScale(
                maxScale: 1.3,
                child: Column(
                  key: introWordsKey,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GreetingLine(
                      text: lines.first,
                      style: line1Style.copyWith(fontSize: geo.line1Size),
                      line: 0,
                      elapsed: letters,
                    ),
                    if (second != null)
                      GreetingLine(
                        text: second,
                        style: line2Style.copyWith(
                          fontSize: geo.line2Size,
                          letterSpacing: -0.01 * geo.line2Size,
                        ),
                        line: 1,
                        maxLines: fit?.lines ?? 1,
                        elapsed: letters,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      if (showKeyboard) ..._keyboard(context, geo),
    ];
  }

  List<Widget> _keyboard(BuildContext context, IntroGeometry geo) {
    final lock = _lock;
    final paused = lock.pausedUntil != null;
    // Блок позиционируется долями высоты СВЕРХУ (как в эталоне), а не прижат к низу; размеры его по min(ширина / 390, высота / 844).
    // Сжимается он, только если не помещается до нижней безопасной зоны (сначала вертикальный зазор, потом клавиши): это уже учтено в
    // [IntroGeometry]. Подпись и подсказка о попытках занимают заранее зарезервированные места: раскладка при ошибке не двигается.
    return [
      Positioned(
        key: const ValueKey('intro-pad'),
        left: 0,
        right: 0,
        top: geo.padTitleTop,
        child: Column(
          key: introKeyboardKey,
          mainAxisSize: MainAxisSize.min,
          children: [
            PinPad(
              title: pinEnterTitle,
              errorTitle: _errorTitle,
              lockedTitle: paused ? pinPauseWaitText(_secondsLeft) : null,
              errorHint: _hint,
              enabled: !paused && !lock.busy,
              entrance: _entrance,
              success: _success,
              layout: PinPadLayout(
                keySize: geo.padKeySize,
                gapX: geo.padKeyGapX,
                gapY: geo.padKeyGapY,
                titleSize: geo.padTitleSize,
                titleBox: geo.padDotsTop - geo.padTitleTop,
                dotsBox: geo.padKeysTop - geo.padDotsTop,
                dotSize: geo.padDotSize,
                dotGap: geo.padDotGap,
                headerLeft: geo.left,
                hintTop: geo.padHintTop - geo.padDotsTop,
                hintSize: geo.padHintSize,
              ),
              leftLabel: pinForgotLabel,
              onLeft: lock.busy
                  ? null
                  : () => setState(() => _confirmForgot = true),
              showFaceId: lock.faceId,
              faceIdEnabled: !lock.busy,
              onFaceId: _onFaceIdButton,
              onComplete: _complete,
            ),
          ],
        ),
      ),
    ];
  }

  /// Подтверждение «Забыли код?» рисуется в самом слое: диалог навигатора лежал бы под слоем и не был бы виден.
  Widget _forgotConfirm(BuildContext context) {
    final theme = Theme.of(context);
    return Positioned.fill(
      child: Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        namesRoute: true,
        label: pinForgotTitle,
        child: ColoredBox(
          color: BrandColors.scrim,
          child: Center(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 32),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: BrandColors.loginCard,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: BrandColors.white.withValues(alpha: 0.18),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    pinForgotTitle,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: BrandColors.loginLabel,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    pinForgotBody,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: BrandColors.loginMuted,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => setState(() => _confirmForgot = false),
                        child: const Text(
                          pinForgotCancel,
                          style: TextStyle(color: BrandColors.loginLabel),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() => _confirmForgot = false);
                          unawaited(widget.auth.forgotPin());
                        },
                        child: const Text(
                          pinForgotConfirm,
                          style: TextStyle(color: BrandColors.yellow),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Ширина логотипа карточки в запасной геометрии схлопывания (когда карточки «Обзора» ещё нет).
