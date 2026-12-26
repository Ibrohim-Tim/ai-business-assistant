import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/money_loader.dart';
import '../../money/domain/money_view.dart' show moneyTitle;
import '../../../app/router.dart'
    show
        controlPath,
        debtsUri,
        employeesPath,
        expensesPath,
        moneyPath,
        settingsPath,
        storesPath,
        taxPath;
import '../../../app/tab_title_bar.dart';
import '../../../app/theme.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../../auth/bloc/auth_state.dart';
import '../../auth/data/auth_api.dart';
import '../../../core/state/section.dart';
import '../../control/bloc/control_cubit.dart';
import '../../control/ui/control_messages.dart'
    show controlMoreLabel, summaryCardText;
import '../../expenses/ui/expenses_messages.dart' show expensesMoreLabel;
import '../../stores/bloc/stores_cubits.dart';
import '../../stores/data/stores_models.dart';
import '../../subscription/data/subscription_models.dart';
import '../../subscription/ui/subscription_messages.dart';
import '../../subscription/ui/support_contact.dart';
import 'logout_dialog.dart';

const String moreTitle = 'Ещё';
const String logoutLabel = logoutConfirmLabel;
const String settingsLabel = 'Настройки';
const String debtsMoreLabel = 'Долги';

/// Экран «Ещё»: организация, сфера и подписка из `GET /v1/me` (статус, дата следующей оплаты, номер для СБП и сумма,
/// контакт поддержки: что пришло, то и показывается, пустых строк нет) и «Выйти». «Финансов» здесь пока нет: ждут
/// следующего этапа.
class MoreScreen extends StatefulWidget {
  const MoreScreen({
    super.key,
    this.controlCounter = false,
    this.showMoney = false,
    this.showTax = true,
    this.showStores = false,
  });

  /// У строки «Контроль учёта» показывать число важных находок (общий `ControlSummaryCubit` оболочки); только когда он есть.
  final bool controlCounter;
  final bool showMoney;

  /// «Налоги» есть, когда экраны подключены; строка видна только клиенту с налоговым профилем (`tax_profile` в `/me`).
  final bool showTax;

  /// «Магазины» и «Сотрудники»: строки видны, когда экраны подключены. «Магазины» ещё и при разбивке (`has_split` в справочниках),
  /// «Сотрудники» при штате (`has_staff`: есть данные по сотрудникам, зарплата в учёте или отметка в профиле), от магазинов не зависят.
  final bool showStores;

  @override
  State<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends State<MoreScreen> {
  bool _loggingOut = false;
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Диалог подтверждения уже открыт или открывается: второй тап по «Выйти» второй диалог не открывает.
  bool _confirming = false;

  /// «Выйти»: сначала подтверждение. Выход выполняется только после «Выйти» в диалоге, ровно один раз; «Отмена», тап вне
  /// диалога и «назад» его не запускают. Пока выход идёт (ответ сервера может занять время), в строке индикатор.
  Future<void> _logout() async {
    if (_loggingOut || _confirming) return;
    _confirming = true;
    final confirmed = await confirmLogout(context);
    _confirming = false;
    if (!confirmed || !mounted) return;
    setState(() => _loggingOut = true);
    await context.read<AuthCubit>().logout();
    if (mounted) setState(() => _loggingOut = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: TabTitleOverlay(
          title: moreTitle,
          controller: _scroll,
          child: ListView(
            controller: _scroll,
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
              if (widget.showMoney) ...[
                const SizedBox(height: cardGap),
                Container(
                  decoration: cardDecoration(context),
                  clipBehavior: Clip.antiAlias,
                  child: _ActionRow(
                    key: const Key('open-money'),
                    icon: Icons.account_balance_outlined,
                    label: moneyTitle,
                    onTap: () => context.push(moneyPath),
                  ),
                ),
              ],
              if (widget.showStores)
                BlocBuilder<DimensionsCubit, Section<Dimensions>>(
                  builder: (context, dims) {
                    final d = dims.data;
                    final rows = <Widget>[
                      if (d?.hasSplit ?? false)
                        _ActionRow(
                          key: const Key('open-stores'),
                          icon: Icons.storefront_outlined,
                          label: 'Магазины',
                          onTap: () => context.push(storesPath),
                        ),
                      if (d?.hasStaff ?? false)
                        _ActionRow(
                          key: const Key('open-employees'),
                          icon: Icons.groups_outlined,
                          label: 'Сотрудники',
                          onTap: () => context.push(employeesPath),
                        ),
                    ];
                    if (rows.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: cardGap),
                      child: Container(
                        key: const Key('more-sections-card'),
                        decoration: cardDecoration(context),
                        clipBehavior: Clip.antiAlias,
                        child: Column(children: rows),
                      ),
                    );
                  },
                ),
              BlocBuilder<AuthCubit, AuthState>(
                builder: (context, state) =>
                    widget.showTax &&
                        state is AuthAuthenticated &&
                        state.profile.hasTaxProfile
                    ? Padding(
                        padding: const EdgeInsets.only(top: cardGap),
                        child: Container(
                          decoration: cardDecoration(context),
                          clipBehavior: Clip.antiAlias,
                          child: _ActionRow(
                            key: const Key('open-tax'),
                            icon: Icons.receipt_long_outlined,
                            label: 'Налоги',
                            onTap: () => context.push(taxPath),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(height: cardGap),
              Container(
                decoration: cardDecoration(context),
                clipBehavior: Clip.antiAlias,
                child: _ActionRow(
                  key: const Key('open-debts'),
                  icon: Icons.account_balance_wallet_outlined,
                  label: debtsMoreLabel,
                  onTap: () =>
                      context.push(debtsUri('/more/debts', 'customers')),
                ),
              ),
              const SizedBox(height: cardGap),
              Container(
                decoration: cardDecoration(context),
                clipBehavior: Clip.antiAlias,
                child: _ActionRow(
                  key: const Key('open-expenses'),
                  icon: Icons.pie_chart_outline_rounded,
                  label: expensesMoreLabel,
                  onTap: () => context.push(expensesPath),
                ),
              ),
              const SizedBox(height: cardGap),
              Container(
                decoration: cardDecoration(context),
                clipBehavior: Clip.antiAlias,
                child: widget.controlCounter
                    ? BlocBuilder<ControlSummaryCubit, Section<int>>(
                        builder: (context, state) => _ActionRow(
                          key: const Key('open-control'),
                          icon: Icons.fact_check_outlined,
                          label: controlMoreLabel,
                          badge: (state.data ?? 0) > 0 ? '${state.data}' : null,
                          badgeSpeech: (state.data ?? 0) > 0
                              ? summaryCardText(state.data!)
                              : null,
                          onTap: () => context.push(controlPath),
                        ),
                      )
                    : _ActionRow(
                        key: const Key('open-control'),
                        icon: Icons.fact_check_outlined,
                        label: controlMoreLabel,
                        onTap: () => context.push(controlPath),
                      ),
              ),
              const SizedBox(height: cardGap),
              Container(
                decoration: cardDecoration(context),
                clipBehavior: Clip.antiAlias,
                child: _ActionRow(
                  key: const Key('open-settings'),
                  icon: Icons.settings_outlined,
                  label: settingsLabel,
                  onTap: () => context.push(settingsPath),
                ),
              ),
              const SizedBox(height: cardGap),
              Container(
                decoration: cardDecoration(context),
                clipBehavior: Clip.antiAlias,
                child: _ActionRow(
                  key: const Key('logout'),
                  icon: Icons.logout_rounded,
                  label: logoutLabel,
                  busy: _loggingOut,
                  onTap: _loggingOut ? null : _logout,
                ),
              ),
            ],
          ),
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
    final subscription = profile == null
        ? null
        : _SubscriptionBlock.visibleFor(profile!)
        ? _SubscriptionBlock(profile: profile!)
        : null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _identity(context, theme, name, industry),
          if (subscription != null) ...[
            const SizedBox(height: 16),
            const Divider(height: 1, thickness: 1),
            const SizedBox(height: 16),
            subscription,
          ],
        ],
      ),
    );
  }

  Widget _identity(
    BuildContext context,
    ThemeData theme,
    String name,
    String industry,
  ) {
    return Row(
      children: [
        ExcludeSemantics(
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: context.palette.accentTint,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.person_outline_rounded,
              size: 24,
              color: context.palette.accent,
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
    );
  }
}

/// Блок подписки внутри карточки организации (макет 18): «Подписка» и плашка статуса, «Следующая оплата до …», «Оплата по
/// СБП: …», «Поддержка» с контактом. Показывается, только когда `/me` загружен и в нём есть подписка или реквизиты;
/// строки без значения не выводятся. Контакт — выделяемый текст с переносом по словам, без ссылок.
class _SubscriptionBlock extends StatelessWidget {
  const _SubscriptionBlock({required this.profile});

  final ClientProfile profile;

  static bool visibleFor(ClientProfile profile) =>
      profile.subscription != null || !profile.payment.isEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subscription = profile.subscription;
    final status = subscription?.status ?? SubscriptionStatus.unknown;
    final next = subscription == null ? null : nextPaymentText(subscription);
    final line = paymentLineText(profile.payment);
    final contact = profile.payment.supportContact;
    final secondary = theme.colorScheme.onSurfaceVariant;
    return Column(
      key: const Key('subscription-block'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                subscriptionLabel,
                style: theme.textTheme.titleSmall?.copyWith(color: secondary),
              ),
            ),
            const SizedBox(width: 8),
            _StatusChip(status: status),
          ],
        ),
        if (next != null) ...[
          const SizedBox(height: 6),
          Text(
            next,
            key: const Key('next-payment'),
            style: theme.textTheme.bodyMedium,
          ),
        ],
        if (line != null) ...[
          const SizedBox(height: 4),
          Text(
            line,
            key: const Key('payment-line'),
            style: theme.textTheme.bodySmall?.copyWith(color: secondary),
          ),
        ],
        if (contact != null) ...[
          const SizedBox(height: 12),
          Text(
            supportLabel,
            style: theme.textTheme.titleSmall?.copyWith(color: secondary),
          ),
          const SizedBox(height: 2),
          SupportContactText(
            contact: contact,
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ],
    );
  }
}

/// Плашка статуса: «Активна» зелёная (как «Всё в порядке»), «Истекла» предупреждающая, «Нет данных» нейтральная.
class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final SubscriptionStatus status;

  @override
  Widget build(BuildContext context) {
    final (background, foreground, icon) = switch (status) {
      SubscriptionStatus.active => (
        context.palette.calmBackground,
        context.palette.calmText,
        Icons.check_circle_outline_rounded,
      ),
      SubscriptionStatus.expired => (
        context.palette.warnBackground,
        context.palette.warnText,
        Icons.error_outline_rounded,
      ),
      SubscriptionStatus.none || SubscriptionStatus.unknown => (
        context.palette.note,
        context.palette.noteText,
        Icons.help_outline_rounded,
      ),
    };
    return Container(
      key: const Key('subscription-status'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(child: Icon(icon, size: 14, color: foreground)),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              subscriptionStatusText(status),
              style: TextStyle(
                fontSize: 12,
                height: 16 / 12,
                fontWeight: FontWeight.w600,
                color: foreground,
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
    this.busy = false,
    this.badge,
    this.badgeSpeech,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  /// Число справа от названия (важные находки); `null` — без числа. [badgeSpeech] — как оно читается с экрана.
  final String? badge;
  final String? badgeSpeech;

  /// Действие идёт: вместо стрелки индикатор [MoneyLoader].
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = onTap == null
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.onSurface;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: badgeSpeech == null ? label : '$label. $badgeSpeech',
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
                if (badge != null) ...[
                  Container(
                    key: const Key('control-count'),
                    constraints: const BoxConstraints(minWidth: 28),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: context.palette.alertBackground,
                      border: Border.all(color: context.palette.alertBorder),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      badge!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: context.palette.alertText,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                if (busy)
                  const MoneyLoader.inButton()
                else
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
