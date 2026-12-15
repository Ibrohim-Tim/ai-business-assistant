import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Охрана границ между фичами (аудит 2026-12-15, этап А4). Фича не импортирует файлы другой фичи, кроме перечисленных ниже: это
// текущее состояние, и список только уменьшается. Новый общий кусок интерфейса кладут в `lib/app/ui/`, общие данные и форматы в
// `lib/core/`. Если импорт чужой фичи неизбежен, строку дописывают сюда в одном коммите с причиной.
//
// Формат строки: «<фича-импортёр> -> <фича>/<путь внутри lib/features/>».
const _allowedCrossFeature = <String>{
  'auth -> overview/bloc/overview_cubit.dart',
  'auth -> subscription/data/subscription_models.dart',
  'charts -> debts/ui/debts_messages.dart',
  'charts -> stores/bloc/stores_cubits.dart',
  'charts -> stores/data/store_scope.dart',
  'charts -> stores/ui/store_filter.dart',
  'control -> charts/ui/chart_colors.dart',
  'debts -> charts/ui/chart_colors.dart',
  'debts -> settings/bloc/settings_cubit.dart',
  'debts -> settings/ui/settings_screen.dart',
  'expenses -> charts/ui/chart_colors.dart',
  'expenses -> charts/ui/charts_messages.dart',
  'expenses -> stores/bloc/stores_cubits.dart',
  'expenses -> stores/data/store_scope.dart',
  'expenses -> stores/ui/store_filter.dart',
  'messages -> control/data/control_models.dart',
  'messages -> control/ui/control_messages.dart',
  'messages -> control/ui/control_widgets.dart',
  'messages -> money/bloc/money_cubit.dart',
  'money -> charts/ui/chart_colors.dart',
  'money -> charts/ui/chart_widgets.dart',
  'more -> auth/bloc/auth_cubit.dart',
  'more -> auth/bloc/auth_state.dart',
  'more -> auth/data/auth_api.dart',
  'more -> control/bloc/control_cubit.dart',
  'more -> control/ui/control_messages.dart',
  'more -> expenses/ui/expenses_messages.dart',
  'more -> money/domain/money_view.dart',
  'more -> stores/bloc/stores_cubits.dart',
  'more -> stores/data/stores_models.dart',
  'more -> subscription/data/subscription_models.dart',
  'more -> subscription/ui/subscription_messages.dart',
  'more -> subscription/ui/support_contact.dart',
  'overview -> stores/bloc/stores_cubits.dart',
  'overview -> stores/data/store_scope.dart',
  'overview -> stores/ui/store_filter.dart',
  'settings -> auth/bloc/auth_cubit.dart',
  'settings -> auth/bloc/auth_state.dart',
  'settings -> auth/data/auth_api.dart',
  'settings -> auth/domain/auto_lock.dart',
  'settings -> auth/domain/pin_attempts.dart',
  'settings -> auth/domain/pin_rules.dart',
  'settings -> auth/ui/auth_messages.dart',
  'settings -> auth/ui/pin_frame.dart',
  'settings -> auth/ui/pin_pad.dart',
  'settings -> deadlines/data/deadlines_models.dart',
  'settings -> messages/data/messages_api.dart',
  'settings -> subscription/ui/support_contact.dart',
  'stores -> charts/ui/chart_colors.dart',
  'stores -> money/bloc/money_cubit.dart',
  'stores -> money/domain/money_view.dart',
  'stores -> money/ui/money_screen.dart',
  'subscription -> auth/bloc/auth_cubit.dart',
  'subscription -> auth/bloc/auth_state.dart',
  'subscription -> auth/ui/auth_messages.dart',
  'subscription -> settings/bloc/consent_cubit.dart',
  'subscription -> settings/data/settings_api.dart',
  'subscription -> settings/ui/settings_messages.dart',
  'tax -> expenses/ui/expenses_messages.dart',
  'tax -> messages/bloc/messages_cubit.dart',
  'tax -> messages/ui/screen_messages.dart',
  'tax -> money/bloc/money_cubit.dart',
  'tax -> money/domain/money_view.dart',
  'tax -> money/ui/money_screen.dart',
  'tax -> settings/bloc/reminder_prefs_cubit.dart',
  'tax -> settings/bloc/reminder_sync.dart',
  'tax -> settings/bloc/settings_cubit.dart',
  'tax -> settings/data/reminder_prefs.dart',
  'tax -> settings/ui/settings_messages.dart',
  'tax -> settings/ui/settings_screen.dart',
};

// `lib/core/` не знает про фичи, кроме трёх файлов Keychain, которым нужны типы из `auth/domain` (заданы текущим состоянием).
const _allowedCoreToFeatures = <String>{
  'core/storage/first_name_store.dart -> features/auth/domain/welcome.dart',
  'core/storage/pin_store.dart -> features/auth/domain/auto_lock.dart',
  'core/storage/pin_store.dart -> features/auth/domain/pin_hasher.dart',
};

// `lib/app/ui/` (общие виджеты) берёт у фич только строки и палитру диаграмм, нужные каркасу экранов-деталей.
const _allowedAppUiToFeatures = <String>{
  'app/ui/detail_page.dart -> features/charts/ui/chart_colors.dart',
  'app/ui/detail_page.dart -> features/charts/ui/charts_messages.dart',
  'app/ui/detail_page.dart -> features/overview/ui/overview_messages.dart',
};

final _importLine = RegExp(
  r"^\s*(?:import|export)\s+'([^']+)'",
  multiLine: true,
);

/// Нормализует путь импорта относительно файла [from] (оба пути внутри `lib/`, разделитель `/`).
String? _resolve(String from, String import) {
  if (import.startsWith('dart:')) return null;
  if (import.startsWith('package:')) {
    return import.startsWith('package:app/')
        ? import.substring('package:app/'.length)
        : null;
  }
  final parts = from.split('/')..removeLast();
  for (final seg in import.split('/')) {
    if (seg == '..') {
      parts.removeLast();
    } else if (seg != '.') {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

Iterable<(String, String)> _imports(String dir) sync* {
  for (final f in Directory('lib/$dir').listSync(recursive: true)) {
    if (f is! File || !f.path.endsWith('.dart')) continue;
    final rel = f.path.substring('lib/'.length);
    for (final m in _importLine.allMatches(f.readAsStringSync())) {
      final target = _resolve(rel, m.group(1)!);
      if (target != null) yield (rel, target);
    }
  }
}

void main() {
  test('фича не импортирует файлы другой фичи вне списка', () {
    final found = <String>{};
    for (final (file, target) in _imports('features')) {
      final a = file.split('/')[1];
      final tp = target.split('/');
      if (tp[0] == 'features' && tp[1] != a) {
        found.add('$a -> ${tp.skip(1).join('/')}');
      }
    }
    expect(
      found.difference(_allowedCrossFeature),
      isEmpty,
      reason:
          'новый импорт чужой фичи: общий виджет положите в lib/app/ui, общее '
          'для данных в lib/core, иначе внесите строку в список с причиной',
    );
    expect(
      _allowedCrossFeature.difference(found),
      isEmpty,
      reason: 'импорт исчез: уберите строку из списка, он должен уменьшаться',
    );
  });

  test('core не знает про фичи вне списка', () {
    final found = <String>{
      for (final (file, target) in _imports('core'))
        if (target.startsWith('features/')) '$file -> $target',
    };
    expect(found, _allowedCoreToFeatures);
  });

  test('общие виджеты app/ui берут у фич только перечисленное', () {
    final found = <String>{
      for (final (file, target) in _imports('app'))
        if (file.startsWith('app/ui/') && target.startsWith('features/'))
          '$file -> $target',
    };
    expect(found, _allowedAppUiToFeatures);
  });

  test('шаблон импорта находит и относительные, и пакетные пути', () {
    // положительный контроль охраны: разбор путей работает на известных примерах
    expect(
      _resolve(
        'features/tax/ui/tax_screens.dart',
        '../../money/domain/money_view.dart',
      ),
      'features/money/domain/money_view.dart',
    );
    expect(
      _resolve('app/ui/x.dart', 'package:app/features/a/ui/b.dart'),
      'features/a/ui/b.dart',
    );
    expect(_resolve('app/ui/x.dart', 'package:flutter/material.dart'), isNull);
    expect(_resolve('app/ui/x.dart', 'dart:io'), isNull);
    expect(
      _importLine.allMatches("import 'a.dart';\nexport 'b.dart';").length,
      2,
    );
  });
}
