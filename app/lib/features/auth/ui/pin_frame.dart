import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/brand/brand_backdrop.dart';
import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';
import 'code_screen.dart'
    show
        loginCardOpacity,
        loginCardBorderOpacity,
        loginCardRadius,
        loginCardWidth,
        loginCardPaddingFor,
        loginTextMaxScale;

/// Рамка экранов своего кода входа: фирменный фон (в светлой и тёмной теме одинаков), карточка по центру и содержимое в ней:
/// заголовок, пояснение, сообщение (ошибка или подсказка), основная часть (точки и клавиатура или кнопки) и нижняя часть.
/// Цвета только из `BrandColors`.
class PinFrame extends StatelessWidget {
  const PinFrame({
    super.key,
    required this.title,
    this.hint,
    this.messages = const [],
    required this.body,
    this.footer,
  });

  final String title;
  final String? hint;

  /// Сообщения под пояснением (ошибки и предупреждения) в порядке показа.
  final List<PinMessage> messages;
  final Widget body;
  final Widget? footer;

  /// Тема внутри экрана: тёмная база в любой теме приложения (как у экрана кода активации).
  static ThemeData theme() => buildAppTheme(Brightness.dark);

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final theme = PinFrame.theme();
    return Theme(
      data: theme,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: BrandColors.gradientBottom,
          body: Stack(
            fit: StackFit.expand,
            children: [
              const BrandBackdrop(),
              SafeArea(
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: math.max(0, constraints.maxHeight - 32),
                      ),
                      child: Center(
                        child: SizedBox(
                          width: loginCardWidth(screenWidth),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: BrandColors.loginCard.withValues(
                                alpha: loginCardOpacity,
                              ),
                              border: Border.all(
                                color: BrandColors.white.withValues(
                                  alpha: loginCardBorderOpacity,
                                ),
                              ),
                              borderRadius: BorderRadius.circular(
                                loginCardRadius,
                              ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(
                                loginCardPaddingFor(screenWidth),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Semantics(
                                    container: true,
                                    header: true,
                                    child: CappedScale(
                                      child: Text(
                                        title,
                                        textAlign: TextAlign.center,
                                        style: theme.textTheme.titleLarge
                                            ?.copyWith(
                                              color: BrandColors.loginLabel,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                  ),
                                  if (hint != null) ...[
                                    const SizedBox(height: 8),
                                    CappedScale(
                                      maxScale: loginTextMaxScale,
                                      child: Text(
                                        hint!,
                                        textAlign: TextAlign.center,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: BrandColors.loginMuted,
                                            ),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 20),
                                  Center(child: body),
                                  for (final message in messages) ...[
                                    const SizedBox(height: 12),
                                    _MessageRow(message: message, theme: theme),
                                  ],
                                  if (footer != null) ...[
                                    const SizedBox(height: 12),
                                    footer!,
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Сообщение на экране кода: ошибка (с предупреждающим значком, цвет ошибки) или подсказка.
class PinMessage {
  const PinMessage(this.text, {this.isError = true});

  final String text;
  final bool isError;
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({required this.message, required this.theme});

  final PinMessage message;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final color = message.isError
        ? BrandColors.loginError
        : BrandColors.loginMuted;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message.isError) ...[
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(Icons.warning_amber_rounded, size: 20, color: color),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: CappedScale(
              maxScale: loginTextMaxScale,
              child: Text(
                message.text,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
