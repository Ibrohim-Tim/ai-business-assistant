import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/device/device_label.dart';
import '../bloc/auth_cubit.dart';
import '../bloc/auth_state.dart';
import '../domain/activation_code.dart';
import 'auth_messages.dart';
import 'code_field_scale.dart';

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
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Введите код активации',
                    style: TextStyle(fontSize: 22),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Код выдаёт поддержка. Он действует 24 часа и подходит один раз.',
                    textAlign: TextAlign.center,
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
                          textAlign: TextAlign.center,
                          style: TextStyle(color: theme.colorScheme.primary),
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
                        child: TextField(
                          controller: _controller,
                          enabled: !_busy,
                          autocorrect: false,
                          enableSuggestions: false,
                          enableIMEPersonalizedLearning: false,
                          textCapitalization: TextCapitalization.characters,
                          textAlign: TextAlign.center,
                          style: codeFieldStyle,
                          inputFormatters: [ActivationCodeFormatter()],
                          decoration: const InputDecoration(
                            border: OutlineInputBorder(),
                            hintText: codeFieldHint,
                            hintStyle: codeFieldStyle,
                            contentPadding: codeFieldContentPadding,
                          ),
                          onChanged: (_) => setState(() => _error = null),
                          onSubmitted: (_) => _submit(),
                        ),
                      );
                    },
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _canSubmit ? _submit : null,
                    child: _busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Войти'),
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
