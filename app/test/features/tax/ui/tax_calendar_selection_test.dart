import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/features/tax/data/tax_models.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/roboto.dart';
import '../../../support/tax_fixture.dart' show TaxFixture, taxDisclaimer;
import 'tax_calendar_screen_test.dart' show open, select, tapTop, tapVisible;

// Календарь: выбранная дата при листании месяцев (стрелки и свайп идут одним путём) и при обновлении данных. Данные фикстуры: сегодня
// 14 декабря 2026, сроки 25 и 28 декабря, 25 марта и 28 апреля 2027; окно листания с ноября 2026 по апрель 2027.

const swipe = Key('cal-swipe');

String monthTitle(WidgetTester t) =>
    t.widget<material.Text>(find.byKey(const Key('cal-month-title'))).data!;

String? selectedTitle(WidgetTester t) {
  final f = find.byKey(const Key('cal-selected-title'));
  // в подписи неразрывный пробел между числом и месяцем; в ожиданиях обычный
  return f.evaluate().isEmpty
      ? null
      : t
            .widget<material.Text>(f)
            .data!
            .replaceAll(String.fromCharCode(0xA0), ' ');
}

Future<void> arrow(WidgetTester t, String key) async {
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
  await t.tap(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

Future<void> next(WidgetTester t) => arrow(t, 'cal-next');
Future<void> prev(WidgetTester t) => arrow(t, 'cal-prev');

Future<void> swipeMonth(WidgetTester t, {required bool forward}) async {
  await t.ensureVisible(find.byKey(swipe));
  await t.pumpAndSettle();
  await t.drag(find.byKey(swipe), Offset(forward ? -150 : 150, 0));
  await t.pumpAndSettle();
}

Map<String, Object?> item(String due, {String kind = 'payment'}) => {
  'title': 'Срок $due',
  'due_date': due,
  'kind': kind,
  'amount_kopecks': null,
  'amount_tag': 'unknown',
  'days_until_due': 0,
};

void feed(TaxFixture f, List<String> dues) {
  when(() => f.api.calendar(any())).thenAnswer(
    (_) async => TaxCalendar.fromJson({
      'as_of': '2026-12-14',
      'filter': 'all',
      'to': '2027-06-14',
      'items': [for (final d in dues) item(d)],
      'disclaimer': taxDisclaimer,
    }),
  );
}

void main() {
  setUpAll(loadRoboto);

  group('стрелки и свайп: один путь', () {
    for (final byArrows in [true, false]) {
      final how = byArrows ? 'стрелки' : 'свайп';
      Future<void> forward(WidgetTester t) =>
          byArrows ? next(t) : swipeMonth(t, forward: true);
      Future<void> back(WidgetTester t) =>
          byArrows ? prev(t) : swipeMonth(t, forward: false);

      testWidgets(
        '$how: месяц без сроков снимает выбор, остаётся только список ближайших',
        (t) async {
          await open(t);
          expect(selectedTitle(t), '25 декабря, пятница');
          await forward(t);
          expect(monthTitle(t), 'Январь 2027');
          expect(selectedTitle(t), isNull);
          expect(
            find.byKey(const Key('cal-no-deadlines')),
            findsNothing,
            reason: 'пустой карточки даты нет',
          );
          expect(find.byKey(const Key('cal-reminder-switch')), findsNothing);
          expect(find.text('Все ближайшие сроки'), findsOneWidget);
          await forward(t);
          expect(monthTitle(t), 'Февраль 2027');
          expect(selectedTitle(t), isNull);
        },
      );

      testWidgets(
        '$how: в месяце со сроком выбирается его первый срок, возврат даёт ближайший срок месяца',
        (t) async {
          await open(t);
          for (var i = 0; i < 3; i++) {
            await forward(t);
          }
          expect(monthTitle(t), 'Март 2027');
          expect(selectedTitle(t), '25 марта, четверг');
          await forward(t);
          expect(monthTitle(t), 'Апрель 2027');
          expect(selectedTitle(t), '28 апреля, среда');
          for (var i = 0; i < 4; i++) {
            await back(t);
          }
          expect(monthTitle(t), 'Декабрь 2026');
          expect(
            selectedTitle(t),
            '25 декабря, пятница',
            reason: 'как при открытии: ближайший будущий срок',
          );
        },
      );

      testWidgets('$how: назад в прошлый месяц без сроков: выбора нет', (
        t,
      ) async {
        await open(t);
        await back(t);
        expect(monthTitle(t), 'Ноябрь 2026');
        expect(selectedTitle(t), isNull);
        await forward(t);
        expect(selectedTitle(t), '25 декабря, пятница');
      });

      testWidgets(
        '$how: ручной выбор срока внутри месяца не сбрасывается без смены месяца',
        (t) async {
          await open(t);
          await select(t, '2026-12-28');
          expect(selectedTitle(t), '28 декабря, понедельник');
          // граница диапазона: за апрель листать нельзя, выбор там остаётся
          for (var i = 0; i < 4; i++) {
            await forward(t);
          }
          expect(monthTitle(t), 'Апрель 2027');
          expect(selectedTitle(t), '28 апреля, среда');
          if (byArrows) {
            expect(
              t.widget<IconButton>(find.byKey(const Key('cal-next'))).onPressed,
              isNull,
            );
          } else {
            await swipeMonth(t, forward: true);
          }
          expect(monthTitle(t), 'Апрель 2027');
          expect(
            selectedTitle(t),
            '28 апреля, среда',
            reason: 'отказ на границе выбор не трогает',
          );
        },
      );
    }

    testWidgets(
      'нажатие на срок в списке и на дату по-прежнему переключает месяц и выбирает именно её',
      (t) async {
        await open(t);
        await tapVisible(t, find.byKey(const Key('cal-more')));
        await tapVisible(
          t,
          find.byKey(const Key('cal-list-2027-04-28-Аванс по УСН')),
        );
        expect(monthTitle(t), 'Апрель 2027');
        expect(selectedTitle(t), '28 апреля, среда');
        await prev(t);
        expect(monthTitle(t), 'Март 2027');
        expect(selectedTitle(t), '25 марта, четверг');
        await next(t);
        await select(t, '2027-04-10');
        expect(
          selectedTitle(t),
          '10 апреля, суббота',
          reason: 'нажатие на пустую дату выбирает её',
        );
      },
    );
  });

  group('в текущем месяце', () {
    testWidgets('срок на сегодня выбирается при возврате в текущий месяц', (
      t,
    ) async {
      await open(
        t,
        arrange: (f) =>
            feed(f, ['2026-12-05', '2026-12-14', '2026-12-20', '2027-02-10']),
      );
      expect(selectedTitle(t), '14 декабря, понедельник');
      await next(t);
      expect(selectedTitle(t), isNull, reason: 'в январе сроков нет');
      await next(t);
      expect(selectedTitle(t), '10 февраля, среда');
      await prev(t);
      await prev(t);
      expect(selectedTitle(t), '14 декабря, понедельник');
    });

    testWidgets(
      'будущих сроков в месяце нет: при открытии и после возврата выбран последний прошедший',
      (t) async {
        await open(t, arrange: (f) => feed(f, ['2026-12-03', '2026-12-09']));
        expect(monthTitle(t), 'Декабрь 2026');
        expect(selectedTitle(t), '9 декабря, среда');
        await prev(t);
        expect(selectedTitle(t), isNull);
        await next(t);
        expect(selectedTitle(t), '9 декабря, среда');
      },
    );

    testWidgets('сроков нет совсем: выбора нет при открытии и листании', (
      t,
    ) async {
      await open(t, arrange: (f) => feed(f, []));
      expect(selectedTitle(t), isNull);
    });
  });

  group('обновление данных', () {
    testWidgets(
      'срок выбора остался в данных — выбор тот же; пропал — ближайший срок показанного месяца',
      (t) async {
        final o = await open(t);
        await select(t, '2026-12-28');
        expect(selectedTitle(t), '28 декабря, понедельник');
        // «Отчёты»: платёж 28-го пропал, остался отчёт 25-го
        await tapTop(t, find.byKey(const Key('option-tax-calendar-reports')));
        expect(o.fixture.filters, contains('reports'));
        expect(monthTitle(t), 'Декабрь 2026');
        expect(selectedTitle(t), '25 декабря, пятница');
        await tapTop(t, find.byKey(const Key('option-tax-calendar-all')));
        expect(
          selectedTitle(t),
          '25 декабря, пятница',
          reason: 'срок на 25-е остался, выбор не прыгает на 28-е',
        );
      },
    );

    testWidgets(
      'показанный месяц ушёл из окна данных: месяц сжимается к последнему, выбор по нему',
      (t) async {
        await open(t);
        for (var i = 0; i < 3; i++) {
          await next(t);
        }
        expect(monthTitle(t), 'Март 2027');
        await tapTop(t, find.byKey(const Key('option-tax-calendar-reports')));
        expect(monthTitle(t), 'Декабрь 2026');
        expect(selectedTitle(t), '25 декабря, пятница');
      },
    );

    testWidgets('в месяце без сроков обновление данных не создаёт выбора', (
      t,
    ) async {
      await open(t);
      await next(t);
      expect(monthTitle(t), 'Январь 2027');
      await tapTop(t, find.byKey(const Key('option-tax-calendar-payments')));
      expect(monthTitle(t), 'Январь 2027');
      expect(selectedTitle(t), isNull);
    });
  });

  testWidgets(
    'с анимацией сдвига выбор переносится сразу вместе с заголовком месяца',
    (t) async {
      await open(t);
      final before = moneyLoaderAnimationsEnabled;
      moneyLoaderAnimationsEnabled = true;
      addTearDown(() => moneyLoaderAnimationsEnabled = before);
      await next(t);
      await t.ensureVisible(find.byKey(const Key('cal-next')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('cal-next')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(monthTitle(t), 'Февраль 2027');
      expect(selectedTitle(t), isNull);
      await t.pumpAndSettle();
    },
  );
}
