import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../bloc/auth_cubit.dart';
import '../bloc/auth_state.dart';

/// Блокировка: токен в Keychain, нужен Face ID или код-пароль устройства.
class LockScreen extends StatelessWidget {
  const LockScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: BlocBuilder<AuthCubit, AuthState>(
              builder: (context, state) {
                final lock = state is AuthLocked ? state : const AuthLocked();
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock_outline, size: 64),
                    const SizedBox(height: 16),
                    const Text(
                      'Приложение заблокировано',
                      style: TextStyle(fontSize: 20),
                    ),
                    if (lock.unavailable) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'На телефоне недоступны ни Face ID, ни код-пароль.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: 24),
                    if (lock.busy)
                      const CircularProgressIndicator()
                    else
                      FilledButton(
                        onPressed: () => context.read<AuthCubit>().unlock(),
                        child: const Text('Повторить'),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
