import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/brand/face_id_icon.dart';
import '../../../app/button_label.dart';
import '../../../app/money_loader.dart';
import '../../../app/theme.dart';
import '../bloc/auth_cubit.dart';
import '../bloc/auth_state.dart';
import 'auth_messages.dart';
import 'pin_frame.dart';
import 'pin_pad.dart';

/// Первый вход, шаг 1: придумать код (пять цифр). Простой код не принимается: «Слишком простой код». Первый ввод хранится только
/// в памяти Cubit.
class CreatePinScreen extends StatefulWidget {
  const CreatePinScreen({super.key});

  @override
  State<CreatePinScreen> createState() => _CreatePinScreenState();
}

class _CreatePinScreenState extends State<CreatePinScreen> {
  bool _tooSimple = false;
  bool _noticeHidden = false;

  Future<PinPadVerdict> _complete(String pin) async {
    final outcome = context.read<AuthCubit>().submitNewPin(pin);
    switch (outcome) {
      case NewPinOutcome.accepted:
        return PinPadVerdict.accepted;
      case NewPinOutcome.tooSimple:
        setState(() => _tooSimple = true);
        return PinPadVerdict.rejected;
      case NewPinOutcome.ignored:
        return PinPadVerdict.rejected;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AuthCubit>().state;
    final mismatch =
        state is AuthCreatingPin &&
        state.notice == PinNotice.mismatch &&
        !_noticeHidden;
    return PinFrame(
      title: pinCreateTitle,
      hint: pinCreateHint,
      messages: [
        if (_tooSimple) const PinMessage(pinTooSimpleText),
        if (mismatch && !_tooSimple) const PinMessage(pinMismatchText),
      ],
      body: PinPad(
        enabled: state is AuthCreatingPin,
        onTyping: () {
          if (_tooSimple || !_noticeHidden) {
            setState(() {
              _tooSimple = false;
              _noticeHidden = true;
            });
          }
        },
        onComplete: _complete,
      ),
    );
  }
}

/// Первый вход, шаг 2: повторить код. Не совпал — «Коды не совпали» и возврат к вводу нового кода (это решает Cubit).
class ConfirmPinScreen extends StatefulWidget {
  const ConfirmPinScreen({super.key});

  @override
  State<ConfirmPinScreen> createState() => _ConfirmPinScreenState();
}

class _ConfirmPinScreenState extends State<ConfirmPinScreen> {
  bool _storageFailed = false;

  Future<PinPadVerdict> _complete(String pin) async {
    final outcome = await context.read<AuthCubit>().confirmPin(pin);
    switch (outcome) {
      case ConfirmPinOutcome.saved:
        return PinPadVerdict.accepted;
      case ConfirmPinOutcome.storageFailed:
        if (mounted) setState(() => _storageFailed = true);
        return PinPadVerdict.rejected;
      case ConfirmPinOutcome.mismatch:
      case ConfirmPinOutcome.ignored:
        return PinPadVerdict.rejected;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AuthCubit>().state;
    return PinFrame(
      title: pinConfirmTitle,
      hint: pinConfirmHint,
      messages: [if (_storageFailed) const PinMessage(pinStorageErrorText)],
      body: PinPad(
        // «Подключение» после кода: экран остаётся, ввод закрыт
        enabled: state is AuthConfirmingPin,
        onTyping: () {
          if (_storageFailed) setState(() => _storageFailed = false);
        },
        onComplete: _complete,
      ),
    );
  }
}

/// Первый вход, шаг 3: предложение включить Face ID (только если на телефоне есть биометрия). «Не сейчас» оставляет его выключенным.
class FaceIdOfferScreen extends StatelessWidget {
  const FaceIdOfferScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<AuthCubit>();
    final state = context.watch<AuthCubit>().state;
    final offer = state is AuthOfferingFaceId ? state : null;
    final busy = offer == null || offer.busy;
    // «Подключение» после выбора: экран остаётся, кнопки заняты
    final connecting = state is AuthConnecting;
    final theme = PinFrame.theme();
    final enableStyle = FilledButton.styleFrom(
      backgroundColor: BrandColors.yellow,
      foregroundColor: BrandColors.onYellow,
      disabledBackgroundColor: BrandColors.yellow.withValues(alpha: 0.45),
      disabledForegroundColor: BrandColors.onYellow.withValues(alpha: 0.90),
      minimumSize: const Size.fromHeight(52),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    );
    return PinFrame(
      title: faceIdOfferTitle,
      hint: faceIdOfferBody,
      messages: [
        if (offer?.failed ?? false) const PinMessage(faceIdOfferFailed),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // тот же нарисованный значок, что на клавиатуре входа (один источник: `face_id_icon.dart`)
          Center(
            child: Semantics(
              label: 'Face ID',
              image: true,
              child: FaceIdIcon(size: 56, color: BrandColors.yellow),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            style: enableStyle,
            onPressed: busy || connecting ? null : cubit.enableFaceId,
            child: (offer?.busy ?? false) || connecting
                ? const MoneyLoader.inButton(color: BrandColors.onYellow)
                : const ButtonLabel(faceIdOfferEnable),
          ),
          const SizedBox(height: 8),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: BrandColors.white,
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: busy || connecting ? null : cubit.skipFaceId,
            child: const ButtonLabel(faceIdOfferLater),
          ),
        ],
      ),
    );
  }
}
