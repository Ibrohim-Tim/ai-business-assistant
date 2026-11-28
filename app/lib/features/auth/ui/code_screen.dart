import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/brand/brand_backdrop.dart';
import '../../../app/brand/brand_hero.dart';
import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/money_loader.dart';
import '../../../app/theme.dart';
import '../../../core/device/device_label.dart';
import '../bloc/auth_cubit.dart';
import '../bloc/auth_state.dart';
import '../domain/activation_code.dart';
import 'auth_messages.dart';
import 'code_cells.dart';

// Экран входа всегда в фирменном виде и одинаков в светлой и тёмной теме: градиент с лентой знаков, по центру высоты группа
// «надпись + карточка». Цвета только из `BrandColors`; тема внутри экрана своя (тёмная база, курсор и выделение под белое поле).

/// Ширина надписи: доля ширины экрана, в пределах [loginWordmarkMinWidth], [loginWordmarkMaxWidth].
const double loginWordmarkFraction = 0.44;
const double loginWordmarkMinWidth = 140;
const double loginWordmarkMaxWidth = 200;

/// Отступ между надписью и карточкой.
const double loginWordmarkGap = 34;

/// Поля по бокам карточки и наибольшая ширина карточки.
const double loginCardSideMargin = 35;

/// На экранах уже [loginNarrowScreenWidth] поля карточки по бокам 20, а внутренний отступ 16: иначе 12 ячеек кода (ширина не меньше
/// 16 pt при зазорах 4 и 10) не помещаются.
const double loginNarrowScreenWidth = 360;
const double loginCardSideMarginNarrow = 20;
const double loginCardPaddingNarrow = 16;
const double loginCardMaxWidth = 420;

const double loginCardRadius = 20;
const double loginCardPadding = 20;
const double loginFieldRadius = 14;
const double loginButtonHeight = 52;

/// Непрозрачность заливки карточки и белой рамки.
const double loginCardOpacity = 0.78;
const double loginCardBorderOpacity = 0.18;

/// Предел масштаба пояснения, уведомления, ошибки и сноски в карточке: карточка уже экрана на 70 pt и 40 pt отступов, на
/// максимальном шрифте (3,12) слова вроде «поддержка» перестают влезать и рвутся посреди слова. Подпись над полем, поле и
/// кнопка свои пределы имеют (заголовок 2,0, поле подбирается по ширине, подпись кнопки сжимается).
const double loginTextMaxScale = 2.0;

/// Появление карточки: задержка, длительность и подъём.
const Duration loginCardDelay = Duration(milliseconds: 150);
const Duration loginCardDuration = Duration(milliseconds: 400);
const double loginCardRise = 16;

/// Ширина надписи на экране шириной [screenWidth].
double loginWordmarkWidth(double screenWidth) =>
    (screenWidth * loginWordmarkFraction).clamp(
      loginWordmarkMinWidth,
      loginWordmarkMaxWidth,
    );

/// Ширина карточки на экране шириной [screenWidth].
double loginCardWidth(double screenWidth) => math.max(
  0,
  math.min(
    screenWidth - 2 * loginCardSideMarginFor(screenWidth),
    loginCardMaxWidth,
  ),
);

/// Боковое поле карточки на экране шириной [screenWidth].
double loginCardSideMarginFor(double screenWidth) =>
    screenWidth < loginNarrowScreenWidth
    ? loginCardSideMarginNarrow
    : loginCardSideMargin;

/// Внутренний отступ карточки на экране шириной [screenWidth].
double loginCardPaddingFor(double screenWidth) =>
    screenWidth < loginNarrowScreenWidth
    ? loginCardPaddingNarrow
    : loginCardPadding;

/// Ширина ряда ячеек кода на экране шириной [screenWidth] (карточка без внутренних отступов).
double loginCellRowWidth(double screenWidth) =>
    loginCardWidth(screenWidth) - 2 * loginCardPaddingFor(screenWidth);

/// Экран ввода кода активации. Код живёт только в поле на экране: не сохраняется и не логируется.
class CodeScreen extends StatefulWidget {
  const CodeScreen({super.key, this.readLabel = readDeviceLabel});

  /// Название устройства для сервера; подменяется в тестах.
  final Future<String> Function() readLabel;

  @override
  State<CodeScreen> createState() => _CodeScreenState();
}

class _CodeScreenState extends State<CodeScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _focus = FocusNode();
  late final AnimationController _appear = AnimationController(
    vsync: this,
    duration: loginCardDelay + loginCardDuration,
  );
  final ThemeData _theme = _loginTheme();
  bool _busy = false;
  String? _error;
  bool _appearStarted = false;

  /// Кривая появления карточки: задержка [loginCardDelay], затем [loginCardDuration]. Создаётся один раз (не на каждую сборку).
  late final Animation<double> _cardCurve = CurvedAnimation(
    parent: _appear,
    curve: Interval(
      loginCardDelay.inMicroseconds /
          (loginCardDelay + loginCardDuration).inMicroseconds,
      1,
      curve: Curves.easeOutCubic,
    ),
  );

  /// Тема экрана: тёмная база в любой теме приложения; курсор и выделение рассчитаны на белое поле.
  static ThemeData _loginTheme() => buildAppTheme(Brightness.dark).copyWith(
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: BrandColors.loginFieldText,
      selectionColor: BrandColors.yellow.withValues(alpha: 0.35),
      selectionHandleColor: BrandColors.loginFieldText,
    ),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_appearStarted) {
      _appearStarted = true;
      final animate =
          moneyLoaderAnimationsEnabled &&
          !MediaQuery.disableAnimationsOf(context);
      if (animate) {
        _appear.forward();
      } else {
        _appear.value = 1;
      }
    }
  }

  @override
  void dispose() {
    _appear.dispose();
    _scroll.dispose();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  String get _normalized => normalizeActivationCode(_controller.text);

  bool get _canSubmit => !_busy && isValidActivationCode(_normalized);

  Future<void> _submit() async {
    if (_busy) return;
    final code = _normalized;
    if (!isValidActivationCode(code)) return;
    final auth = context.read<AuthCubit>();
    setState(() {
      _busy = true;
      _error = null;
    });

    final label = await widget.readLabel();
    final outcome = await auth.activate(code: code, deviceLabel: label);

    // После успеха роутер мог уже убрать этот экран.
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = activationErrorText(outcome);
      if (clearsCodeField(outcome)) _controller.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    // Только `sizeOf`: размер экрана (без клавиатуры) меняется при повороте, а не на каждый кадр показа клавиатуры. Клавиатурный
    // отступ читает отдельный маленький виджет [_KeyboardAvoider], поэтому на кадр клавиатуры этот метод не вызывается.
    final screenWidth = MediaQuery.sizeOf(context).width;
    final theme = _theme;
    final hasError = _error != null;
    // Группа собирается один раз на смену состояния экрана (ввод, ошибка, ожидание), а не на кадр клавиатуры: каждая тяжёлая часть
    // в своей границе перерисовки.
    final group = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        RepaintBoundary(
          child: BrandWordmarkHero(width: loginWordmarkWidth(screenWidth)),
        ),
        const SizedBox(height: loginWordmarkGap),
        RepaintBoundary(
          child: FadeTransition(
            opacity: _cardCurve,
            child: AnimatedBuilder(
              animation: _cardCurve,
              builder: (context, child) => Transform.translate(
                offset: Offset(0, loginCardRise * (1 - _cardCurve.value)),
                child: child,
              ),
              child: SizedBox(
                width: loginCardWidth(screenWidth),
                child: _card(theme, hasError, screenWidth),
              ),
            ),
          ),
        ),
      ],
    );
    return Theme(
      data: theme,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          // Клавиатуру учитываем сами: фон и лента знаков остаются на весь экран и не пересчитываются.
          resizeToAvoidBottomInset: false,
          backgroundColor: BrandColors.gradientBottom,
          body: Stack(
            fit: StackFit.expand,
            children: [
              const BrandBackdrop(),
              _KeyboardAvoider(controller: _scroll, child: group),
            ],
          ),
        ),
      ),
    );
  }

  /// Карточка: подпись, пояснение, поле кода, ошибка, кнопка, сноска.
  Widget _card(ThemeData theme, bool hasError, double screenWidth) {
    final buttonStyle = FilledButton.styleFrom(
      backgroundColor: BrandColors.yellow,
      foregroundColor: BrandColors.onYellow,
      disabledBackgroundColor: BrandColors.yellow.withValues(alpha: 0.45),
      // 90%, а не 70%: при 70% текст выключенной кнопки на карточке над верхом градиента давал 2,55:1, при 90% 3,18:1
      disabledForegroundColor: BrandColors.onYellow.withValues(alpha: 0.90),
      minimumSize: const Size.fromHeight(loginButtonHeight),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(loginFieldRadius),
      ),
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: BrandColors.loginCard.withValues(alpha: loginCardOpacity),
        border: Border.all(
          color: BrandColors.white.withValues(alpha: loginCardBorderOpacity),
        ),
        borderRadius: BorderRadius.circular(loginCardRadius),
      ),
      child: Padding(
        padding: EdgeInsets.all(loginCardPaddingFor(screenWidth)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              container: true,
              header: true,
              child: CappedScale(
                child: Text(
                  'Введите код активации',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: BrandColors.loginLabel,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            CappedScale(
              maxScale: loginTextMaxScale,
              child: Text(
                'Код выдаёт поддержка. Он действует 24 часа и подходит один раз.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: BrandColors.loginMuted,
                ),
              ),
            ),
            BlocBuilder<AuthCubit, AuthState>(
              builder: (context, state) {
                final notice = state is AuthNeedsCode ? state.notice : null;
                if (notice == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: CappedScale(
                    maxScale: loginTextMaxScale,
                    child: Text(
                      noticeText(notice),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: BrandColors.yellow,
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 20),
            // Поле кода: 12 ячеек тремя группами по 4 и под ними один настоящий невидимый TextField (тот же контроллер, форматтер
            // и правила). Перестраиваются только ячейки на символ, не экран.
            CodeCellsField(
              controller: _controller,
              focusNode: _focus,
              enabled: !_busy,
              hasError: hasError,
              cellHeight: codeCellHeightFor(screenWidth),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.warning_amber_rounded,
                        size: 20,
                        color: BrandColors.loginError,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: CappedScale(
                        maxScale: loginTextMaxScale,
                        child: Text(
                          _error!,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: BrandColors.loginError,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            // Кнопка слушает контроллер сама: на каждый символ пересобирается она, а не экран.
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (context, _, _) => FilledButton(
                onPressed: _canSubmit ? _submit : null,
                style: buttonStyle,
                child: _busy
                    ? const MoneyLoader.inButton(color: BrandColors.onYellow)
                    : const ButtonLabel('Войти'),
              ),
            ),
            const SizedBox(height: 8),
            CappedScale(
              maxScale: loginTextMaxScale,
              child: Text(
                codeFooterNote,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: BrandColors.loginMuted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Область под клавиатурой и безопасными зонами и прокрутка группы. ЕДИНСТВЕННОЕ место экрана входа, которое читает отступ
/// клавиатуры: на каждый кадр показа клавиатуры пересобирается только оно (отступ под карточкой и размер прокрутки), а группа
/// [child] (надпись, карточка, поле, кнопка) остаётся собранной. Безопасные зоны берутся из `viewPadding` (он от клавиатуры не
/// зависит). Если группа не помещается, она прокручивается; при открытии клавиатуры прокручивается к концу, чтобы поле и кнопка
/// остались над клавиатурой (надпись может уйти за верх).
class _KeyboardAvoider extends StatefulWidget {
  const _KeyboardAvoider({required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  State<_KeyboardAvoider> createState() => _KeyboardAvoiderState();
}

class _KeyboardAvoiderState extends State<_KeyboardAvoider> {
  double _lastInset = 0;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final safe = MediaQuery.viewPaddingOf(context);
    if (inset > _lastInset && inset > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c = widget.controller;
        if (mounted && c.hasClients) c.jumpTo(c.position.maxScrollExtent);
      });
    }
    _lastInset = inset;
    return Padding(
      padding: EdgeInsets.only(
        top: safe.top,
        bottom: math.max(inset, safe.bottom),
      ),
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            controller: widget.controller,
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: math.max(0, constraints.maxHeight - 32),
              ),
              child: Center(child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}
