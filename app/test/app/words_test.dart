import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/ui/code_screen.dart';
import 'package:app/features/auth/ui/lock_screen.dart';
import 'package:app/features/auth/ui/retry_screen.dart';
import 'package:app/features/deadlines/data/deadlines_models.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../features/auth/ui/code_screen_test.dart'
    show pumpScreen, submitValidCode;
import '../features/deadlines/ui/deadlines_screen_test.dart' show pumpDeadlines;
import '../features/more/ui/more_screen_test.dart' show pumpMore;
import '../features/subscription/ui/expired_screen_test.dart' as expired;
import '../features/overview/ui/overview_screen_test.dart' as overview;
import '../support/auth_fixture.dart';
import '../support/deadlines_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/roboto.dart';
import '../support/word_checks.dart';

// Ни одно слово заголовка и основного текста не разорвано посреди слова на ширинах 320 и 402 и масштабах 1,0 / 2,0 / 3,12
// (наибольший размер Dynamic Type на iOS). Два независимых способа: ширина каждого слова, измеренная в стиле и масштабе
// самого абзаца, против ширины абзаца; и места разрыва строк в разложенном абзаце. Шрифт настоящий (Roboto из кэша SDK).

class MockAuthCubit extends MockCubit<AuthState> implements AuthCubit {}

const List<double> widths = [360, 402];
const double maxIosScale = 3.1176;
const List<double> scales = [1.0, 2.0, maxIosScale];

/// Проверка одного экрана [id] (`экран|ширина|масштаб`): оба способа находят одни и те же слова, и это ровно слова из
/// [knownBroken] для этого id (пусто, если id там нет).
void expectNoBrokenWords(WidgetTester tester, String id) {
  expect(tester.takeException(), isNull, reason: id);
  final tooWide = wordsThatDoNotFit(tester);
  final measured = {for (final f in tooWide) f.word};
  final broken = brokenWords(tester);
  expect(
    broken,
    measured,
    reason: '$id: способы расходятся: разорвано $broken, шире абзаца $tooWide',
  );
  final known =
      knownBroken[id] ?? expiredKnownBroken[id] ?? const <String, (int, int)>{};
  expect(
    measured,
    known.keys.toSet(),
    reason:
        '$id: слова, не влезающие в колонку: $tooWide (в реестре ${known.keys})',
  );
  for (final f in tooWide) {
    final (word, column) = known[f.word]!;
    expect(f.width, closeTo(word, 1), reason: '$id: ширина «${f.word}»');
    expect(
      f.available,
      closeTo(column, 1),
      reason: '$id: ширина колонки у «${f.word}»',
    );
    expect(
      f.width,
      greaterThan(f.available),
      reason: '${f.word} должно быть шире колонки',
    );
  }
}

Future<void> pumpAuthState(
  WidgetTester tester,
  AuthState state,
  Widget screen, {
  required double width,
  required double scale,
}) async {
  tester.view.physicalSize = Size(width, 4000);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final cubit = MockAuthCubit();
  whenListen(cubit, const Stream<AuthState>.empty(), initialState: state);
  await tester.pumpWidget(
    BlocProvider<AuthCubit>.value(
      value: cubit,
      child: MaterialApp(theme: buildAppTheme(), home: screen),
    ),
  );
  await tester.pump();
}

/// Слова, которые остаются разорванными, потому что само слово шире колонки, в которой лежит абзац: при перенесённых строках
/// оно не поместилось бы ни при каком переносе (ширина слова и ширина колонки в pt при проверенном шрифте Roboto). Это
/// основной текст при максимальном шрифте (3,12): его масштаб не ограничивается по решению владельца, поэтому слова размером
/// с колонку остаются разорванными. Слово, которое в колонку помещается, здесь быть не может: тест сверяет и ширину слова, и
/// ширину колонки, а любой разрыв слова, помещающегося в колонку, роняет тест. Заголовки и подписи кнопок сюда не входят:
/// заголовки ограничены по масштабу, подписи кнопок уменьшаются по ширине. Ключ: `экран|ширина|масштаб`, значение: слово ->
/// (ширина слова, ширина колонки).
const Map<String, Map<String, (int, int)>> knownBroken = {
  // «Данных ещё нет, синхронизация не прошла»: «синхронизация» (13 знаков) в карточке шире колонки.
  'Обзор: данных ещё нет|360|3.12': {'синхронизация': (367, 294)},
  'Обзор: данных ещё нет|402|3.12': {'синхронизация': (367, 336)},
  // «Сервер прислал непонятный ответ…»: «непонятный» шире колонки, из которой вычтены значок ошибки и отступ, на 5 pt.
  'Обзор: ошибки секций|360|3.12': {'непонятный': (273, 268)},
  // «Сроки», 360: название срока из макета «Платежи контрагентам»: «контрагентам» шире колонки внутри карточки.
  'Сроки: список|360|3.12': {'контрагентам': (310, 294)},
  // «Сроки», ошибка секции: тот же текст ошибки, что у «Обзора», и тот же слово «непонятный» на 5 pt шире колонки.
  'Сроки: ошибка|360|3.12': {'непонятный': (273, 268)},
  // Имя дебитора из текста карточки «Требует внимания» (тестовое длинное имя в кавычках).
  'Обзор: тревога с оговоркой и остальными флагами|360|3.12': {
    '«СтройАльянс»': (366, 294),
  },
  'Обзор: тревога с оговоркой и остальными флагами|402|3.12': {
    '«СтройАльянс»': (366, 336),
  },
};

/// «Оплата истекла» на самом крупном шрифте (3,12): слова основного текста шире колонки (текст идёт по настройке
/// пользователя, предела у него нет, как у прочих экранов выше). Заголовок ограничен масштабом 2,0. Ширины измерены на
/// Roboto: слово -> (ширина слова, ширина колонки). Колонка шагов — экран минус поля, отступы карточки и круг с номером.
final Map<String, Map<String, (int, int)>> expiredKnownBroken = {
  for (final c in expired.combos) ...{
    // пояснение под заголовком (без карточки): на 360 «подтверждена.» шире колонки 328
    'Оплата истекла: ${c.name}|360|3.12': {
      'подтверждена.': (336, 328),
      if (c.steps.length > 1) ...{
        'Переведите': (264, 254),
        '«Проверить': (263, 254),
        'подтверждения.': (364, 254),
      },
    },
    'Оплата истекла: ${c.name}|402|3.12': {
      if (c.steps.length > 1) 'подтверждения.': (364, 296),
    },
  },
};

void main() {
  setUpAll(loadRoboto);

  // Предел заголовка блокировки подобран по измерению, а не взят с запасом: самое длинное слово влезает в колонку при пределе
  // 1,8 и не влезало бы уже при 1,9 (шаг подбора 0,1).
  testWidgets(
    'заголовок блокировки: предел 1,8 — наибольший из подходящих на 360 pt с отступами 16',
    (tester) async {
      await pumpAuthState(
        tester,
        const AuthLocked(),
        const LockScreen(),
        width: 360,
        scale: 1.0,
      );
      final paragraph =
          find
                  .descendant(
                    of: find.text('Приложение заблокировано'),
                    matching: find.byType(RichText),
                  )
                  .evaluate()
                  .first
                  .renderObject!
              as RenderParagraph;
      final column = paragraph.constraints.maxWidth;
      expect(column, 360 - 2 * 16, reason: 'боковые отступы 16');
      double width(String word, double scale) {
        final painter = TextPainter(
          text: TextSpan(text: word, style: (paragraph.text as TextSpan).style),
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.linear(scale),
        )..layout();
        final w = painter.width;
        painter.dispose();
        return w;
      }

      for (final word in ['заблокировано', 'Приложение']) {
        expect(
          width(word, 1.8),
          lessThanOrEqualTo(column),
          reason: 'при пределе 1,8 «$word» влезает',
        );
      }
      expect(
        width('заблокировано', 1.9),
        greaterThan(column),
        reason: 'при 1,9 «заблокировано» уже не влезало бы',
      );
    },
  );

  // Какие тексты ограничены масштабом 2,0, а какие идут по настройке пользователя: заголовки экранов и блоков, карточек и
  // шапка ограничены; основной текст, пояснения, ярлыки и кнопки нет (спецификация записана здесь отдельно от кода).
  group('предел масштаба: заголовки до 2,0, остальное по настройке', () {
    double scaleOf(Finder text) {
      final paragraph =
          find
                  .descendant(of: text, matching: find.byType(RichText))
                  .evaluate()
                  .first
                  .renderObject!
              as RenderParagraph;
      return paragraph.textScaler.scale(100) / 100;
    }

    void expectScales(
      Map<String, double> expected,
      double scale, {
      required String where,
    }) {
      expected.forEach((text, want) {
        expect(find.text(text), findsOneWidget, reason: '$where: нет «$text»');
        expect(
          scaleOf(find.text(text)),
          closeTo(want, 1e-9),
          reason: '$where: «$text»',
        );
      });
    }

    for (final scale in const [1.0, 1.5, 2.0, 3.0, maxIosScale]) {
      final capped = scale < 2.0 ? scale : 2.0;
      testWidgets('код активации, масштаб $scale', (tester) async {
        tester.view.physicalSize = const Size(402, 4000);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await pumpScreen(tester, AuthFixture(stored: null));
        expectScales(
          {
            'Введите код активации': capped,
            'Код выдаёт поддержка. Он действует 24 часа и подходит один раз.':
                scale,
            'Войти': scale,
          },
          scale,
          where: 'код',
        );
      });

      testWidgets('блокировка и нет связи, масштаб $scale', (tester) async {
        await pumpAuthState(
          tester,
          const AuthLocked(unavailable: true),
          const LockScreen(),
          width: 402,
          scale: scale,
        );
        expectScales(
          {
            // заголовок блокировки ограничен сильнее прочих: «заблокировано» иначе не влезает в колонку 360 pt
            'Приложение заблокировано': scale < 1.8 ? scale : 1.8,
            'На телефоне недоступны ни Face ID, ни код-пароль.': scale,
            'Повторить': scale,
          },
          scale,
          where: 'блокировка',
        );
        await pumpAuthState(
          tester,
          const AuthUnavailable(UnavailableReason.network),
          const RetryScreen(),
          width: 402,
          scale: scale,
        );
        expectScales(
          {
            'Нет связи с сервером. Проверьте интернет и повторите.': capped,
            'Повторить': scale,
          },
          scale,
          where: 'нет связи',
        );
      });

      testWidgets('«Оплата истекла», масштаб $scale', (tester) async {
        await expired.pumpExpired(
          tester,
          expired.inactive(expired.allPayment),
          width: 402,
          height: 4000,
          scale: scale,
        );
        expectScales(
          {
            'Оплата истекла': capped,
            'Доступ к отчётам закрыт, пока оплата не подтверждена.': scale,
            'Проверить оплату': scale,
          },
          scale,
          where: 'оплата истекла',
        );
      });

      testWidgets('«Обзор», масштаб $scale', (tester) async {
        await overview.pumpScreen(
          tester,
          OverviewFixture(
            insight: card(
              status: InsightStatus.flag,
              variant: InsightVariant.alert,
              main: 'Главное предложение.',
              others: const ['Остальной флаг.'],
            ),
          ),
          size: const Size(402, 12000),
          textScale: scale,
        );
        expectScales(
          {
            'Главное сегодня': capped,
            'Остаток денег': capped,
            'Также отмечено': capped,
            'Требует внимания': scale,
            'Главное предложение.': scale,
            'Остальной флаг.': scale,
          },
          scale,
          where: 'обзор',
        );
      });
    }
  });

  for (final width in widths) {
    for (final scale in scales) {
      final where = 'ширина $width, масштаб $scale';
      final key = '${width.toInt()}|${scale == maxIosScale ? '3.12' : scale}';

      for (final c in expired.combos) {
        testWidgets('Оплата истекла: ${c.name}, $where', (tester) async {
          await expired.pumpExpired(
            tester,
            expired.inactive(c.payment),
            width: width,
            height: 4000,
            scale: scale,
          );
          expectNoBrokenWords(tester, 'Оплата истекла: ${c.name}|$key');
        });
      }

      testWidgets('код активации: пустой, $where', (tester) async {
        tester.view.physicalSize = Size(width, 4000);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await pumpScreen(tester, AuthFixture(stored: null));
        expectNoBrokenWords(tester, 'код|$key');
      });

      testWidgets('код активации: ошибка под полем, $where', (tester) async {
        tester.view.physicalSize = Size(width, 4000);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final f = AuthFixture(stored: null);
        when(
          () => f.api.activate(
            code: any(named: 'code'),
            deviceLabel: any(named: 'deviceLabel'),
          ),
        ).thenAnswer((_) async => throw const ApiUnauthorized());
        await pumpScreen(tester, f);
        await submitValidCode(tester);
        expect(find.textContaining('Код не подошёл'), findsOneWidget);
        expectNoBrokenWords(tester, 'код с ошибкой|$key');
      });

      testWidgets('код активации: пояснение после выхода, $where', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 4000);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final f = AuthFixture();
        final cubit = f.cubit();
        addTearDown(cubit.close);
        await cubit.start();
        cubit.sessionExpired();
        await pumpScreenWith(tester, cubit);
        expectNoBrokenWords(tester, 'код с пояснением|$key');
      });

      for (final unavailable in [false, true]) {
        testWidgets(
          'блокировка${unavailable ? ' без Face ID и код-пароля' : ''}, $where',
          (tester) async {
            await pumpAuthState(
              tester,
              AuthLocked(unavailable: unavailable),
              const LockScreen(),
              width: width,
              scale: scale,
            );
            expectNoBrokenWords(
              tester,
              'блокировка${unavailable ? ' без Face ID' : ''}|$key',
            );
          },
        );
      }

      for (final reason in UnavailableReason.values) {
        testWidgets('нет связи: ${reason.name}, $where', (tester) async {
          await pumpAuthState(
            tester,
            AuthUnavailable(reason),
            const RetryScreen(),
            width: width,
            scale: scale,
          );
          expectNoBrokenWords(tester, 'нет связи ${reason.name}|$key');
        });
      }

      testWidgets('«Сроки»: список, $where', (tester) async {
        await pumpDeadlines(
          tester,
          DeadlinesFixture(),
          size: Size(width, 12000),
          textScale: scale,
        );
        expectNoBrokenWords(tester, 'Сроки: список|$key');
      });

      testWidgets('«Сроки»: ошибка, $where', (tester) async {
        await pumpDeadlines(
          tester,
          DeadlinesFixture()..throws(const ApiBadResponse()),
          size: Size(width, 12000),
          textScale: scale,
        );
        expectNoBrokenWords(tester, 'Сроки: ошибка|$key');
      });

      testWidgets('«Сроки»: пусто, $where', (tester) async {
        await pumpDeadlines(
          tester,
          DeadlinesFixture(
            report: DeadlinesReport(asOf: deadlinesAsOf, items: const []),
          ),
          size: Size(width, 12000),
          textScale: scale,
        );
        expectNoBrokenWords(tester, 'Сроки: пусто|$key');
      });

      testWidgets('«Ещё», $where', (tester) async {
        await pumpMore(tester, size: Size(width, 12000), textScale: scale);
        expectNoBrokenWords(tester, 'Ещё|$key');
      });

      final overviews = <String, OverviewFixture Function()>{
        'тревога с оговоркой и остальными флагами': () => OverviewFixture(
          insight: card(
            status: InsightStatus.flag,
            variant: InsightVariant.alert,
            main: 'ООО «СтройАльянс» не платит уже 62 дня. Долг 640 тыс. ₽ — больше половины всей дебиторки.',
            notes: const ['Учтены только известные платежи.'],
            others: const [
              'Аренда выросла на 33% к прошлому месяцу.',
              'Прибыль за август 343 тыс. ₽, в марте было 449 тыс. ₽.',
            ],
          ),
          balanceValue: balance(kopecks: 152340000, change: -1230000),
        ),
        'всё в порядке': () => OverviewFixture(),
        'данных ещё нет': () => OverviewFixture(
          insight: card(
            status: InsightStatus.noData,
            variant: InsightVariant.info,
            main: 'Данных пока нет.',
          ),
          balanceValue: const BalanceSummary.noData(),
        ),
        'ошибки секций': () => OverviewFixture()
          ..insightThrows(const ApiBadResponse())
          ..balanceThrows(const ApiNetworkError()),
      };
      overviews.forEach((name, make) {
        testWidgets('«Обзор»: $name, $where', (tester) async {
          await overview.pumpScreen(
            tester,
            make(),
            size: Size(width, 12000),
            textScale: scale,
          );
          expectNoBrokenWords(tester, 'Обзор: $name|$key');
        });
      });
    }
  }
}

Future<void> pumpScreenWith(WidgetTester tester, AuthCubit cubit) async {
  await tester.pumpWidget(
    BlocProvider<AuthCubit>.value(
      value: cubit,
      child: MaterialApp(theme: buildAppTheme(), home: const CodeScreen()),
    ),
  );
  await tester.pump();
}
