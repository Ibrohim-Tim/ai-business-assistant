import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/app_version.dart';
import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/detail_top_bar.dart';
import '../../../app/theme.dart';
import '../../../core/storage/settings_store.dart';
import '../../charts/ui/chart_details.dart' show DetailBack;
import '../../auth/bloc/auth_cubit.dart';
import '../../auth/bloc/auth_state.dart';
import '../../subscription/ui/support_contact.dart';
import '../../../app/router.dart' show settingsPinPath;
import '../../auth/domain/auto_lock.dart';
import '../../../core/network/api_error.dart';
import '../../../core/notifications/reminder_scheduler.dart';
import '../../auth/data/auth_api.dart' show ClientSettings;
import '../bloc/consent_cubit.dart';
import '../bloc/reminder_sync.dart';
import '../bloc/security_cubit.dart';
import '../data/settings_api.dart';
import '../bloc/settings_cubit.dart';
import '../domain/settings_catalog.dart';
import 'settings_messages.dart';

const String settingsTitle = 'Настройки';
const String settingsSearchHint = 'Найти настройку';
const String settingsSearchClear = 'Очистить поиск';
const String settingsNothingFound = 'Ничего не найдено';
const String settingsNothingFoundHint =
    'Попробуйте другое слово: например, «тема» или «версия»';
const String settingsBackLabel = 'Ещё';
const String settingsBackSemantics = 'Назад к разделу «Ещё»';
const String aboutTitle = 'О приложении';
const String aboutVersionLabel = 'Версия';
const String aboutSupportLabel = 'Поддержка';

/// Экран «Настройки»: поле «Найти настройку» и разделы со строками. В каталоге только работающие настройки
/// ([settingsCatalog]); поиск показывает подходящие строки и только те разделы, где они есть. Выбор значения открывается
/// листом снизу, галочка на текущем. Запрос нигде не сохраняется.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.api});

  /// Запросы настроек на сервере (согласие на облако); без него строка согласия неактивна (тесты других экранов).
  final SettingsApi? api;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _query = TextEditingController();
  final ScrollController _scroll = ScrollController();
  late final SecurityCubit _security = SecurityCubit(context.read<AuthCubit>())
    ..load();
  late final ConsentCubit? _consent = widget.api == null
      ? null
      : (ConsentCubit(widget.api!)..load());

  @override
  void dispose() {
    _scroll.dispose();
    _query.dispose();
    _security.close();
    _consent?.close();
    super.dispose();
  }

  /// Откуда открыты настройки, если не из «Ещё» (например, с экрана «Долги»): точка входа кладёт свою кнопку в `extra`.
  DetailBack? _backHint(BuildContext context) {
    try {
      final extra = GoRouterState.of(context).extra;
      return extra is DetailBack ? extra : null;
    } on GoError {
      return null;
    }
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(_backHint(context)?.fallbackPath ?? '/more');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final found = searchSettings(_query.text);
    final sections = <String>[
      for (final e in found)
        if (!_isSeenBefore(found, e)) e.section,
    ];
    return BlocProvider<SecurityCubit>.value(
      value: _security,
      child: BlocListener<SecurityCubit, SecuritySettings>(
        listenWhen: (a, b) => b.notice != null && a.notice != b.notice,
        listener: _showSecurityNotice,
        child: _ConsentNotices(
          cubit: _consent,
          child: Scaffold(
            body: SafeArea(
              bottom: false,
              child: Column(
                children: [
                  DetailTopBar(
                    backLabel: _backHint(context)?.label ?? settingsBackLabel,
                    backSemanticLabel:
                        _backHint(context)?.semanticLabel ??
                        settingsBackSemantics,
                    onBack: _back,
                    title: settingsTitle,
                    controller: _scroll,
                    backKey: const Key('settings-back'),
                  ),
                  Expanded(
                    child: ListView(
                      controller: _scroll,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: EdgeInsets.fromLTRB(
                        screenPadding,
                        4,
                        screenPadding,
                        24 + MediaQuery.paddingOf(context).bottom,
                      ),
                      children: [
                        CappedScale(
                          child: Semantics(
                            container: true,
                            header: true,
                            child: Text(
                              settingsTitle,
                              key: const Key('settings-title'),
                              style: theme.textTheme.headlineLarge,
                            ),
                          ),
                        ),
                        const SizedBox(height: cardGap),
                        _SearchField(
                          controller: _query,
                          onChanged: (_) => setState(() {}),
                          onClear: () => setState(_query.clear),
                        ),
                        const SizedBox(height: cardGap),
                        if (found.isEmpty)
                          const _NothingFound()
                        else
                          for (final section in sections) ...[
                            _SectionLabel(section),
                            const SizedBox(height: 6),
                            _SectionCard(
                              rows: [
                                for (final e in found)
                                  if (e.section == section) _rowFor(context, e),
                              ],
                            ),
                            const SizedBox(height: cardGap),
                          ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static bool _isSeenBefore(List<SettingEntry> found, SettingEntry e) =>
      found.indexWhere((x) => x.section == e.section) != found.indexOf(e);

  Widget _rowFor(BuildContext context, SettingEntry e) {
    final settings = context.watch<SettingsCubit>().state;
    return switch (e.id) {
      SettingId.theme => SettingRow(
        key: const Key('setting-theme'),
        title: e.title,
        value: themeLabel(settings.theme),
        onTap: () => _chooseTheme(context, settings.theme),
      ),
      SettingId.textSize => SettingRow(
        key: const Key('setting-text-size'),
        title: e.title,
        value: textSizeLabel(settings.textSize),
        onTap: () => _chooseTextSize(context, settings.textSize),
      ),
      SettingId.changePin => SettingRow(
        key: const Key('setting-change-pin'),
        title: e.title,
        value: changePinValue,
        onTap: () => _openChangePin(context),
      ),
      SettingId.faceId => BlocBuilder<SecurityCubit, SecuritySettings>(
        bloc: _security,
        builder: (context, s) => SettingSwitchRow(
          key: const Key('setting-face-id'),
          title: e.title,
          value: s.faceIdEnabled,
          note: s.loaded && !s.faceIdAvailable && !s.faceIdEnabled
              ? faceIdUnavailableNote
              : null,
          onChanged:
              !s.loaded || s.busy || (!s.faceIdAvailable && !s.faceIdEnabled)
              ? null
              : _security.setFaceId,
        ),
      ),
      SettingId.autoLock => BlocBuilder<SecurityCubit, SecuritySettings>(
        bloc: _security,
        builder: (context, s) => SettingRow(
          key: const Key('setting-auto-lock'),
          title: e.title,
          value: autoLockLabel(s.autoLock),
          onTap: () => _chooseAutoLock(context, s.autoLock),
        ),
      ),
      SettingId.hideAmounts => SettingSwitchRow(
        key: const Key('setting-hide-amounts'),
        title: e.title,
        value: settings.hideAmounts,
        note: hideAmountsNote,
        onChanged: context.read<SettingsCubit>().setHideAmounts,
      ),
      SettingId.reminders => SettingRow(
        key: const Key('setting-reminders'),
        title: e.title,
        value: reminderLabel(settings.reminders),
        onTap: () => _chooseReminders(context, settings.reminders),
      ),
      SettingId.listSort => SettingRow(
        key: const Key('setting-list-sort'),
        title: e.title,
        value: listSortLabel(settings.listSort),
        onTap: () => _chooseListSort(context, settings.listSort),
      ),
      SettingId.termSuppliers ||
      SettingId.termCustomers => BlocBuilder<AuthCubit, AuthState>(
        builder: (context, auth) {
          final suppliers = e.id == SettingId.termSuppliers;
          final cs = auth is AuthAuthenticated
              ? auth.profile.settings
              : const ClientSettings();
          final days = suppliers
              ? cs.paymentTermSuppliersDays
              : cs.paymentTermCustomersDays;
          return SettingRow(
            key: Key(
              suppliers ? 'setting-term-suppliers' : 'setting-term-customers',
            ),
            title: e.title,
            value: termDaysLabel(days),
            onTap: () =>
                _chooseTerm(context, suppliers: suppliers, current: days),
          );
        },
      ),
      SettingId.cloud => _cloudRow(context, e),
      SettingId.support => SettingRow(
        key: const Key('setting-support'),
        title: e.title,
        value: _supportContact(context) ?? supportNoContact,
        onTap: () => _showSupport(context),
      ),
      SettingId.about => SettingRow(
        key: const Key('setting-about'),
        title: e.title,
        value: appVersion,
        onTap: () => _showAbout(context),
      ),
    };
  }

  Future<void> _chooseTheme(BuildContext context, ThemeChoice current) async {
    final cubit = context.read<SettingsCubit>();
    final picked = await showChoiceSheet<ThemeChoice>(
      context,
      title: 'Тема',
      options: ThemeChoice.values,
      current: current,
      labelOf: themeLabel,
      keyPrefix: 'theme',
    );
    if (picked != null) await cubit.setTheme(picked);
  }

  Future<void> _chooseTextSize(
    BuildContext context,
    TextSizeChoice current,
  ) async {
    final cubit = context.read<SettingsCubit>();
    final picked = await showChoiceSheet<TextSizeChoice>(
      context,
      title: 'Размер текста',
      options: TextSizeChoice.values,
      current: current,
      labelOf: textSizeLabel,
      keyPrefix: 'text-size',
    );
    if (picked != null) await cubit.setTextSize(picked);
  }

  Future<void> _openChangePin(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final changed = await context.push<bool>(settingsPinPath);
    if (changed == true) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text(changePinDone)));
    }
  }

  Future<void> _chooseAutoLock(BuildContext context, AutoLock current) async {
    final picked = await showChoiceSheet<AutoLock>(
      context,
      title: autoLockTitle,
      note: autoLockSheetNote,
      options: AutoLock.values,
      current: current,
      labelOf: autoLockLabel,
      keyPrefix: 'auto-lock',
    );
    if (picked != null) await _security.setAutoLock(picked);
  }

  void _showSecurityNotice(BuildContext context, SecuritySettings s) {
    final text = switch (s.notice) {
      SecurityNotice.faceIdNotConfirmed => faceIdNotConfirmedText,
      SecurityNotice.saveFailed => securitySaveFailedText,
      null => null,
    };
    if (text == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    _security.noticeShown();
  }

  String? _supportContact(BuildContext context) {
    final auth = context.read<AuthCubit>().state;
    final contact = auth is AuthAuthenticated
        ? auth.profile.payment.supportContact
        : null;
    return (contact == null || contact.isEmpty) ? null : contact;
  }

  Future<void> _showSupport(BuildContext context) {
    final contact = _supportContact(context);
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              screenPadding,
              16,
              screenPadding,
              24,
            ),
            child: Column(
              key: const Key('support-sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CappedScale(
                  child: Semantics(
                    container: true,
                    header: true,
                    child: Text(
                      supportTitle,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (contact == null)
                  Text(supportSheetNoContact, style: theme.textTheme.bodyMedium)
                else
                  SupportContactText(
                    contact: contact,
                    style: theme.textTheme.bodyMedium,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _cloudRow(BuildContext context, SettingEntry e) {
    final cubit = _consent;
    if (cubit == null) {
      return SettingSwitchRow(
        key: const Key('setting-cloud'),
        title: e.title,
        value: false,
        note: cloudUnavailableNote,
        onChanged: null,
      );
    }
    return BlocBuilder<ConsentCubit, ConsentState>(
      bloc: cubit,
      builder: (context, s) {
        if (s.status == ConsentStatus.failed) {
          return SettingRow(
            key: const Key('setting-cloud'),
            title: e.title,
            value: cloudFailedValue,
            onTap: cubit.load,
          );
        }
        final given = s.consent?.given ?? false;
        return SettingSwitchRow(
          key: const Key('setting-cloud'),
          title: e.title,
          value: given,
          note: s.status == ConsentStatus.loading
              ? cloudLoadingNote
              : (given ? null : cloudOffNote),
          onChanged: s.status != ConsentStatus.ready || s.busy
              ? null
              : (on) => on ? _askConsent(context, cubit) : cubit.set(false),
        );
      },
    );
  }

  Future<void> _askConsent(BuildContext context, ConsentCubit cubit) async {
    final agreed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _CloudConsentSheet(),
    );
    if (agreed == true) await cubit.set(true);
  }

  Future<void> _chooseListSort(
    BuildContext context,
    ListSortChoice current,
  ) async {
    final cubit = context.read<SettingsCubit>();
    final picked = await showChoiceSheet<ListSortChoice>(
      context,
      title: listSortTitle,
      options: ListSortChoice.values,
      current: current,
      labelOf: listSortLabel,
      keyPrefix: 'list-sort',
    );
    if (picked != null) await cubit.setListSort(picked);
  }

  Future<void> _chooseTerm(
    BuildContext context, {
    required bool suppliers,
    required int current,
  }) async {
    final api = widget.api;
    final auth = context.read<AuthCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final options = {...termChoices, current}.toList()..sort();
    final picked = await showChoiceSheet<int>(
      context,
      title: suppliers ? termSuppliersTitle : termCustomersTitle,
      note: termSheetNote,
      options: options,
      current: current,
      labelOf: termDaysLabel,
      keyPrefix: suppliers ? 'term-suppliers' : 'term-customers',
    );
    if (picked == null || picked == current) return;
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    if (api == null) {
      say(termUnavailableText);
      return;
    }
    try {
      final next = await api.setPaymentTerms(
        suppliersDays: suppliers ? picked : null,
        customersDays: suppliers ? null : picked,
      );
      auth.applyClientSettings(next);
    } on ApiAccessClosed {
      // экран данных уже уходит
    } on Object {
      say(termSaveFailedText);
    }
  }

  Future<void> _chooseReminders(BuildContext context, ReminderChoice current) =>
      chooseReminders(context);

  Future<void> _showAbout(BuildContext context) {
    final auth = context.read<AuthCubit>().state;
    final contact = auth is AuthAuthenticated
        ? auth.profile.payment.supportContact
        : null;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AboutSheet(contact: contact),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // Заливка поля лежит под самим полем (как в чате): подсказка читается на карточке, а не на фоне экрана.
    return Container(
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(controlRadius),
      ),
      child: TextField(
        key: const Key('settings-search'),
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          hintText: settingsSearchHint,
          filled: false,
          prefixIcon: ExcludeSemantics(
            child: Icon(Icons.search_rounded, color: p.hint),
          ),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  key: const Key('settings-search-clear'),
                  tooltip: settingsSearchClear,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: onClear,
                  icon: const Icon(Icons.close_rounded),
                ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: CappedScale(
        child: Semantics(
          container: true,
          header: true,
          child: Text(
            text,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.rows});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: cardDecoration(context),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, thickness: 1),
            rows[i],
          ],
        ],
      ),
    );
  }
}

class _NothingFound extends StatelessWidget {
  const _NothingFound();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 8),
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Column(
          key: const Key('settings-empty'),
          children: [
            Text(
              settingsNothingFound,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              settingsNothingFoundHint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Строка настройки: подпись, текущее значение и стрелка; высота не меньше 52, нажимается вся строка. Читается как одна кнопка
/// «подпись, значение».
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.title,
    required this.value,
    required this.onTap,
  });

  final String title;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: '$title, $value',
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
                Expanded(
                  flex: 3,
                  child: Text(
                    title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  flex: 2,
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: scaledIconSize(context, 24),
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

/// Строка с переключателем: подпись, под ней при необходимости пояснение; высота не меньше 52, нажимается вся строка. Читается как один
/// переключатель «подпись, включён/выключен». [onChanged] пусто — строка неактивна (читается как недоступная).
class SettingSwitchRow extends StatelessWidget {
  const SettingSwitchRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.note,
  });

  final String title;
  final bool value;
  final String? note;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onChanged != null;
    void toggle() => onChanged?.call(!value);
    return Semantics(
      container: true,
      toggled: value,
      enabled: enabled,
      label: note == null ? title : '$title. $note',
      excludeSemantics: true,
      onTap: enabled ? toggle : null,
      child: InkWell(
        onTap: enabled ? toggle : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (note != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          note!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                ExcludeSemantics(
                  child: Switch(value: value, onChanged: onChanged),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Лист выбора одного значения из списка: строки не ниже 52, на текущем галочка и «выбрано» для чтения с экрана. Возвращает выбор
/// или null, если лист закрыли.
Future<T?> showChoiceSheet<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required T current,
  required String Function(T) labelOf,
  required String keyPrefix,
  String? note,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            screenPadding,
            16,
            screenPadding,
            16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CappedScale(
                child: Semantics(
                  container: true,
                  header: true,
                  child: Text(title, style: theme.textTheme.titleLarge),
                ),
              ),
              if (note != null) ...[
                const SizedBox(height: 4),
                Text(
                  note,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              for (final option in options)
                _ChoiceRow(
                  key: Key('$keyPrefix-${_keyOf(option)}'),
                  label: labelOf(option),
                  selected: option == current,
                  onTap: () => Navigator.of(sheetContext).pop(option),
                ),
            ],
          ),
        ),
      );
    },
  );
}

String _keyOf(Object? option) => option is Enum ? option.name : '$option';

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Row(
            children: [
              Expanded(
                child: ButtonLabel(label, alignment: Alignment.centerLeft),
              ),
              if (selected)
                Icon(
                  Icons.check_rounded,
                  size: scaledIconSize(context, 24),
                  color: context.palette.accent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AboutSheet extends StatelessWidget {
  const _AboutSheet({required this.contact});

  final String? contact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.colorScheme.onSurfaceVariant;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          screenPadding,
          16,
          screenPadding,
          24,
        ),
        child: Column(
          key: const Key('about-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CappedScale(
              child: Semantics(
                container: true,
                header: true,
                child: Text(aboutTitle, style: theme.textTheme.titleLarge),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              aboutVersionLabel,
              style: theme.textTheme.titleSmall?.copyWith(color: secondary),
            ),
            const SizedBox(height: 2),
            Text(
              '$appVersion ($appBuild)',
              key: const Key('about-version'),
              style: theme.textTheme.bodyMedium,
            ),
            if (contact != null) ...[
              const SizedBox(height: 16),
              Text(
                aboutSupportLabel,
                style: theme.textTheme.titleSmall?.copyWith(color: secondary),
              ),
              const SizedBox(height: 2),
              SupportContactText(
                contact: contact!,
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Показывает сообщения о согласии на облако (запись не удалась, текст сменился) один раз каждое.
class _ConsentNotices extends StatelessWidget {
  const _ConsentNotices({required this.cubit, required this.child});

  final ConsentCubit? cubit;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = cubit;
    if (c == null) return child;
    return BlocListener<ConsentCubit, ConsentState>(
      bloc: c,
      listenWhen: (a, b) => b.notice != null && a.notice != b.notice,
      listener: (context, s) {
        final text = switch (s.notice) {
          ConsentNotice.saveFailed => cloudSaveFailedText,
          ConsentNotice.textChanged => cloudTextChangedText,
          null => null,
        };
        if (text == null) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(text)));
        c.noticeShown();
      },
      child: child,
    );
  }
}

/// Текст согласия на отправку данных в облако и две кнопки. Пометка «на проверке» остаётся, пока владелец не снял её.
class _CloudConsentSheet extends StatelessWidget {
  const _CloudConsentSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          screenPadding,
          16,
          screenPadding,
          16,
        ),
        child: Column(
          key: const Key('cloud-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CappedScale(
              child: Semantics(
                container: true,
                header: true,
                child: Text(cloudSheetTitle, style: theme.textTheme.titleLarge),
              ),
            ),
            const SizedBox(height: 12),
            Text(cloudSheetBody, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 8),
            Text(
              cloudDraftNote,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('cloud-agree'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const ButtonLabel(cloudAgree),
            ),
            const SizedBox(height: 8),
            TextButton(
              key: const Key('cloud-cancel'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const ButtonLabel(cloudCancel),
            ),
          ],
        ),
      ),
    );
  }
}

/// Выбор напоминаний о сроках: один и тот же для «Настроек» и «Налогового календаря». Разрешение системы просится при включении; без него
/// напоминания не включаются.
Future<void> chooseReminders(BuildContext context) async {
  final settings = context.read<SettingsCubit>();
  final sync = context.read<ReminderSync>();
  final messenger = ScaffoldMessenger.of(context);
  final current = settings.state.reminders;
  final picked = await showChoiceSheet<ReminderChoice>(
    context,
    title: remindersTitle,
    note: remindersSheetNote,
    options: ReminderChoice.values,
    current: current,
    labelOf: reminderLabel,
    keyPrefix: 'reminders',
  );
  if (picked == null || picked == current) return;
  if (picked.enabled) {
    final permission = await sync.requestPermission();
    if (permission != ReminderPermission.granted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              permission == ReminderPermission.denied
                  ? remindersDeniedText
                  : remindersUnavailableText,
            ),
          ),
        );
      return;
    }
  }
  await settings.setReminders(picked);
}
