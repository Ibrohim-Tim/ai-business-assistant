import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../auth/bloc/auth_cubit.dart';
import '../../auth/bloc/auth_state.dart';

/// Временный главный экран: имя клиента из `/me` и выход.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _loggingOut = false;

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    await context.read<AuthCubit>().logout();
    if (mounted) setState(() => _loggingOut = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: BlocBuilder<AuthCubit, AuthState>(
              builder: (context, state) {
                final profile = state is AuthAuthenticated
                    ? state.profile
                    : null;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      profile?.name ?? '',
                      style: const TextStyle(fontSize: 24),
                    ),
                    if (profile != null && profile.industry.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(profile.industry),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: _loggingOut ? null : _logout,
                      child: const Text('Выйти'),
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
