import 'brand/brand_motion.dart'
    show
        cascadeNavRise,
        reduceMotionPageFade,
        tabBarCurve,
        tabBarHideDuration,
        tabBarShowDuration;
import 'brand/hero_stage.dart' show CascadeItem;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'capped_scale.dart';
import 'money_loader.dart' show moneyLoaderAnimationsEnabled;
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
    child: ShellFrame(
      visible: showNavBar,
      body: navigationShell,
      bar: CascadeItem(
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
      ),
    ),
  );
}

/// Каркас оболочки: [body] и панель вкладок [bar], которая уходит и возвращается плавно в такт переходу экрана.
///
/// Раскладка меняется сразу, как и раньше (при [visible] false панель не занимает места, окно прокрутки не растёт на её высоту
/// посреди перехода), а плавность даёт рисование: уходящая панель дорисовывается поверх нижнего края [body], возвращающаяся
/// проступает на своём месте. Панель сдвигается вниз на свою высоту и гаснет за [tabBarHideDuration] (уход) и [tabBarShowDuration]
/// (возврат), кривая [tabBarCurve]. «Уменьшить движение»: только затухание за [reduceMotionPageFade]; флаг анимаций тестов
/// выключен: мгновенно. Пока уходящая панель дорисовывается, она не принимает нажатий.
class ShellFrame extends StatefulWidget {
  const ShellFrame({
    super.key,
    required this.visible,
    required this.body,
    required this.bar,
  });

  final bool visible;
  final Widget body;
  final Widget bar;

  @override
  State<ShellFrame> createState() => _ShellFrameState();
}

class _ShellFrameState extends State<ShellFrame>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.visible ? 1 : 0,
  );

  @override
  void initState() {
    super.initState();
    // уходящая панель снимается с экрана, когда движение закончилось: раскладка сама за анимацией не следит
    // (animateTo всегда идёт «вперёд», поэтому по статусу уход не узнать: смотрим на значение)
    _controller.addStatusListener((_) {
      if (!_controller.isAnimating && _controller.value == 0 && mounted) {
        setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(ShellFrame old) {
    super.didUpdateWidget(old);
    if (old.visible == widget.visible) return;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final wanted = widget.visible ? tabBarShowDuration : tabBarHideDuration;
    final duration = !moneyLoaderAnimationsEnabled
        ? Duration.zero
        : reduce
        ? reduceMotionPageFade
        : wanted;
    final target = widget.visible ? 1.0 : 0.0;
    if (duration == Duration.zero) {
      _controller.value = target;
    } else {
      _controller.animateTo(target, duration: duration, curve: tabBarCurve);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _moving(Widget child) {
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Opacity(
        opacity: _controller.value.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(
            0,
            reduce ? 0 : (1 - _controller.value) * navBarHeight,
          ),
          child: child,
        ),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final fading = !widget.visible && _controller.value > 0;
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          widget.body,
          // уходящая панель: ключ `nav-bar-leaving`, чтобы тест отличал её от панели на месте
          if (fading)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                key: const Key('nav-bar-leaving'),
                child: _moving(widget.bar),
              ),
            ),
        ],
      ),
      bottomNavigationBar: widget.visible ? _moving(widget.bar) : null,
    );
  }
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
