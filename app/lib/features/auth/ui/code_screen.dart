import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../bloc/auth_cubit.dart';
import '../bloc/auth_state.dart';
import 'auth_messages.dart';

/// ВРЕМЕННАЯ заглушка: настоящий экран ввода кода (поле, форматирование, ошибки) будет на этапе 4.
class CodeScreen extends StatelessWidget {
  const CodeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: BlocBuilder<AuthCubit, AuthState>(
              builder: (context, state) {
                final notice = state is AuthNeedsCode ? state.notice : null;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Введите код активации',
                      style: TextStyle(fontSize: 20),
                    ),
                    if (notice != null) ...[
                      const SizedBox(height: 12),
                      Text(noticeText(notice), textAlign: TextAlign.center),
                    ],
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
