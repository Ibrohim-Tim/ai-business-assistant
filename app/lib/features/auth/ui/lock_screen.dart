import 'package:flutter/material.dart';

import '../../../app/money_loader.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';
import '../bloc/auth_cubit.dart';
import '../bloc/auth_state.dart';
import 'state_view.dart';

/// Предел масштаба заголовка блокировки. Длинное слово «заблокировано» при размере 24 по ширине 360 с боковыми отступами 16
/// (колонка 328) влезает до масштаба 1,88 (его ширина 174 на единицу масштаба); взято 1,8: запас около 5% на то, что системный
/// шрифт чуть шире Roboto, на котором подбиралось. Выше предела слово рвалось бы посреди слова.
const double lockTitleMaxTextScale = 1.8;

/// Блокировка: токен в Keychain, нужен Face ID или код-пароль устройства.
class LockScreen extends StatelessWidget {
  const LockScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BlocBuilder<AuthCubit, AuthState>(
      builder: (context, state) {
        final lock = state is AuthLocked ? state : const AuthLocked();
        return StateView(
          icon: Icons.lock_outline,
          iconColor: context.palette.accent,
          iconBackground: context.palette.accentTint,
          content: [
            Semantics(
              container: true,
              header: true,
              child: CappedScale(
                maxScale: lockTitleMaxTextScale,
                child: Text(
                  'Приложение заблокировано',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall,
                ),
              ),
            ),
            if (lock.unavailable) ...[
              const SizedBox(height: 12),
              Text(
                'На телефоне недоступны ни Face ID, ни код-пароль.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
          bottom: lock.busy
              ? const SizedBox(
                  height: 80,
                  child: Center(child: MoneyLoader.screen()),
                )
              : FilledButton(
                  onPressed: () => context.read<AuthCubit>().unlock(),
                  child: const ButtonLabel('Повторить'),
                ),
        );
      },
    );
  }
}
