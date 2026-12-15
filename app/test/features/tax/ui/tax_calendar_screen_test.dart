import 'package:app/app/scroll_to_top_button.dart';
import 'package:app/core/notifications/reminder_scheduler.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/features/settings/bloc/reminder_prefs_cubit.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/settings/data/reminder_prefs.dart';
import 'package:app/features/settings/ui/settings_messages.dart'
    show remindersDeniedText;
import 'package:app/features/tax/data/tax_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/auth_fixture.dart';
import '../../../support/memory_reminder_scheduler.dart';
import '../../../support/roboto.dart';
import '../../../support/tax_fixture.dart';

// Экран «Налоговый календарь»: личные напоминания срока (три состояния и связь с общим выбором), маскирование сумм, пустые состояния.

const nb = '\u{A0}';

final AppClock decemberClock = AppClock(() => DateTime.utc(2026, 12, 14, 9));

String k(String date, String title) => deadlineKey(
  title,
  TaxCalendarItem.fromJson({
    'title': title,
    'due_date': date,
    'kind': 'payment',
    'amount_kopecks': null,
    'amount_tag': 'unknown',
    'days_until_due': 0,
  }).dueDate,
);

const unified = 'Единый налоговый платёж';
const notice = 'Уведомление об исчисленных налогах и взносах';

class Opened {
  Opened(this.fixture, this.settings, this.os);

  final TaxFixture fixture;
  final SettingsCubit settings;
  final MemoryReminderScheduler os;
}

Future<void> tapVisible(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      180,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

/// Нажатие на элемент в начале списка: список мог уйти вниз, а ленивый список не держит верх в дереве.
Future<void> tapTop(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      -180,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<Opened> open(
  WidgetTester t, {
  ReminderChoice general = ReminderChoice.off,
  bool hide = false,
  ReminderPermission permission = ReminderPermission.granted,
  void Function(TaxFixture)? arrange,
  Size size = const Size(402, 874),
}) async {
  final fixture = TaxFixture();
  arrange?.call(fixture);
  final settings = SettingsCubit(
    MemorySettingsStore(),
    AppSettings(reminders: general, hideAmounts: hide),
  );
  addTearDown(settings.close);
  final os = MemoryReminderScheduler(permission: permission);
  await pumpShell(
    t,
    authFixture: AuthFixture(hasTaxProfile: true),
    tax: fixture.api,
    messages: fixture.messages,
    settings: settings,
    reminders: os,
    clock: decemberClock,
    size: size,
  );
  await openTab(t, 'Ещё');
  await tapVisible(t, find.byKey(const Key('open-tax')));
  await tapVisible(t, find.byKey(const Key('tax-open-calendar')));
  return Opened(fixture, settings, os);
}

ReminderPrefsCubit prefsOf(WidgetTester t) => t
    .element(find.byKey(const Key('cal-month-title')))
    .read<ReminderPrefsCubit>();

String subtitle(WidgetTester t) =>
    t.widget<Text>(find.byKey(const Key('cal-reminder-subtitle'))).data!;

bool switchOn(WidgetTester t) =>
    t.widget<Switch>(find.byKey(const Key('cal-reminder-switch'))).value;

Future<void> select(WidgetTester t, String date) =>
    tapVisible(t, find.byKey(Key('cal-day-$date')));

void main() {
  setUpAll(loadRoboto);

  group('меню напоминания срока', () {
    testWidgets(
      'на низком окне 360 pt не переполняется и прокручивается до последнего варианта',
      (t) async {
        await open(t, size: const Size(402, 360));
        await select(t, '2026-12-28');
        await tapVisible(t, find.byKey(const Key('cal-reminder-when')).first);
        // ignore: avoid_print
        print(
          'VIEW ${t.view.physicalSize} sheet ${t.getSize(find.byKey(const Key('cal-choice-0')))} ${t.getRect(find.byKey(const Key('cal-choice-0')))}',
        );
        expect(t.takeException(), isNull, reason: 'переполнения нет');
        final last = find.byKey(const Key('cal-choice-0'));
        await t.ensureVisible(last);
        await t.pumpAndSettle();
        await t.tap(last);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('cal-choice-0')), findsNothing);
        expect(t.takeException(), isNull);
      },
    );
  });

  group('фильтр «Все / Платежи / Отчёты»', () {
    testWidgets('запрашивает сервер, сетка и карточки следуют ответу', (
      t,
    ) async {
      final o = await open(t);
      expect(o.fixture.filters, ['all']);
      await select(t, '2026-12-28');
      expect(find.byKey(Key('cal-card-2026-12-28-$unified')), findsOneWidget);
      final allDays = find.byWidgetPredicate(
        (w) => w.key.toString().startsWith("[<'cal-day-"),
      );
      final before = allDays.evaluate().length;
      await tapTop(t, find.byKey(const Key('option-tax-calendar-reports')));
      expect(o.fixture.filters, ['all', 'reports']);
      // отчёт на месте, платежа нет, сетка и выбор целы
      expect(find.text(notice), findsWidgets);
      expect(find.text(unified), findsNothing);
      expect(find.byKey(const Key('cal-month-title')), findsOneWidget);
      expect(allDays.evaluate().length, before);
      await tapTop(t, find.byKey(const Key('option-tax-calendar-payments')));
      expect(o.fixture.filters, ['all', 'reports', 'payments']);
      expect(find.text(unified), findsWidgets);
      expect(find.text(notice), findsNothing);
      expect(find.byKey(const Key('cal-month-title')), findsOneWidget);
    });
  });

  group('напоминание срока: «как в настройках»', () {
    testWidgets(
      'общий выключен: переключатель выключен, подпись «выключено в настройках»',
      (t) async {
        await open(t);
        await select(t, '2026-12-28');
        expect(switchOn(t), isFalse);
        expect(subtitle(t), 'выключено в настройках');
        expect(find.byKey(const Key('cal-bell-on')), findsNothing);
        expect(find.byKey(const Key('cal-bell-off')), findsWidgets);
      },
    );

    testWidgets(
      'общий «за 3 дня»: включено, подпись с датой и временем, колокольчики включены',
      (t) async {
        await open(t, general: ReminderChoice.threeDays);
        await select(t, '2026-12-28');
        expect(switchOn(t), isTrue);
        expect(
          subtitle(t),
          'за 3 дня, 25$nb'
          'декабря в 10:00',
        );
        expect(find.byKey(const Key('cal-bell-on')), findsWidgets);
        expect(find.byKey(const Key('cal-bell-off')), findsNothing);
      },
    );

    testWidgets(
      'смена общего выбора в «Настройках» меняет срок без личной настройки',
      (t) async {
        final o = await open(t, general: ReminderChoice.oneDay);
        await select(t, '2026-12-28');
        expect(
          subtitle(t),
          'за 1 день, 27$nb'
          'декабря в 10:00',
        );
        await o.settings.setReminders(ReminderChoice.off);
        await t.pumpAndSettle();
        expect(switchOn(t), isFalse);
        expect(subtitle(t), 'выключено в настройках');
      },
    );
  });

  group('напоминание срока: личные настройки', () {
    testWidgets(
      'включить при выключенном общем: разрешение, «за 3 дня», запись на устройство',
      (t) async {
        final o = await open(t);
        await select(t, '2026-12-28');
        await t.tap(find.byKey(const Key('cal-reminder-switch')));
        await t.pumpAndSettle();
        expect(o.os.permissionRequests, 1);
        expect(
          prefsOf(t).state[k('2026-12-28', unified)],
          const PersonalReminder.on(3),
        );
        expect(switchOn(t), isTrue);
        expect(
          subtitle(t),
          'за 3 дня, 25$nb'
          'декабря в 10:00',
        );
        // чужой срок остался «как в настройках»
        await select(t, '2026-12-25');
        expect(switchOn(t), isFalse);
        expect(subtitle(t), 'выключено в настройках');
      },
    );

    testWidgets('включить при общем «за 1 день»: личное с тем же числом дней', (
      t,
    ) async {
      await open(t, general: ReminderChoice.oneDay);
      await select(t, '2026-12-28');
      // общий уже даёт «включено»; выключаем и включаем заново
      await t.tap(find.byKey(const Key('cal-reminder-switch')));
      await t.pumpAndSettle();
      expect(
        prefsOf(t).state[k('2026-12-28', unified)],
        const PersonalReminder.off(),
      );
      await t.tap(find.byKey(const Key('cal-reminder-switch')));
      await t.pumpAndSettle();
      expect(
        prefsOf(t).state[k('2026-12-28', unified)],
        const PersonalReminder.on(1),
      );
    });

    testWidgets(
      'выключить при включённом общем: «выключено», колокольчик только у этого срока',
      (t) async {
        await open(t, general: ReminderChoice.threeDays);
        await select(t, '2026-12-28');
        await t.tap(find.byKey(const Key('cal-reminder-switch')));
        await t.pumpAndSettle();
        expect(
          prefsOf(t).state[k('2026-12-28', unified)],
          const PersonalReminder.off(),
        );
        expect(subtitle(t), 'выключено');
        expect(
          find.descendant(
            of: find.byKey(Key('cal-list-2026-12-28-$unified')),
            matching: find.byKey(const Key('cal-bell-off')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(Key('cal-list-2026-12-25-$notice')),
            matching: find.byKey(const Key('cal-bell-on')),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'выбор «за 1 день», «в день срока» и возврат «как в настройках»',
      (t) async {
        await open(t);
        await select(t, '2026-12-28');
        Future<void> choose(String key) async {
          await tapVisible(t, find.byKey(const Key('cal-reminder-when')));
          await t.tap(find.byKey(Key(key)));
          await t.pumpAndSettle();
        }

        await choose('cal-choice-1');
        expect(
          subtitle(t),
          'за 1 день, 27$nb'
          'декабря в 10:00',
        );
        await choose('cal-choice-0');
        expect(
          subtitle(t),
          'в день срока, 28$nb'
          'декабря в 10:00',
        );
        expect(
          prefsOf(t).state[k('2026-12-28', unified)],
          const PersonalReminder.on(0),
        );
        await choose('cal-choice-inherit');
        expect(prefsOf(t).state, isEmpty);
        expect(subtitle(t), 'выключено в настройках');
      },
    );

    testWidgets(
      'выбор показывает отмеченный вариант и общий выбор «Настроек»',
      (t) async {
        await open(t, general: ReminderChoice.sevenDays);
        await select(t, '2026-12-28');
        await tapVisible(t, find.byKey(const Key('cal-reminder-when')));
        expect(find.text('Как в настройках (за 7 дней)'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('cal-choice-inherit')),
            matching: find.byIcon(Icons.check),
          ),
          findsOneWidget,
        );
        expect(find.text('За 1 день'), findsOneWidget);
        expect(find.text('За 3 дня'), findsOneWidget);
        expect(find.text('В день срока'), findsOneWidget);
      },
    );

    testWidgets(
      'система не разрешила уведомления: личное «включено» не записывается, видно причину',
      (t) async {
        await open(t, permission: ReminderPermission.denied);
        await select(t, '2026-12-28');
        await t.tap(find.byKey(const Key('cal-reminder-switch')));
        await t.pumpAndSettle();
        expect(prefsOf(t).state, isEmpty);
        expect(switchOn(t), isFalse);
        expect(find.text(remindersDeniedText), findsOneWidget);
      },
    );

    testWidgets('выключить личное «включено» не просит разрешения', (t) async {
      final o = await open(t, general: ReminderChoice.threeDays);
      await select(t, '2026-12-28');
      await t.tap(find.byKey(const Key('cal-reminder-switch')));
      await t.pumpAndSettle();
      expect(o.os.permissionRequests, 0);
    });
  });

  group('сумма и скрытие сумм', () {
    testWidgets('суммы видны, пока «Скрывать суммы» выключено', (t) async {
      await open(t);
      await select(t, '2026-12-28');
      expect(
        t.widget<Text>(find.byKey(const Key('cal-card-amount'))).data,
        '42${nb}091$nb₽',
      );
    });

    testWidgets(
      'со скрытыми суммами нет ни цифр суммы в карточке, ни в списке',
      (t) async {
        await open(t, hide: true);
        await select(t, '2026-12-28');
        expect(find.textContaining('42${nb}091'), findsNothing);
        expect(find.textContaining('15${nb}000'), findsNothing);
        expect(find.textContaining('091'), findsNothing);
      },
    );
  });

  group('пустые состояния', () {
    testWidgets('нет срока на выбранной дате: «В этот день сроков нет.»', (
      t,
    ) async {
      await open(t);
      await select(t, '2026-12-11');
      expect(find.text('В этот день сроков нет.'), findsOneWidget);
      expect(find.byKey(const Key('cal-reminder-switch')), findsNothing);
    });

    testWidgets('в окне нет сроков: список без строк, выбранной даты нет', (
      t,
    ) async {
      await open(
        t,
        arrange: (f) => when(() => f.api.calendar(any())).thenAnswer(
          (_) async => TaxCalendar.fromJson({
            'as_of': '2026-12-14',
            'filter': 'all',
            'to': '2027-06-14',
            'items': <Object>[],
            'disclaimer': taxDisclaimer,
          }),
        ),
      );
      expect(find.text('В этом окне сроков нет.'), findsOneWidget);
      expect(find.byKey(const Key('cal-selected-title')), findsNothing);
      expect(find.byKey(const Key('cal-more')), findsNothing);
    });

    testWidgets('нет даты данных: сообщение сервера вместо сетки', (t) async {
      await open(
        t,
        arrange: (f) => when(() => f.api.calendar(any())).thenAnswer(
          (_) async => TaxCalendar.fromJson({
            'as_of': null,
            'filter': 'all',
            'to': null,
            'items': <Object>[],
            'disclaimer': taxDisclaimer,
            'message': 'Данных пока нет.',
          }),
        ),
      );
      expect(find.text('Данных пока нет.'), findsOneWidget);
      expect(find.byKey(const Key('cal-month-title')), findsNothing);
    });
  });

  group('сетка и прокрутка', () {
    testWidgets('сегодня обведено, выбранная дата залита', (t) async {
      await open(t);
      BoxDecoration deco(String date) =>
          t
                  .widget<Container>(
                    find
                        .descendant(
                          of: find.byKey(Key('cal-day-$date')),
                          matching: find.byType(Container),
                        )
                        .first,
                  )
                  .decoration!
              as BoxDecoration;
      // сегодня 14 декабря: обведено, но не залито; выбран ближайший срок 25 декабря: залит
      expect(deco('2026-12-14').border, isNotNull);
      expect(deco('2026-12-14').color, isNull);
      expect(deco('2026-12-25').color, isNotNull);
      expect(deco('2026-12-25').border, isNull);
      expect(deco('2026-12-16').border, isNull);
      expect(deco('2026-12-16').color, isNull);
    });

    testWidgets('кнопка «вверх» есть на экране с длинным списком', (t) async {
      await open(t);
      expect(find.byType(ScrollToTopButton), findsOneWidget);
    });

    testWidgets('нажатие на строку списка выбирает дату и переключает месяц', (
      t,
    ) async {
      await open(t);
      await tapVisible(t, find.byKey(const Key('cal-more')));
      await tapVisible(
        t,
        find.byKey(
          const Key('cal-list-2027-03-25-Налог по УСН за год и декларация'),
        ),
      );
      expect(
        t.widget<Text>(find.byKey(const Key('cal-month-title'))).data,
        'Март 2027',
      );
      expect(
        t.widget<Text>(find.byKey(const Key('cal-card-amount'))).data,
        'около 15${nb}000$nb₽',
      );
    });
  });
}
