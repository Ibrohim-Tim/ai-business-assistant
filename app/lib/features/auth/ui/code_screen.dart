import 'package:flutter/material.dart';

import '../../../app/money_loader.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';
import '../../../core/device/device_label.dart';
import '../bloc/auth_cubit.dart';
import '../bloc/auth_state.dart';
import '../domain/activation_code.dart';
import 'auth_messages.dart';
import 'code_field_scale.dart';
import 'state_view.dart';

/// Экран ввода кода активации. Код живёт только в поле на экране: не сохраняется и не логируется.
class CodeScreen extends StatefulWidget {
  const CodeScreen({super.key, this.readLabel = readDeviceLabel});

  /// Название устройства для сервера; подменяется в тестах.
  final Future<String> Function() readLabel;

  @override
  State<CodeScreen> createState() => _CodeScreenState();
}

class _CodeScreenState extends State<CodeScreen> {
  final TextEditingController _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasError = _error != null;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            screenPadding,
            24,
            screenPadding,
            screenPadding,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: AppLogoTile(),
                  ),
                  const SizedBox(height: 24),
                  Semantics(
                    container: true,
                    header: true,
                    child: CappedScale(
                      child: Text(
                        'Введите код активации',
                        style: theme.textTheme.headlineMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Код выдаёт поддержка. Он действует 24 часа и подходит один раз.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  BlocBuilder<AuthCubit, AuthState>(
                    builder: (context, state) {
                      final notice = state is AuthNeedsCode
                          ? state.notice
                          : null;
                      if (notice == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          noticeText(notice),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.primary,
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  // Масштаб текста поля подбирается по ширине (весь код и подсказка в одну строку); заголовок, пояснение и
                  // кнопка масштабируются по настройке пользователя, как раньше.
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final style = Theme.of(context).textTheme.bodyLarge!
                          .merge(codeFieldStyle);
                      final scaler = codeFieldTextScaler(
                        style: style,
                        userScaler: MediaQuery.textScalerOf(context),
                        fieldWidth: constraints.maxWidth,
                      );
                      return MediaQuery(
                        data: MediaQuery.of(context)
                            .copyWith(textScaler: scaler),
                        // Видимой подписи у поля нет (заголовок экрана уже называет код); для чтения с экрана метка поля — на нём.
                        child: Semantics(
                          label: codeFieldLabel,
                          child: TextField(
                            controller: _controller,
                            enabled: !_busy,
                            autocorrect: false,
                            enableSuggestions: false,
                            enableIMEPersonalizedLearning: false,
                            textCapitalization: TextCapitalization.characters,
                            style: codeFieldStyle,
                            inputFormatters: [ActivationCodeFormatter()],
                            decoration: InputDecoration(
                              hintText: codeFieldHint,
                              hintStyle: codeFieldStyle,
                              contentPadding: codeFieldContentPadding,
                              // Красная рамка при ошибке (текст ошибки лежит под полем, а не в нём: иначе он шёл бы по
                              // уменьшенному масштабу поля).
                              enabledBorder: hasError
                                  ? fieldErrorBorder(context)
                                  : null,
                              focusedBorder: hasError
                                  ? fieldErrorBorder(context)
                                  : null,
                            ),
                            onChanged: (_) => setState(() => _error = null),
                            onSubmitted: (_) => _submit(),
                          ),
                        ),
                      );
                    },
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Semantics(
                      liveRegion: true,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Icon(
                              Icons.warning_amber_rounded,
                              size: 20,
                              color: scheme.error,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _error!,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: scheme.error,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _canSubmit ? _submit : null,
                    child: _busy
                        ? const MoneyLoader.inButton()
                        : const ButtonLabel('Войти'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    codeFooterNote,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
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
