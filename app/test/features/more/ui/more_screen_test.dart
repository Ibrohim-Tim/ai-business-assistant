import 'dart:async';

import 'package:app/app/theme.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/more/ui/more_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';
import '../../../support/word_checks.dart';
import '../../../support/logout_helpers.dart';

const double maxIosScale = 3.1176;
const List<double> widths = [360, 402];
const List<double> scales = [1.0, 2.0, maxIosScale];

class Screen {
  Screen(this.auth, this.fixture);

  final AuthCubit auth;
  final AuthFixture fixture;
}

Future<Screen> pumpMore(
  WidgetTester tester, {
  ClientProfile profile = testProfile,
  Size size = const Size(402, 874),
  double textScale = 1.0,
  AuthFixture? fixture,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final f = fixture ?? AuthFixture();
  when(() => f.api.me()).thenAnswer((_) async => profile);
  final auth = f.cubit();
  addTearDown(auth.close);
  await auth.startUnlocked();
  await tester.pumpWidget(
    BlocProvider<AuthCubit>.value(
      value: auth,
      child: MaterialApp(theme: buildAppTheme(), home: const MoreScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return Screen(auth, f);
}

void main() {
  setUpAll(loadRoboto);

  group('содержимое', () {
    testWidgets('заголовок, организация и сфера из /me, «Выйти»', (
      tester,
    ) async {
      await pumpMore(tester);
      expect(find.text('Ещё'), findsOneWidget);
      expect(find.text('ООО Ромашка'), findsOneWidget);
      expect(find.text('Розница'), findsOneWidget);
      expect(find.text('Выйти'), findsOneWidget);
    });

    testWidgets(
      'в /me нет ни подписки, ни реквизитов: блока подписки, СБП, поддержки и «Финансов» нет (пустых строк тоже)',
      (tester) async {
        await pumpMore(tester);
        for (final text in [
          'Подписка',
          'Активна',
          'Следующая оплата',
          'СБП',
          'Поддержка',
          'Финансы',
        ]) {
          expect(find.textContaining(text), findsNothing, reason: text);
        }
        expect(find.byType(Divider), findsNothing);
      },
    );

    testWidgets('сферы нет — строки сферы нет, название на месте', (
      tester,
    ) async {
      await pumpMore(
        tester,
        profile: const ClientProfile(name: 'ИП Петров', industry: ''),
      );
      expect(find.text('ИП Петров'), findsOneWidget);
      expect(find.byKey(const Key('company-industry')), findsNothing);
    });

    testWidgets(
      'вид: аватар-круг 44 в подложке акцента, название 17 жирным, сфера 13',
      (tester) async {
        await pumpMore(tester);
        final circle = find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).shape == BoxShape.circle,
        );
        expect(tester.getSize(circle), const Size(44, 44));
        expect(
          (tester.widget<Container>(circle).decoration! as BoxDecoration).color,
          AppColors.accentTint,
        );
        final name = tester.widget<Text>(find.byKey(const Key('company-name')));
        expect(name.style!.fontSize, 17);
        expect(name.style!.fontWeight, FontWeight.w700);
        expect(
          tester
              .widget<Text>(find.byKey(const Key('company-industry')))
              .style!
              .fontSize,
          13,
        );
        expect(tester.widget<Text>(find.text('Ещё')).style!.fontSize, 28);
      },
    );

    testWidgets('карточки: белые, рамка 1, радиус 16, поля 16, расстояние 12', (
      tester,
    ) async {
      await pumpMore(tester);
      final org = tester.getRect(find.byKey(const Key('company-name')));
      expect(org.left, greaterThan(16));
      final rows = tester.getRect(find.byKey(const Key('logout')));
      // карточка с полем 16 и рамкой 1: строка внутри начинается на 17
      expect(rows.left, 17);
      expect(rows.right, 402 - 17);
      final boxes = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).borderRadius ==
                BorderRadius.circular(16),
      );
      // организация, «Долги», «Расходы», «Контроль учёта», «Настройки» и «Выйти»
      expect(boxes, findsNWidgets(6));
    });
  });

  group('«Выйти»', () {
    testWidgets(
      'строка высотой не меньше 52 с значком и стрелкой; тап уходит на сервер и стирает токен',
      (tester) async {
        final s = await pumpMore(tester);
        final row = find.byKey(const Key('logout'));
        expect(tester.getSize(row).height, greaterThanOrEqualTo(52));
        expect(
          find.descendant(of: row, matching: find.byIcon(Icons.logout_rounded)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.byIcon(Icons.chevron_right_rounded),
          ),
          findsOneWidget,
        );
        await tapLogoutAndConfirm(tester, row);
        await tester.pumpAndSettle();
        verify(() => s.fixture.api.logout()).called(1);
        verify(() => s.fixture.tokens.delete()).called(1);
      },
    );

    testWidgets('тап по любому месту строки, не только по подписи', (
      tester,
    ) async {
      final s = await pumpMore(tester);
      final r = tester.getRect(find.byKey(const Key('logout')));
      await tester.tapAt(Offset(r.right - 4, r.center.dy));
      await confirmLogoutDialog(tester);
      await tester.pumpAndSettle();
      verify(() => s.fixture.api.logout()).called(1);
    });

    testWidgets(
      'пока выход идёт, строка неактивна: второй тап на сервер не уходит',
      (tester) async {
        final f = AuthFixture();
        final release = Completer<void>();
        when(() => f.api.logout()).thenAnswer((_) => release.future);
        await pumpMore(tester, fixture: f);
        await tapLogoutAndConfirm(tester, find.byKey(const Key('logout')));
        await tester.tap(find.byKey(const Key('logout')), warnIfMissed: false);
        await tester.pump();
        release.complete();
        await tester.pumpAndSettle();
        verify(() => f.api.logout()).called(1);
      },
    );

    testWidgets(
      'семантика: кнопка с подписью «Выйти», значок и стрелка не читаются',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpMore(tester);
        final data = tester
            .getSemantics(find.byKey(const Key('logout')))
            .getSemanticsData();
        expect(data.label, 'Выйти');
        expect(data.flagsCollection.isButton, isTrue);
        expect(find.bySemanticsLabel('Выйти'), findsOneWidget);
        handle.dispose();
      },
    );
  });

  group('раскладка: ничего не обрезается, слова не рвутся (360 и 402, масштабы 1,0 / 2,0 / 3,12)', () {
    for (final width in widths) {
      for (final scale in scales) {
        testWidgets('ширина $width, масштаб $scale', (tester) async {
          await pumpMore(tester, size: Size(width, 3000), textScale: scale);
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          expect(
            wordsThatDoNotFit(tester),
            isEmpty,
            reason: '${wordsThatDoNotFit(tester)}',
          );
          expect(brokenWords(tester), isEmpty);
        });

        testWidgets('длинные название и сфера, ширина $width, масштаб $scale', (
          tester,
        ) async {
          await pumpMore(
            tester,
            profile: ClientProfile(
              name:
                  'Общество с ограниченной ответственностью «Очень длинное название компании» ${'У' * 30}',
              industry: 'Оптовая и розничная торговля строительными материалами и инструментами',
            ),
            size: Size(width, 3000),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width);
          // название и сфера не больше двух строк с многоточием
          for (final key in const [
            Key('company-name'),
            Key('company-industry'),
          ]) {
            final p =
                find
                        .descendant(
                          of: find.byKey(key),
                          matching: find.byType(RichText),
                        )
                        .evaluate()
                        .first
                        .renderObject!
                    as RenderParagraph;
            expect(p.size.height, lessThan(200));
          }
          // остальное цело: ни одно слово «Выйти» не разорвано и нет слов шире колонки
          expect(wordsThatDoNotFit(tester), isEmpty);
        });
      }
    }

    testWidgets('полное название и сфера остаются в семантике', (tester) async {
      final handle = tester.ensureSemantics();
      const name =
          'Общество с ограниченной ответственностью «Очень длинное название компании»';
      const industry =
          'Оптовая и розничная торговля строительными материалами и инструментами';
      await pumpMore(
        tester,
        profile: const ClientProfile(name: name, industry: industry),
        size: const Size(360, 800),
        textScale: maxIosScale,
      );
      final label = tester
          .getSemantics(find.byKey(const Key('company-name')))
          .label;
      expect(label, contains(name));
      expect(label, contains(industry));
      for (final key in const [Key('company-name'), Key('company-industry')]) {
        final p =
            find
                    .descendant(
                      of: find.byKey(key),
                      matching: find.byType(RichText),
                    )
                    .evaluate()
                    .first
                    .renderObject!
                as RenderParagraph;
        expect(
          p.didExceedMaxLines,
          isTrue,
          reason: 'на экране обрезано двумя строками',
        );
      }
      handle.dispose();
    });
  });

  group('первый экран на реальной высоте: организация и «Выйти» видны без прокрутки', () {
    for (final size in const [Size(320, 568), Size(402, 874)]) {
      for (final scale in scales) {
        // Единственное исключение: шесть строк («Долги» добавлены 2026-12-04) на самом узком экране при максимальном шрифте не
        // помещаются целиком; для него отдельный тест ниже проверяет, что «Выйти» достижима прокруткой и нажимается.
        if (size.height < 600 && scale > 3) continue;
        testWidgets(
          '${size.width.toInt()}×${size.height.toInt()}, масштаб $scale',
          (tester) async {
            await pumpMore(tester, size: size, textScale: scale);
            expect(tester.takeException(), isNull);
            final name = tester.getRect(find.byKey(const Key('company-name')));
            expect(
              name.bottom,
              lessThanOrEqualTo(size.height),
              reason: 'название организации ниже экрана',
            );
            final logout = find.byKey(const Key('logout'));
            expect(
              logout,
              findsOneWidget,
              reason: '«Выйти» не построена: она ниже экрана',
            );
            expect(
              tester.getRect(logout).top,
              lessThan(size.height),
              reason: '«Выйти» ниже экрана',
            );
          },
        );
      }
    }

    testWidgets(
      '320×568, максимальный масштаб: «Выйти» ниже первого экрана, но достижима прокруткой и нажимается',
      (tester) async {
        await pumpMore(
          tester,
          size: const Size(320, 568),
          textScale: maxIosScale,
        );
        expect(tester.takeException(), isNull);
        final logout = find.byKey(const Key('logout'));
        // ниже первого экрана: исключение действительно существует, а не стало лишним
        expect(logout.hitTestable(), findsNothing);
        await tester.scrollUntilVisible(
          logout,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(logout, findsOneWidget);
        expect(tester.getRect(logout).bottom, lessThanOrEqualTo(568));
        expect(tester.getRect(logout).top, greaterThanOrEqualTo(0));
        expect(logout.hitTestable(), findsOneWidget);
        expect(tester.getSize(logout).height, greaterThanOrEqualTo(44));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('предел масштаба', () {
    testWidgets('заголовок и название не крупнее 2,0; «Выйти» по настройке', (
      tester,
    ) async {
      await pumpMore(
        tester,
        size: const Size(402, 3000),
        textScale: maxIosScale,
      );
      double scaleOf(Finder f) =>
          (find
                      .descendant(of: f, matching: find.byType(RichText))
                      .evaluate()
                      .first
                      .renderObject!
                  as RenderParagraph)
              .textScaler
              .scale(100) /
          100;
      expect(scaleOf(find.text('Ещё')), closeTo(2.0, 1e-9));
      expect(
        scaleOf(find.byKey(const Key('company-name'))),
        closeTo(2.0, 1e-9),
      );
      expect(scaleOf(find.text('Выйти')), closeTo(maxIosScale, 1e-9));
    });
  });

  group('доступность', () {
    for (final scale in const [1.0, 2.0]) {
      testWidgets('метки, области нажатия, контраст, масштаб $scale', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pumpMore(tester, size: const Size(402, 2400), textScale: scale);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        handle.dispose();
      });
    }

    testWidgets('заголовок помечен как заголовок', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpMore(tester);
      expect(
        tester.getSemantics(find.text('Ещё')),
        matchesSemantics(
          label: 'Ещё',
          isHeader: true,
          textDirection: TextDirection.ltr,
        ),
      );
      handle.dispose();
    });
  });
}
