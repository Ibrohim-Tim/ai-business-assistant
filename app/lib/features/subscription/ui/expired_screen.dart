import 'package:flutter/material.dart';

import '../../../app/money_loader.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../../auth/bloc/auth_state.dart';
import '../../settings/bloc/consent_cubit.dart';
import '../../settings/data/settings_api.dart';
import '../../settings/ui/settings_messages.dart';
import '../data/subscription_models.dart';
import 'subscription_messages.dart';
import 'support_contact.dart';

/// «Оплата истекла» (макет 11): вместо основного приложения, без нижней панели. Инструкция по оплате собирается из
/// `payment` ответа `/me` (нет значения — часть не выводится), контакт поддержки выделяемым текстом с переносом по словам
/// (ссылок и открытия приложений нет). «Проверить оплату» закреплена внизу, как главная кнопка блокировки и «Нет связи»:
/// содержимое прокручивается над ней, поэтому на малой высоте и крупном шрифте кнопка на виду.
class ExpiredScreen extends StatelessWidget {
  const ExpiredScreen({super.key, this.settingsApi});

  final SettingsApi? settingsApi;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return BlocBuilder<AuthCubit, AuthState>(
      builder: (context, state) {
        final inactive = state is AuthSubscriptionInactive ? state : null;
        final payment = inactive?.profile.payment ?? PaymentInfo.empty;
        final notice = paymentNoticeText(inactive?.notice);
        final checking = inactive?.checking ?? false;
        final contact = payment.supportContact;
        return Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      screenPadding,
                      24,
                      screenPadding,
                      screenPadding,
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            CappedScale(
                              child: Semantics(
                                container: true,
                                header: true,
                                child: Text(
                                  expiredTitle,
                                  key: const Key('expired-title'),
                                  style: theme.textTheme.headlineMedium,
                                ),
                              ),
                            ),
                            const SizedBox(height: cardGap),
                            Text(
                              expiredSubtitle,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                height: 22 / 15,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: cardGap),
                            _StepsCard(steps: expiredSteps(payment)),
                            if (settingsApi case final api?) ...[
                              const SizedBox(height: cardGap),
                              BlocProvider(
                                create: (_) => ConsentCubit(api)..load(),
                                child: const _CloudConsentWithdrawal(),
                              ),
                            ],
                            if (contact != null) ...[
                              const SizedBox(height: cardGap),
                              Text(
                                supportCaption,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 4),
                              SupportContactText(
                                contact: contact,
                                style: theme.textTheme.bodyMedium,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    screenPadding,
                    8,
                    screenPadding,
                    screenPadding,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (notice != null) ...[
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                notice,
                                key: const Key('payment-notice'),
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color:
                                      inactive?.notice ==
                                          PaymentCheckNotice.notConfirmed
                                      ? theme.colorScheme.onSurfaceVariant
                                      : theme.colorScheme.error,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (checking)
                            const SizedBox(
                              height: 52,
                              child: Center(child: MoneyLoader.slot()),
                            )
                          else
                            FilledButton(
                              key: const Key('check-payment'),
                              onPressed: () =>
                                  context.read<AuthCubit>().checkPayment(),
                              child: const ButtonLabel(checkPaymentLabel),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CloudConsentWithdrawal extends StatelessWidget {
  const _CloudConsentWithdrawal();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ConsentCubit, ConsentState>(
      builder: (context, state) {
        final cubit = context.read<ConsentCubit>();
        final given = state.consent?.given == true;
        final status = switch (state.status) {
          ConsentStatus.loading => cloudLoadingNote,
          ConsentStatus.failed => cloudFailedValue,
          ConsentStatus.ready => given ? cloudConsentOn : cloudConsentOff,
        };
        if (state.status == ConsentStatus.failed) {
          return TextButton(onPressed: cubit.load, child: ButtonLabel(status));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(liveRegion: true, child: Text(status)),
            if (given)
              TextButton(
                key: const Key('expired-cloud-revoke'),
                onPressed: state.busy ? null : () => cubit.set(false),
                child: const ButtonLabel(cloudRevoke),
              ),
            if (state.notice == ConsentNotice.saveFailed)
              Semantics(
                liveRegion: true,
                child: const Text(cloudRevokeFailedText),
              ),
          ],
        );
      },
    );
  }
}

/// Карточка с шагами (макет: нумерованный список, номер в круге 28 акцентного цвета, текст 15/22). Одна фраза без номера
/// (нечего переводить, «свяжитесь с поддержкой») выводится без круга.
class _StepsCard extends StatelessWidget {
  const _StepsCard({required this.steps});

  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final numbered = steps.length > 1;
    final style = theme.textTheme.bodyMedium?.copyWith(height: 22 / 15);
    return Container(
      key: const Key('expired-steps'),
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (numbered) ...[
                  ExcludeSemantics(
                    child: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: context.palette.accentFill,
                        shape: BoxShape.circle,
                      ),
                      // Цифра в круге не растёт с шрифтом: круг фиксированный, цифра декоративна (шаг прочтёт текст).
                      child: Text(
                        '${i + 1}',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: context.palette.onAccent,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(child: Text(steps[i], style: style)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
