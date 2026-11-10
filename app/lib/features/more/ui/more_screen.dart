import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../../auth/bloc/auth_state.dart';
import '../../auth/data/auth_api.dart';

const String moreTitle = 'Ещё';
const String logoutLabel = 'Выйти';

/// Экран «Ещё»: организация и сфера из `GET /v1/me` и «Выйти». Статуса подписки, даты оплаты, СБП, «Поддержки» и
/// «Финансов» здесь пока нет: `/me` отдаёт только имя и сферу, остальное ждёт значений владельца и следующего этапа.
class MoreScreen extends StatefulWidget {
  const MoreScreen({super.key});

  @override
  State<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends State<MoreScreen> {
  bool _loggingOut = false;

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    await context.read<AuthCubit>().logout();
    if (mounted) setState(() => _loggingOut = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            screenPadding,
            20,
            screenPadding,
            24,
          ),
          children: [
            CappedScale(
              child: Semantics(
                container: true,
                header: true,
                child: Text(moreTitle, style: theme.textTheme.headlineLarge),
              ),
            ),
            const SizedBox(height: cardGap),
            BlocBuilder<AuthCubit, AuthState>(
              builder: (context, state) => _OrganizationCard(
                profile: state is AuthAuthenticated ? state.profile : null,
              ),
            ),
            const SizedBox(height: cardGap),
            Container(
              decoration: cardDecoration(),
              clipBehavior: Clip.antiAlias,
              child: _ActionRow(
                key: const Key('logout'),
                icon: Icons.logout_rounded,
                label: logoutLabel,
                onTap: _loggingOut ? null : _logout,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Организация: плитка-аватар, название и сфера. Название и сфера не больше двух строк с многоточием, полный текст остаётся
/// в дереве семантики; сферы может не быть.
class _OrganizationCard extends StatelessWidget {
  const _OrganizationCard({required this.profile});

  final ClientProfile? profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = profile?.name ?? '';
    final industry = profile?.industry ?? '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: AppColors.accentTint,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.person_outline_rounded,
                size: 24,
                color: AppColors.accent,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: CappedScale(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    key: const Key('company-name'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: 17,
                      height: 22 / 17,
                    ),
                  ),
                  if (industry.isNotEmpty)
                    Text(
                      industry,
                      key: const Key('company-industry'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w400,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Строка-действие списка: значок, подпись, стрелка; высота не меньше 52, цель касания всей строки. Подпись не рвётся
/// (уменьшается по ширине). Неактивна (null), пока действие идёт.
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = onTap == null
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.onSurface;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 24, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 12),
                Expanded(
                  child: DefaultTextStyle.merge(
                    style: theme.textTheme.bodyMedium!.copyWith(
                      fontWeight: FontWeight.w500,
                      color: color,
                    ),
                    child: ButtonLabel(label, alignment: Alignment.centerLeft),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 24,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
