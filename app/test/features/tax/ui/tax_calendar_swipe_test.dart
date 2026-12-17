import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/theme.dart';
import 'package:app/features/tax/bloc/tax_cubits.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as material show Text;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';
import '../../../support/theme_audit.dart' show setSystemBrightness;
import 'tax_calendar_screen_test.dart' show open, tapTop, tapVisible;

// Налоговый календарь: сетка в карточке проекта (белая на светлой теме, поверхность карточки на тёмной) и листание месяцев свайпом по
// сетке: как стрелки, в тех же границах, с анимацией сдвига; вертикальная прокрутка страницы не листает.

const swipe = Key('cal-swipe');

String title(WidgetTester t) =>
    t.widget<material.Text>(find.byKey(const Key('cal-month-title'))).data!;

String selectedTitle(WidgetTester t) =>
    t.widget<material.Text>(find.byKey(const Key('cal-selected-title'))).data!;

Future<void> dragGrid(WidgetTester t, Offset by) async {
  await t.ensureVisible(find.byKey(swipe));
  await t.pumpAndSettle();
  await t.drag(find.byKey(swipe), by);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadRoboto);

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'сетка, заголовок месяца и легенда лежат в карточке проекта ($brightness)',
      (t) async {
        await open(t);
        await setSystemBrightness(t, brightness);
        final card = find.byKey(const Key('cal-card'));
        expect(card, findsOneWidget);
        for (final inside in [
          find.byKey(const Key('cal-month-title')),
          find.byKey(const Key('cal-prev')),
          find.byKey(const Key('cal-next')),
          find.byKey(swipe),
          find.byKey(const Key('cal-day-2026-12-25')),
          find.byKey(const Key('cal-legend')),
        ]) {
          expect(find.descendant(of: card, matching: inside), findsOneWidget);
        }
        final p = brightness == Brightness.light
            ? AppPalette.light
            : AppPalette.dark;
        final box =
            t
                    .widget<Container>(
                      find
                          .descendant(
                            of: card,
                            matching: find.byType(Container),
                          )
                          .first,
                    )
                    .decoration!
                as BoxDecoration;
        expect(
          box.color,
          p.card,
          reason: 'поверхность карточки из токена темы',
        );
        expect(box.border, Border.all(color: p.cardBorder));
        expect(
          box.borderRadius,
          BorderRadius.circular(cardRadius),
          reason: 'скруглённые углы карточек проекта',
        );
        if (brightness == Brightness.light) {
          expect(
            box.color,
            const Color(0xFFFFFFFF),
            reason: 'на светлой теме карточка белая',
          );
          expect(
            p.card,
            isNot(p.background),
            reason: 'не сливается с фоном экрана',
          );
        }
        // выбранная дата залита цветом текста, число на ней цвета экрана (пара проверена аудитом тем)
        final selected = t.widget<material.Text>(
          find.descendant(
            of: find.byKey(const Key('cal-day-2026-12-25')),
            matching: find.text('25'),
          ),
        );
        expect(selected.style!.color, p.background);
      },
    );
  }

  group('свайп по сетке', () {
    testWidgets(
      'влево — следующий месяц, вправо — предыдущий; выбор следует за месяцем (правила переноса в tax_calendar_selection_test)',
      (t) async {
        await open(t);
        expect(title(t), 'Декабрь 2026');
        final chosen = selectedTitle(t);
        await dragGrid(t, const Offset(-150, 0));
        expect(title(t), 'Январь 2027');
        expect(
          find.byKey(const Key('cal-selected-title')),
          findsNothing,
          reason: 'в январе сроков нет: выбор снят',
        );
        await dragGrid(t, const Offset(150, 0));
        expect(title(t), 'Декабрь 2026');
        expect(
          selectedTitle(t),
          chosen,
          reason: 'вернулись: ближайший срок месяца',
        );
        expect(find.byKey(const Key('cal-day-2026-12-25')), findsOneWidget);
      },
    );

    testWidgets(
      'границы те же, что у стрелок: назад один месяц, вперёд до последнего срока',
      (t) async {
        await open(t);
        await dragGrid(t, const Offset(150, 0));
        expect(title(t), 'Ноябрь 2026');
        await dragGrid(t, const Offset(150, 0));
        expect(title(t), 'Ноябрь 2026', reason: 'дальше нельзя');
        for (var i = 0; i < 7; i++) {
          await dragGrid(t, const Offset(-150, 0));
        }
        expect(title(t), 'Апрель 2027', reason: 'последний месяц со сроком');
      },
    );

    testWidgets('стрелки работают и после свайпов', (t) async {
      await open(t);
      await dragGrid(t, const Offset(-150, 0));
      await tapVisible(t, find.byKey(const Key('cal-next')));
      expect(title(t), 'Февраль 2027');
      await tapVisible(t, find.byKey(const Key('cal-prev')));
      expect(title(t), 'Январь 2027');
    });

    testWidgets(
      'вертикальный жест по сетке прокручивает страницу и не листает',
      (t) async {
        await open(t);
        final before = t.getTopLeft(find.byKey(swipe)).dy;
        await t.drag(find.byKey(swipe), const Offset(0, -120));
        await t.pumpAndSettle();
        expect(title(t), 'Декабрь 2026');
        expect(t.getTopLeft(find.byKey(swipe)).dy, lessThan(before - 60));
      },
    );

    testWidgets(
      'выбранный месяц сохраняется при обновлении данных и смене фильтра',
      (t) async {
        await open(t);
        await dragGrid(t, const Offset(-150, 0));
        expect(title(t), 'Январь 2027');
        await t
            .element(find.byKey(const Key('cal-month-title')))
            .read<TaxCalendarCubit>()
            .load();
        await t.pumpAndSettle();
        expect(title(t), 'Январь 2027', reason: 'повторная загрузка');
        await tapTop(t, find.byKey(const Key('option-tax-calendar-payments')));
        expect(
          title(t),
          'Январь 2027',
          reason: 'смена фильтра: данные другие, месяц тот же',
        );
      },
    );

    testWidgets(
      'с анимацией: сетка въезжает за 250 мс, текущий месяц в заголовке меняется сразу',
      (t) async {
        await open(t);
        final before = moneyLoaderAnimationsEnabled;
        moneyLoaderAnimationsEnabled = true;
        addTearDown(() => moneyLoaderAnimationsEnabled = before);
        // первая смена перестраивает листание уже с включённым движением (до неё флаг тестов был выключен); измеряется вторая
        await dragGrid(t, const Offset(-150, 0));
        await t.drag(find.byKey(swipe), const Offset(150, 0));
        await t.pump();
        await t.pump(calendarSwipeDuration ~/ 2);
        expect(title(t), 'Декабрь 2026', reason: 'заголовок меняется сразу');
        expect(
          find.byKey(const Key('cal-day-2027-01-15')),
          findsOneWidget,
          reason: 'прежняя сетка ещё уезжает',
        );
        expect(
          find.byKey(const Key('cal-day-2026-12-25')),
          findsOneWidget,
          reason: 'новая уже въезжает',
        );
        await t.pump(calendarSwipeDuration);
        expect(find.byKey(const Key('cal-day-2027-01-15')), findsNothing);
      },
    );
  });
}
