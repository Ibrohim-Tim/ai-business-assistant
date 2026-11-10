import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';
import '../bloc/auth_cubit.dart';
import '../bloc/auth_state.dart';
import 'auth_messages.dart';
import 'state_view.dart';

/// Нет связи или сервер недоступен: токен цел, можно повторить.
class RetryScreen extends StatelessWidget {
  const RetryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BlocBuilder<AuthCubit, AuthState>(
      builder: (context, state) {
        final reason = state is AuthUnavailable
            ? state.reason
            : UnavailableReason.network;
        return StateView(
          icon: Icons.wifi_off_rounded,
          iconColor: AppColors.noteText,
          iconBackground: AppColors.note,
          children: [
            // Отдельного заголовка («Нет связи») в приложении нет: текст сообщения и есть заголовок экрана.
            Semantics(
              container: true,
              header: true,
              child: CappedScale(
                child: Text(
                  unavailableText(reason),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => context.read<AuthCubit>().retry(),
              child: const ButtonLabel('Повторить'),
            ),
          ],
        );
      },
    );
  }
}
