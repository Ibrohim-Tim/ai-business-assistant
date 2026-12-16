import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand_transitions.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/section_view.dart';
import 'package:app/app/skeleton_layouts.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/state/section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Данные экрана придерживаются, пока страница маршрута въезжает: виден скелетон, после конца сдвига он перетекает в данные
// (`SectionView`). Тесты идут на часах виджет-теста, настоящим маршрутом сдвига и темой приложения.

final Key _body = const Key('body');

class _Host extends StatefulWidget {
  const _Host({
    super.key,
    required this.initial,
    required this.reduceMotion,
    this.instantRoute = false,
    this.showSection = true,
  });

  final Section<int> initial;
  final bool reduceMotion;

  /// Маршрут с нулевой длительностью: сдвига нет, анимация «завершена» с самого начала.
  final bool instantRoute;
  final bool showSection;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late Section<int> section = widget.initial;

  late bool showSection = widget.showSection;

  void set(Section<int> next) => setState(() => section = next);

  void show() => setState(() => showSection = true);

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: buildAppTheme().copyWith(
      pageTransitionsTheme: appPageTransitionsTheme(
        reduceMotion: widget.reduceMotion,
      ),
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(disableAnimations: widget.reduceMotion),
      child: child!,
    ),
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          key: const Key('open'),
          onPressed: () => Navigator.of(context).push(
            widget.instantRoute
                ? _InstantRoute(
                    builder: (_) => Scaffold(body: _Page(host: this)),
                  )
                : MaterialPageRoute<void>(
                    builder: (_) => Scaffold(body: _Page(host: this)),
                  ),
          ),
          child: const Text('открыть'),
        ),
      ),
    ),
  );
}

/// Страница без сдвига: как у обычного маршрута, но длительность перехода нулевая (анимация «завершена» с первого кадра).
class _InstantRoute extends MaterialPageRoute<void> {
  _InstantRoute({required super.builder});

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;
}

class _Page extends StatelessWidget {
  const _Page({required this.host});

  final _HostState host;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: host.showSection
        ? SectionView<int>(
            section: host.section,
            onRetry: () {},
            builder: (n) => Text('данные $n', key: _body),
          )
        : const SizedBox(),
  );
}

void main() {
  late bool before;
  setUp(() {
    before = moneyLoaderAnimationsEnabled;
    moneyLoaderAnimationsEnabled = true;
    addTearDown(() => moneyLoaderAnimationsEnabled = before);
  });

  final skeleton = find.byType(DetailSkeleton);

  Future<GlobalKey<_HostState>> open(
    WidgetTester t,
    Section<int> initial, {
    bool reduceMotion = false,
    bool instantRoute = false,
    bool showSection = true,
  }) async {
    final key = GlobalKey<_HostState>();
    await t.pumpWidget(
      _Host(
        key: key,
        initial: initial,
        reduceMotion: reduceMotion,
        instantRoute: instantRoute,
        showSection: showSection,
      ),
    );
    await t.tap(find.byKey(const Key('open')));
    await t.pump();
    return key;
  }

  testWidgets(
    'данные пришли ДО конца перехода: во время сдвига скелетон, после него данные',
    (t) async {
      await open(t, const Section<int>(data: 7));
      await t.pump(const Duration(milliseconds: 1));
      expect(
        find.byKey(_body),
        findsNothing,
        reason: 'кадр 0 сдвига: данных нет',
      );
      expect(skeleton, findsOneWidget);
      await t.pump(detailPushDuration ~/ 2);
      expect(find.byKey(_body), findsNothing, reason: 'середина сдвига');
      expect(skeleton, findsOneWidget);
      // конец сдвига: данные начинают проступать сразу, без паузы и рывка высоты
      await t.pump(detailPushDuration ~/ 2 + const Duration(milliseconds: 20));
      await t.pump(contentFade + const Duration(milliseconds: 20));
      expect(
        find.byKey(_body),
        findsOneWidget,
        reason: 'после сдвига данные есть',
      );
      expect(skeleton, findsNothing, reason: 'скелетон ушёл');
    },
  );

  testWidgets(
    'данные пришли ПОСЛЕ конца перехода: показываются сразу, ожидания нет',
    (t) async {
      final host = await open(t, const Section<int>.loading());
      await t.pump(detailPushDuration + const Duration(milliseconds: 20));
      expect(
        skeleton,
        findsOneWidget,
        reason: 'сдвиг закончен, данных ещё нет',
      );
      host.currentState!.set(const Section<int>(data: 3));
      await t.pump();
      await t.pump(contentFade + const Duration(milliseconds: 20));
      expect(find.byKey(_body), findsOneWidget);
      expect(skeleton, findsNothing);
    },
  );

  testWidgets(
    'данные пришли в середине сдвига: ждут его конца, не показываются раньше',
    (t) async {
      final host = await open(t, const Section<int>.loading());
      await t.pump(detailPushDuration ~/ 2);
      host.currentState!.set(const Section<int>(data: 3));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.byKey(_body), findsNothing);
      await t.pump(detailPushDuration);
      await t.pump(contentFade + const Duration(milliseconds: 20));
      expect(find.byKey(_body), findsOneWidget);
    },
  );

  testWidgets('«Уменьшить движение»: ожидания нет, данные сразу', (t) async {
    await open(t, const Section<int>(data: 7), reduceMotion: true);
    await t.pump();
    expect(find.byKey(_body), findsOneWidget);
    expect(skeleton, findsNothing);
  });

  testWidgets('сбой без данных во время сдвига показывается сразу', (t) async {
    await open(t, const Section<int>(failure: SectionFailure.server));
    await t.pump(const Duration(milliseconds: 1));
    expect(find.text('Повторить'), findsOneWidget);
  });

  testWidgets(
    'вернулись на уже въехавшую страницу: данные не придерживаются заново',
    (t) async {
      final host = await open(t, const Section<int>(data: 1));
      await t.pump(detailPushDuration + const Duration(milliseconds: 20));
      await t.pump(contentFade + const Duration(milliseconds: 40));
      expect(find.byKey(_body), findsOneWidget);
      host.currentState!.set(const Section<int>(data: 2));
      await t.pump();
      expect(
        find.text('данные 2'),
        findsOneWidget,
        reason: 'обновление данных не уходит в скелетон',
      );
      expect(skeleton, findsNothing);
    },
  );

  testWidgets(
    'маршрут без сдвига (нулевая длительность): данные не прячутся навсегда',
    (t) async {
      await open(t, const Section<int>(data: 7), instantRoute: true);
      await t.pump();
      await t.pump();
      await t.pump(contentFade + const Duration(milliseconds: 20));
      expect(find.byKey(_body), findsOneWidget);
      expect(skeleton, findsNothing);
    },
  );

  testWidgets('экран появился уже посреди сдвига: данные тоже ждут его конца', (
    t,
  ) async {
    final host = await open(t, const Section<int>(data: 4), showSection: false);
    await t.pump(detailPushDuration ~/ 2);
    host.currentState!.show();
    await t.pump();
    expect(find.byKey(_body), findsNothing, reason: 'сдвиг ещё идёт');
    expect(skeleton, findsOneWidget);
    await t.pump(detailPushDuration);
    await t.pump(contentFade + const Duration(milliseconds: 20));
    expect(find.byKey(_body), findsOneWidget);
  });
}
