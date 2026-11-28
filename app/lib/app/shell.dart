import 'brand/brand_motion.dart' show cascadeNavRise;
import 'brand/hero_stage.dart' show CascadeItem;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'capped_scale.dart';
import 'theme.dart';

/// Предел масштаба подписи вкладки: подпись под значком в панели высотой 64 не растёт дальше 1,3 (как у системной панели
/// вкладок), а если слово и так не влезает по ширине вкладки, подпись уменьшается, но не рвётся посреди слова.
const double navLabelMaxTextScale = 1.3;

/// Идентификатор узла семантики каждой вкладки панели. По нему слой 5 отличает подпись вкладки от любого другого текста:
/// пиксельная проверка контраста Flutter пропускает только такие узлы, а их контраст считается точно по цветам
/// (`integration_test/support/nav_contrast.dart`). Новая вкладка получает идентификатор сама, потому что он задан здесь.
const String navTabSemanticsId = 'app-nav-tab';

/// Высота панели вкладок (макет).
const double navBarHeight = 64;

/// Одна вкладка. [emphasized] — центральное действие (круглая акцентная кнопка, как «Чат» в макете): значок в круге 40
/// вместо простого значка, подпись та же.
class NavDestination {
  const NavDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.emphasized = false,
    this.keyName,
    this.semanticsLabel,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool emphasized;

  /// Имя для `Key('nav-<имя>')`; по умолчанию подпись.
  final String? keyName;

  /// Как вкладку читает VoiceOver, если видимая подпись для голоса не годится («ИИ» прочиталось бы по буквам); по умолчанию
  /// подпись. Видимая подпись и ключ остаются прежними.
  final String? semanticsLabel;
}

/// Вкладки приложения по порядку ветвей роутера: Обзор · Графики · ИИ · Сроки · Ещё. «ИИ» стоит по центру и выделена
/// (`emphasized`, круглая акцентная кнопка), VoiceOver читает её «Спросить ИИ»; индексы нигде не зашиты, вкладка находится
/// по `keyName` (`Key('nav-<имя>')`).
const List<NavDestination> appDestinations = [
  NavDestination(
    label: 'Обзор',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home_rounded,
  ),
  NavDestination(
    label: 'Графики',
    icon: Icons.bar_chart_outlined,
    selectedIcon: Icons.bar_chart_rounded,
  ),
  NavDestination(
    label: 'ИИ',
    semanticsLabel: 'Спросить ИИ',
    icon: Icons.auto_awesome_outlined,
    selectedIcon: Icons.auto_awesome_rounded,
    emphasized: true,
  ),
  NavDestination(
    label: 'Сроки',
    icon: Icons.calendar_today_outlined,
    selectedIcon: Icons.calendar_month_rounded,
  ),
  NavDestination(
    label: 'Ещё',
    icon: Icons.more_horiz_rounded,
    selectedIcon: Icons.more_horiz_rounded,
  ),
];

/// Оболочка с нижней навигацией. Состояние вкладок сохраняет `StatefulShellRoute` (у каждой ветки свой навигатор:
/// возврат на вкладку показывает её как была, с прокруткой и загруженными данными). Повторный тап по текущей вкладке
/// возвращает её к начальному экрану.
class AppShell extends StatelessWidget {
  const AppShell({
    super.key,
    required this.navigationShell,
    this.destinations = appDestinations,
    this.showNavBar = true,
  });

  final StatefulNavigationShell navigationShell;
  final List<NavDestination> destinations;

  /// Скрыта на деталях графиков (макеты 2–5: у деталей панели вкладок нет, возврат кнопкой «назад»).
  final bool showNavBar;

  @override
  Widget build(BuildContext context) => NavBarScope(
    visible: showNavBar,
    child: Scaffold(
      body: navigationShell,
      bottomNavigationBar: showNavBar
          ? CascadeItem(
              index: 4,
              rise: cascadeNavRise,
              child: AppNavBar(
                destinations: destinations,
                currentIndex: navigationShell.currentIndex,
                onSelect: (index) => navigationShell.goBranch(
                  index,
                  initialLocation: index == navigationShell.currentIndex,
                ),
              ),
            )
          : null,
    ),
  );
}

/// Показана ли панель вкладок. Экран под подробностями («Обзор») читает это, чтобы его окно прокрутки не росло на высоту панели,
/// пока панель скрыта: иначе список, прокрученный до конца, при возврате оказывался бы сдвинутым на 64 pt.
class NavBarScope extends InheritedWidget {
  const NavBarScope({super.key, required this.visible, required super.child});

  final bool visible;

  /// Без оболочки (экран сам по себе в тестах) панель считается показанной.
  static bool visibleOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NavBarScope>()?.visible ??
      true;

  @override
  bool updateShouldNotify(NavBarScope old) => visible != old.visible;
}

/// Панель вкладок: высота 64, белая, линия сверху, у каждой вкладки значок и подпись под ним, выбранная акцентом и
/// жирнее; цель касания — вся вкладка (ширина поровну, высота 64).
class AppNavBar extends StatelessWidget {
  const AppNavBar({
    super.key,
    required this.destinations,
    required this.currentIndex,
    required this.onSelect,
  });

  final List<NavDestination> destinations;
  final int currentIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: context.palette.card),
    // Линия сверху рисуется поверх и места не занимает: вся панель ровно 64 (макет), а не 64 плюс линия.
    foregroundDecoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.palette.cardBorder)),
    ),
    child: SafeArea(
      top: false,
      child: SizedBox(
        height: navBarHeight,
        child: Row(
          children: [
            for (var i = 0; i < destinations.length; i++)
              Expanded(
                child: _NavItem(
                  destination: destinations[i],
                  selected: i == currentIndex,
                  onTap: () => onSelect(i),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final NavDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final color = selected || destination.emphasized
        ? palette.accent
        : palette.textSecondary;
    final icon = selected ? destination.selectedIcon : destination.icon;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      identifier: navTabSemanticsId,
      label: destination.semanticsLabel ?? destination.label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: Key('nav-${destination.keyName ?? destination.label}'),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (destination.emphasized)
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: palette.accentFill,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 24, color: palette.onAccent),
              )
            else
              Icon(icon, size: 24, color: color),
            const SizedBox(height: 2),
            CappedScale(
              maxScale: navLabelMaxTextScale,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    destination.label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      height: 16 / 12,
                      color: color,
                      fontWeight: selected || destination.emphasized
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
