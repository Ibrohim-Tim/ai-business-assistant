import 'dart:io';

import 'package:app/app/money_loader.dart';
import 'package:flutter_test/flutter_test.dart';

// Охрана индикатора загрузки по исходникам: кольца в приложении заменены на MoneyLoader, анимация выключена во всех тестах одной
// настройкой (иначе вечный цикл повесит pumpAndSettle), и включает её только тест самого индикатора.

const String _ring =
    r'CircularProgressIndicator|LinearProgressIndicator|CupertinoActivityIndicator';

List<File> _dart(String dir) =>
    Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

String _code(String text) => text
    .split('\n')
    .map(
      (l) => l.trimLeft().startsWith('//')
          ? ''
          : l.replaceFirst(RegExp(r'\s//.*$'), ''),
    )
    .join('\n');

void main() {
  test('положительный контроль: охрана видит кольца', () {
    expect(
      RegExp(_ring).hasMatch('child: CircularProgressIndicator()'),
      isTrue,
    );
    expect(
      RegExp(_ring)
          .hasMatch(_code('// CircularProgressIndicator\nfinal a = 1;')),
      isFalse,
    );
  });

  test('положительный контроль: охрана видит голую серую заглушку и самодельные блоки', () {
    const bare =
        "color: Theme.of(context).colorScheme.surfaceContainerHighest, child: SkeletonBar(height: 3)";
    expect(bare.contains('surfaceContainerHighest'), isTrue);
    final blocks = RegExp(
      r'\bSkeletonBar\b|\bSkeletonCard\b|\bSkeletonRows\b|\bSkeleton\(',
    );
    expect(blocks.hasMatch('final a = SkeletonBar(height: 3);'), isTrue);
    expect(blocks.hasMatch('final a = Skeleton(child: x);'), isTrue);
    expect(blocks.hasMatch('const InsightCardSkeleton()'), isFalse);
    expect(blocks.hasMatch('const ChartCardSkeleton(rows: 3)'), isFalse);
  });

  test('в lib нет колец загрузки и колец вытягивания; подписи «Загрузка» и индикаторов с числовым размером вручную нет', () {
    const ringsAndPullRings =
        r'CircularProgressIndicator|LinearProgressIndicator|CupertinoActivityIndicator|CupertinoSliverRefreshControl|RefreshProgressIndicator';
    for (final f in _dart('lib')) {
      final code = _code(f.readAsStringSync());
      expect(RegExp(ringsAndPullRings).hasMatch(code), isFalse, reason: f.path);
      // голого RefreshIndicator нет нигде, кроме общего PullToRefresh (там без кольца: noSpinner)
      if (f.path != 'lib/app/pull_to_refresh.dart') {
        expect(
          RegExp(r'RefreshIndicator[.(]').hasMatch(code),
          isFalse,
          reason: f.path,
        );
      }
      // своих подписей «Загрузка» и своих индикаторов с числовым размером нет: подпись даёт константа moneyLoaderLabel
      if (f.path != 'lib/app/money_loader.dart') {
        expect(
          RegExp(r"label:\s*'Загрузка'").hasMatch(code),
          isFalse,
          reason: f.path,
        );
        expect(
          RegExp(r'MoneyLoader\(').hasMatch(code),
          isFalse,
          reason:
              '${f.path}: размер только через MoneyLoader.screen/inButton/slot/pull',
        );
      }
    }
    final pull = File('lib/app/pull_to_refresh.dart').readAsStringSync();
    expect(_code(pull), contains('RefreshIndicator.noSpinner('));
    expect(_code(pull), isNot(contains('RefreshIndicator(')));
    // прозрачный цвет кольца взводит обновление от любого сдвига у начала списка (см. docstring PullToRefresh)
    expect(_code(pull), isNot(contains('Colors.transparent')));
    expect(pull, contains('MoneyLoader.pull('));
  });

  test('MoneyLoader только в кнопках и в кружке вытягивания; везде, где есть содержимое, серая заглушка с полосой', () {
    String read(String p) => File(p).readAsStringSync();
    const loaderAllowed = {
      'lib/app/money_loader.dart',
      'lib/app/pull_to_refresh.dart',
      'lib/features/auth/ui/code_screen.dart',
      // кнопка «Включить Face ID» пока идёт запрос и пока подключается сессия: индикатор в кнопке
      'lib/features/auth/ui/pin_setup_screens.dart',
      'lib/features/subscription/ui/expired_screen.dart',
      // строка «Выйти» на «Ещё»: пока выход идёт, вместо стрелки индикатор в кнопке
      'lib/features/more/ui/more_screen.dart',
      // строка «Ещё N …» (общая для «Долгов», «Требует проверки» и календаря): пока грузится следующая порция, индикатор в строке
      'lib/app/more_row.dart',
    };
    for (final f in _dart('lib')) {
      if (loaderAllowed.contains(f.path)) continue;
      expect(
        _code(f.readAsStringSync()).contains('MoneyLoader'),
        isFalse,
        reason:
            '${f.path}: на экранах с содержимым индикатора нет, там заглушка',
      );
    }
    // (файл, что должно быть)
    const expected = {
      'lib/features/auth/ui/pin_setup_screens.dart':
          'MoneyLoader.inButton(color: BrandColors.onYellow)',
      'lib/features/auth/ui/code_screen.dart':
          'MoneyLoader.inButton(color: BrandColors.onYellow)',
      'lib/features/subscription/ui/expired_screen.dart': 'MoneyLoader.slot()',
      'lib/features/more/ui/more_screen.dart': 'MoneyLoader.inButton()',
      'lib/app/more_row.dart': 'MoneyLoader.inButton()',
      'lib/features/overview/ui/overview_screen.dart': 'InsightCardSkeleton(',
      'lib/features/deadlines/ui/deadlines_screen.dart':
          'DeadlineCardSkeleton(',
      'lib/features/charts/ui/chart_cards.dart': 'ChartCardSkeleton(',
      'lib/features/charts/ui/chart_details.dart': 'DetailSkeleton(',
      'lib/features/charts/ui/charts_screen.dart': 'ChartCardSkeleton(',
    };
    expected.forEach((path, needle) {
      expect(_code(read(path)), contains(needle), reason: path);
    });
    expect(
      _code(read('lib/features/overview/ui/overview_screen.dart')),
      contains('BalanceCardSkeleton('),
    );
    // потянуть для обновления: общий PullToRefresh на всех четырёх списках
    for (final path in [
      'lib/features/overview/ui/overview_screen.dart',
      'lib/features/deadlines/ui/deadlines_screen.dart',
      'lib/features/charts/ui/charts_screen.dart',
      'lib/app/ui/detail_page.dart',
    ]) {
      expect(_code(read(path)), contains('PullToRefresh('), reason: path);
    }
  });

  test('голых серых заглушек нет: серый цвет заглушки и серые блоки только в skeleton.dart, экраны берут готовые раскладки', () {
    // цвет заглушки темы: только общий виджет
    for (final f in _dart('lib')) {
      final code = _code(f.readAsStringSync());
      if (f.path != 'lib/app/skeleton.dart' && f.path != 'lib/app/theme.dart') {
        expect(
          code.contains('surfaceContainerHighest'),
          isFalse,
          reason: f.path,
        );
      }
      // цвет плашки (он же серый заглушки в палитре) в приложении только в двух плашках-значках, не в заглушках
      if (f.path != 'lib/app/theme.dart') {
        final uses = RegExp(r'AppColors\.note\b').allMatches(code).length;
        final allowed = {
          'lib/features/auth/ui/retry_screen.dart',
          'lib/features/more/ui/more_screen.dart',
        }.contains(f.path);
        expect(uses == 0 || allowed, isTrue, reason: f.path);
      }
      // серые блоки и оболочки заглушек собираются только в skeleton*.dart; экраны ставят готовые раскладки
      if (!f.path.startsWith('lib/app/skeleton')) {
        expect(
          RegExp(
            r'\bSkeletonBar\b|\bSkeletonCard\b|\bSkeletonRows\b|\bSkeleton\(',
          ).hasMatch(code),
          isFalse,
          reason: f.path,
        );
      }
    }
    final skeleton = File('lib/app/skeleton.dart').readAsStringSync();
    expect(skeleton, contains('surfaceContainerHighest'));
    // полоса идёт только при включённой настройке и без «Уменьшить движение»
    expect(skeleton, contains('moneyLoaderAnimationsEnabled'));
    expect(skeleton, contains('MediaQuery.disableAnimationsOf(context)'));
    expect(skeleton, contains('moneyLoaderLabel'));
    expect(skeleton, contains('excludeSemantics: true'));
    // у каждой раскладки внутри один общий Skeleton
    final layouts = File('lib/app/skeleton_layouts.dart').readAsStringSync();
    for (final name in [
      'InsightCardSkeleton',
      'BalanceCardSkeleton',
      'DeadlineCardSkeleton',
      'ChartCardSkeleton',
      'DetailSkeleton',
      'DebtorsSkeleton',
    ]) {
      expect(layouts, contains('class $name extends StatelessWidget'));
    }
  });

  test('в тестах и сквозных тестах ждут MoneyLoader, а не кольцо', () {
    for (final dir in ['test', 'integration_test']) {
      for (final f in _dart(dir)) {
        if (f.path.endsWith('money_loader_guard_test.dart')) continue;
        expect(
          RegExp(_ring).hasMatch(_code(f.readAsStringSync())),
          isFalse,
          reason: f.path,
        );
      }
    }
  });

  test('анимация по умолчанию включена, а во всех тестах выключена одной настройкой', () {
    expect(
      File('lib/app/money_loader.dart').readAsStringSync(),
      contains('bool moneyLoaderAnimationsEnabled = true;'),
    );
    expect(
      File('test/flutter_test_config.dart').readAsStringSync(),
      contains('moneyLoaderAnimationsEnabled = false;'),
    );
    expect(
      moneyLoaderAnimationsEnabled,
      isFalse,
      reason: 'в этом процессе тестов',
    );
  });

  test('сквозные тесты выключают анимацию в e2eLayer до первого действия', () {
    final text = File('integration_test/support/e2e_support.dart')
        .readAsStringSync();
    final layer = text.substring(text.indexOf('Future<void> e2eLayer('));
    final off = layer.indexOf('moneyLoaderAnimationsEnabled = false;');
    expect(off, greaterThan(0));
    expect(off, lessThan(layer.indexOf('E2e(tester, binding')));
  });

  test('включают анимацию только тесты самого индикатора и заглушек, и возвращают настройку', () {
    for (final f in _dart('test')) {
      final text = _code(f.readAsStringSync());
      if (f.path.endsWith('money_loader_test.dart') ||
          f.path.endsWith('skeleton_test.dart') ||
          f.path.endsWith('drifting_icons_test.dart') ||
          f.path.endsWith('code_screen_brand_test.dart') ||
          f.path.endsWith('pin_screens_test.dart') ||
          f.path.endsWith('splash_screen_test.dart') ||
          f.path.endsWith('hero_card_test.dart') ||
          f.path.endsWith('hero_refresh_test.dart') ||
          f.path.endsWith('support/intro_harness.dart') ||
          f.path.endsWith('brand_transitions_test.dart') ||
          f.path.endsWith('transitions_test.dart') ||
          f.path.endsWith('transitions_app_test.dart') ||
          f.path.endsWith('chart_motion_test.dart') ||
          f.path.endsWith('shell_frame_test.dart') ||
          f.path.endsWith('section_view_gate_test.dart') ||
          f.path.endsWith('chunked_column_test.dart') ||
          f.path.endsWith('heavy_screens_test.dart') ||
          f.path.endsWith('store_plate_presence_test.dart') ||
          f.path.endsWith('month_swipe_test.dart') ||
          f.path.endsWith('tax_calendar_swipe_test.dart') ||
          f.path.endsWith('tax_calendar_containment_test.dart') ||
          f.path.endsWith('tax_calendar_selection_test.dart') ||
          f.path.endsWith('open_screen_measure_test.dart') ||
          f.path.endsWith('support/welcome_harness.dart') ||
          f.path.endsWith('money_loader_guard_test.dart') ||
          f.path.endsWith('loader_preview_guard_test.dart')) {
        continue;
      }
      expect(
        text.contains('moneyLoaderAnimationsEnabled = true'),
        isFalse,
        reason: f.path,
      );
    }
    for (final name in [
      'money_loader_test.dart',
      'skeleton_test.dart',
      'brand/drifting_icons_test.dart',
      'brand_transitions_test.dart',
      'transitions_test.dart',
      'transitions_app_test.dart',
      'chart_motion_test.dart',
      'shell_frame_test.dart',
      'section_view_gate_test.dart',
      'chunked_column_test.dart',
      'heavy_screens_test.dart',
      '../features/stores/ui/store_plate_presence_test.dart',
      '../features/tax/ui/month_swipe_test.dart',
      '../features/tax/ui/tax_calendar_swipe_test.dart',
      '../features/tax/ui/tax_calendar_containment_test.dart',
      '../features/tax/ui/tax_calendar_selection_test.dart',
    ]) {
      final own = File('test/app/$name').readAsStringSync();
      expect(
        own,
        contains('moneyLoaderAnimationsEnabled = true;'),
        reason: name,
      );
      expect(
        own,
        contains('addTearDown(() => moneyLoaderAnimationsEnabled = before)'),
        reason: name,
      );
    }
    // общая обвязка тестов слоя приветствия включает анимации и возвращает настройку в `addTearDown`
    final harness = File('test/support/intro_harness.dart').readAsStringSync();
    expect(harness, contains('moneyLoaderAnimationsEnabled = true;'));
    expect(harness, contains('moneyLoaderAnimationsEnabled = before'));
    expect(harness, contains('addTearDown('));
  });
}
