import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../bloc/auth_cubit.dart';
import '../bloc/auth_state.dart';
import 'auth_messages.dart';

/// Нет связи или сервер недоступен: токен цел, можно повторить.
class RetryScreen extends StatelessWidget {
  const RetryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: BlocBuilder<AuthCubit, AuthState>(
              builder: (context, state) {
                final reason = state is AuthUnavailable
                    ? state.reason
                    : UnavailableReason.network;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.cloud_off, size: 64),
                    const SizedBox(height: 16),
                    Text(unavailableText(reason), textAlign: TextAlign.center),
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: () => context.read<AuthCubit>().retry(),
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
