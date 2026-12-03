import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../../auth/domain/pin_attempts.dart';
import '../../auth/domain/pin_rules.dart';
import '../../auth/ui/auth_messages.dart';
import '../../auth/ui/pin_frame.dart';
import '../../auth/ui/pin_pad.dart';
import 'settings_messages.dart';

/// Шаги смены кода.
enum ChangePinStep { current, fresh, repeat }

/// Смена кода входа в настройках: текущий код, новый, повтор нового. Экран в том же фирменном виде, что создание кода при первом
/// входе. Текущий код считается теми же попытками, что на экране блокировки (пять неверных подряд — пауза, десять — стирание данных
/// входа и ввод кода активации); новый код держится только в этом экране, пока его повторяют, и в состояние не попадает.
/// Закрытие экрана ([ChangePinScreen] снят с дерева) отменяет подтверждение текущего кода.
class ChangePinScreen extends StatefulWidget {
  const ChangePinScreen({super.key});

  @override
  State<ChangePinScreen> createState() => _ChangePinScreenState();
}

class _ChangePinScreenState extends State<ChangePinScreen> {
  ChangePinStep _step = ChangePinStep.current;
  String? _fresh;
  String? _error;
  Timer? _ticker;
  DateTime? _pausedUntil;
  late final AuthCubit _auth = context.read<AuthCubit>();

  @override
  void initState() {
    super.initState();
    // Пауза после неверных вводов могла начаться на экране блокировки: ввод закрыт, пока она идёт.
    _syncPause();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _auth.cancelPinChange();
    super.dispose();
  }

  void _syncPause() {
    final until = _auth.pinPausedUntil;
    _ticker?.cancel();
    _ticker = null;
    _pausedUntil = until;
    if (until == null) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final left = _pausedUntil?.difference(_auth.now);
      if (left == null || left <= Duration.zero) {
        _ticker?.cancel();
        _ticker = null;
        setState(() {
          _pausedUntil = null;
          _error = null;
        });
      } else {
        setState(() {});
      }
    });
  }

  int get _pauseSeconds {
    final left = _pausedUntil?.difference(_auth.now);
    if (left == null || left <= Duration.zero) return 0;
    return (left.inMilliseconds + 999) ~/ 1000;
  }

  void _goTo(ChangePinStep step) => setState(() {
    _step = step;
    _error = null;
  });

  Future<PinPadVerdict> _complete(String pin) async {
    switch (_step) {
      case ChangePinStep.current:
        return _checkCurrent(pin);
      case ChangePinStep.fresh:
        if (checkNewPin(pin) != null) {
          setState(() => _error = pinTooSimpleText);
          return PinPadVerdict.rejected;
        }
        _fresh = pin;
        _goTo(ChangePinStep.repeat);
        return PinPadVerdict.accepted;
      case ChangePinStep.repeat:
        return _saveRepeated(pin);
    }
  }

  Future<PinPadVerdict> _checkCurrent(String pin) async {
    final result = await _auth.checkCurrentPin(pin);
    if (!mounted) return PinPadVerdict.rejected;
    switch (result) {
      case PinCheck.correct:
        _goTo(ChangePinStep.fresh);
        return PinPadVerdict.accepted;
      case PinCheck.wrong:
        _syncPause();
        setState(
          () => _error = pinWrongAnnouncement(
            _auth.pinFailures,
            paused: _pausedUntil != null,
            pauseSeconds: _pauseSeconds,
          ),
        );
        return PinPadVerdict.rejected;
      case PinCheck.paused:
        _syncPause();
        setState(() => _error = null);
        return PinPadVerdict.rejected;
      case PinCheck.storageError:
        setState(() => _error = pinStorageErrorText);
        return PinPadVerdict.rejected;
      case PinCheck.wiped:
      case PinCheck.ignored:
        // после десятого неверного ввода данные стёрты, роутер уже ведёт на ввод кода активации
        return PinPadVerdict.rejected;
    }
  }

  Future<PinPadVerdict> _saveRepeated(String pin) async {
    final fresh = _fresh;
    if (fresh == null || pin != fresh) {
      _fresh = null;
      setState(() {
        _step = ChangePinStep.fresh;
        _error = pinMismatchText;
      });
      return PinPadVerdict.rejected;
    }
    final outcome = await _auth.saveChangedPin(fresh);
    if (!mounted) return PinPadVerdict.rejected;
    switch (outcome) {
      case ChangePinOutcome.saved:
        _fresh = null;
        context.pop(true);
        return PinPadVerdict.accepted;
      case ChangePinOutcome.storageFailed:
        setState(() => _error = pinStorageErrorText);
        return PinPadVerdict.rejected;
      case ChangePinOutcome.tooSimple:
        _fresh = null;
        setState(() {
          _step = ChangePinStep.fresh;
          _error = pinTooSimpleText;
        });
        return PinPadVerdict.rejected;
      case ChangePinOutcome.ignored:
        // подтверждение текущего кода пропало (блокировка по пути): начинаем с него
        _fresh = null;
        _goTo(ChangePinStep.current);
        return PinPadVerdict.rejected;
    }
  }

  @override
  Widget build(BuildContext context) {
    final (title, hint) = switch (_step) {
      ChangePinStep.current => (changePinCurrentTitle, changePinCurrentHint),
      ChangePinStep.fresh => (changePinNewTitle, changePinNewHint),
      ChangePinStep.repeat => (changePinRepeatTitle, changePinRepeatHint),
    };
    final paused = _step == ChangePinStep.current && _pauseSeconds > 0;
    return PinFrame(
      title: title,
      hint: hint,
      messages: [
        if (paused)
          PinMessage(pinPauseText(_pauseSeconds))
        else if (_error != null)
          PinMessage(_error!),
      ],
      body: PinPad(
        key: ValueKey(_step),
        enabled: !paused,
        onTyping: () {
          if (_error != null) setState(() => _error = null);
        },
        onComplete: _complete,
      ),
      footer: _CancelButton(onTap: () => context.pop(false)),
    );
  }
}

class _CancelButton extends StatelessWidget {
  const _CancelButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: changePinCancelSemantics,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: const Key('change-pin-cancel'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(controlRadius),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            child: Text(
              changePinCancel,
              style: PinFrame.theme().textTheme.titleMedium?.copyWith(
                color: BrandColors.loginLabel,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
