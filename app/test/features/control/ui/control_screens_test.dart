import 'package:app/core/network/api_error.dart';
import 'package:app/features/control/data/control_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show pumpShell;
import '../../../support/control_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';

// «Контроль учёта» через настоящее приложение: карточка на «Обзоре», список, находка, «Качество данных»; состояния, статусы, масштабы.

const String cashKey = 'cash_accumulates|cash|2026-09';
final Finder detailTitle = find.byKey(const Key('detail-title'));
final Finder summaryCard = find.byKey(const Key('control-summary-card'));

Future<void> openControl(
  WidgetTester tester,
  ControlFixture f, {
  double scale = 1,
  double width = 402,
}) async {
  await pumpShell(tester, control: f, textScale: scale, size: Size(width, 874));
  await tester.tap(find.byKey(const Key('nav-Ещё')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('open-control')));
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

/// Ленивый список строит строки по мере прокрутки: тянем вверх, пока нужный элемент не появится.
Future<void> scrollTo(WidgetTester tester, String key) async {
  for (var i = 0; i < 40 && find.byKey(Key(key)).evaluate().isEmpty; i++) {
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pump();
  }
  expect(find.byKey(Key(key)), findsOneWidget, reason: key);
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

void expectTitle(WidgetTester tester, String text) =>
    expect(tester.widget<Text>(detailTitle).data, text);

void main() {
  setUpAll(loadRoboto);

  group('карточка на «Обзоре»', () {
    testWidgets('есть важные: число и переход в «Контроль учёта»', (
      tester,
    ) async {
      final f = ControlFixture()..summaryReturns(2);
      await pumpShell(tester, control: f);
      expect(summaryCard, findsOneWidget);
      expect(find.text('2 важных замечания к учёту'), findsOneWidget);
      await tester.tap(summaryCard);
      await tester.pumpAndSettle();
      expectTitle(tester, 'Контроль учёта');
    });

    for (final c in [
      (1, '1 важное замечание к учёту'),
      (5, '5 важных замечаний к учёту'),
      (21, '21 важное замечание к учёту'),
    ]) {
      testWidgets('склонение: ${c.$1}', (tester) async {
        await pumpShell(
          tester,
          control: ControlFixture()..summaryReturns(c.$1),
        );
        expect(find.text(c.$2), findsOneWidget);
      });
    }

    testWidgets(
      'важных нет или запрос не удался: карточки нет, ошибок на «Обзоре» нет',
      (tester) async {
        await pumpShell(tester, control: ControlFixture()..summaryReturns(0));
        expect(summaryCard, findsNothing);
        await pumpShell(
          tester,
          control: ControlFixture()..summaryThrows(const ApiServerError(500)),
        );
        expect(summaryCard, findsNothing);
        expect(find.text('Повторить'), findsNothing);
      },
    );

    testWidgets('без ControlApi карточки нет', (tester) async {
      await pumpShell(tester);
      expect(summaryCard, findsNothing);
    });
  });

  group('список находок', () {
    testWidgets(
      'счётчики, находки по важности, строки «Качество данных» и скрытых',
      (tester) async {
        final f = ControlFixture();
        await openControl(tester, f);
        expectTitle(tester, 'Контроль учёта');
        for (final k in ['important', 'attention', 'info']) {
          expect(find.byKey(Key('counter-$k')), findsOneWidget);
        }
        expect(find.text('Важно'), findsWidgets);
        expect(find.text('Касса копится'), findsOneWidget);
        expect(find.text('Авансы поставщикам не закрыты'), findsOneWidget);
        expect(find.text('Возможные дубли проводок'), findsOneWidget);
        expect(find.byKey(const Key('control-quality')), findsOneWidget);
        expect(find.text('Показать скрытые и проверенные (1)'), findsOneWidget);
      },
    );

    testWidgets(
      'всё в порядке: текст вместо списка, «Качество данных» остаётся',
      (tester) async {
        final f = ControlFixture()..listReturns(sampleList(empty: true));
        await openControl(tester, f);
        expect(find.byKey(const Key('control-clear')), findsOneWidget);
        expect(
          find.text('Замечаний по проверенным правилам нет.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('control-quality')), findsOneWidget);
      },
    );

    testWidgets('данных у клиента ещё нет: текст, без счётчиков', (
      tester,
    ) async {
      final f = ControlFixture()
        ..listReturns(ControlList.fromJson(listJson(empty: true, asOf: null)));
      await openControl(tester, f);
      expect(find.byKey(const Key('control-nodata')), findsOneWidget);
      expect(find.byKey(const Key('counter-important')), findsNothing);
    });

    test('результат проверки: ok, issues и not_run читаются по-разному', () {
      final checks = ControlQuality.fromJson(qualityJson()).checks;
      final byId = {for (final c in checks) c.id: c};
      expect(byId['loader_control']!.ok, isTrue);
      expect(byId['loader_control']!.notRun, isFalse);
      expect(byId['recon_bank']!.ok, isFalse);
      expect(byId['recon_bank']!.notRun, isFalse);
      expect(byId['recon_osv']!.ok, isFalse);
      expect(byId['recon_osv']!.notRun, isTrue);
      // незнакомый результат не выдаётся за «без расхождений» и за «не проводилась»
      final odd = QualityCheck.fromJson({
        'id': 'x',
        'label': 'Проверка',
        'result': 'новое',
        'detail': '',
      });
      expect(odd.ok, isFalse);
      expect(odd.notRun, isFalse);
    });

    testWidgets('ошибка: «Повторить»', (tester) async {
      final f = ControlFixture()..listThrows(const ApiNetworkError());
      await openControl(tester, f);
      expect(find.text('Повторить'), findsOneWidget);
      f.listReturns(sampleList());
      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();
      expect(find.text('Касса копится'), findsOneWidget);
    });

    testWidgets('скрытые и проверенные: показать, вернуть в список', (
      tester,
    ) async {
      final f = ControlFixture();
      await openControl(tester, f);
      await tapKey(tester, 'control-resolved-toggle');
      verify(() => f.api.findings(includeResolved: true)).called(1);
      expect(find.text('Просроченная кредиторка'), findsOneWidget);
      expect(find.text('Скрыто'), findsOneWidget);
      await tapKey(tester, 'restore-overdue_payables|payables|2026-09');
      verify(
        () => f.api.setStatus(
          'overdue_payables|payables|2026-09',
          FindingStatus.open,
        ),
      ).called(1);
    });

    testWidgets('находка открывается по нажатию, запрос идёт по ключу', (
      tester,
    ) async {
      final f = ControlFixture();
      await openControl(tester, f);
      await tapKey(tester, 'finding-$cashKey');
      verify(() => f.api.finding(cashKey)).called(1);
      expectTitle(tester, 'Касса копится');
    });

    testWidgets('«Качество данных» открывает экран качества', (tester) async {
      await openControl(tester, ControlFixture());
      await tapKey(tester, 'control-quality');
      expectTitle(tester, 'Качество данных');
    });
  });

  group('находка', () {
    Future<void> openFinding(
      WidgetTester tester,
      ControlFixture f, {
      double scale = 1,
      double width = 402,
    }) async {
      await openControl(tester, f, scale: scale, width: width);
      await tapKey(tester, 'finding-$cashKey');
    }

    testWidgets('главное число, график, ключевые числа, вопрос бухгалтеру', (
      tester,
    ) async {
      await openFinding(tester, ControlFixture());
      expect(find.byKey(const Key('finding-headline')), findsOneWidget);
      expect(find.byKey(const Key('finding-chart')), findsOneWidget);
      expect(find.byKey(const Key('control-bar-апрель 2026')), findsOneWidget);
      expect(find.byKey(const Key('finding-facts')), findsOneWidget);
      expect(find.text('Прирост кассы'), findsOneWidget);
      expect(find.byKey(const Key('finding-question')), findsOneWidget);
      expect(find.byType(SelectableText), findsOneWidget);
    });

    testWidgets('«Отметить проверенным»: запрос и возврат к списку', (
      tester,
    ) async {
      final f = ControlFixture();
      await openFinding(tester, f);
      await tapKey(tester, 'mark-checked');
      verify(() => f.api.setStatus(cashKey, FindingStatus.checked)).called(1);
      expectTitle(tester, 'Контроль учёта');
    });

    testWidgets('«Скрыть»: запрос со статусом hidden', (tester) async {
      final f = ControlFixture();
      await openFinding(tester, f);
      await tapKey(tester, 'hide');
      verify(() => f.api.setStatus(cashKey, FindingStatus.hidden)).called(1);
    });

    testWidgets('сбой записи: сообщение, экран остаётся', (tester) async {
      final f = ControlFixture()..statusThrows(const ApiServerError(500));
      await openFinding(tester, f);
      await tapKey(tester, 'mark-checked');
      expect(find.text('Не удалось сохранить. Повторите.'), findsOneWidget);
      expectTitle(tester, 'Касса копится');
    });

    testWidgets('уже проверенная: слово статуса и «Вернуть в список»', (
      tester,
    ) async {
      final f = ControlFixture();
      when(() => f.api.finding(any()))
          .thenAnswer((_) async => sampleFinding(status: 'checked'));
      await openFinding(tester, f);
      expect(find.byKey(const Key('finding-status')), findsOneWidget);
      expect(find.text('Проверено'), findsOneWidget);
      expect(find.byKey(const Key('mark-checked')), findsNothing);
      await tapKey(tester, 'restore');
      verify(() => f.api.setStatus(cashKey, FindingStatus.open)).called(1);
    });

    testWidgets('находка без графика и фактов: только число и вопрос', (
      tester,
    ) async {
      final f = ControlFixture();
      when(() => f.api.finding(any()))
          .thenAnswer((_) async => ControlFinding.fromJson(findingJson()));
      await openFinding(tester, f);
      expect(find.byKey(const Key('finding-chart')), findsNothing);
      expect(find.byKey(const Key('finding-facts')), findsNothing);
      expect(find.byKey(const Key('finding-question')), findsOneWidget);
    });

    testWidgets('крупный шрифт: вместо столбцов таблица месяцев', (
      tester,
    ) async {
      await openFinding(tester, ControlFixture(), scale: 2);
      expect(find.byKey(const Key('control-bar-апрель 2026')), findsNothing);
      expect(find.text('апрель 2026'), findsOneWidget);
    });
  });

  group('«Качество данных»', () {
    Future<void> openQuality(
      WidgetTester tester,
      ControlFixture f, {
      double scale = 1,
    }) async {
      await openControl(tester, f, scale: scale);
      await tapKey(tester, 'control-quality');
    }

    testWidgets(
      'дата, источник, период, покрытие с подписью «N из M · P%», проверки, «вручную проверено»',
      (tester) async {
        await openQuality(tester, ControlFixture());
        expect(find.text('1С, выгрузка проводок'), findsOneWidget);
        expect(
          find.byKey(const Key('coverage-expenses_categorized')),
          findsOneWidget,
        );
        expect(find.text('80 из 100 · 80%'), findsOneWidget);
        expect(find.text('0 из 12 · 0%'), findsOneWidget);
        expect(
          find.text('Сверка загрузчика с книгой проводок'),
          findsOneWidget,
        );
        expect(find.text('Сверка с выпиской банка'), findsOneWidget);
        // сверка без данных: строка называет это прямо и не выдаётся ни за «без расхождений», ни за «есть расхождения»
        expect(find.text('Сверка с оборотной ведомостью'), findsOneWidget);
        expect(find.text('Сверка не проводилась: нет данных'), findsOneWidget);
        expect(find.text('Вручную проверено 1 из 3'), findsOneWidget);
      },
    );

    testWidgets('пустой ответ: нет строк покрытия, сообщение вместо проверок', (
      tester,
    ) async {
      final f = ControlFixture()..qualityReturns(sampleQuality(empty: true));
      await openQuality(tester, f);
      expect(find.byKey(const Key('quality-coverage')), findsNothing);
      expect(find.text('Сверка не проводилась: нет данных.'), findsOneWidget);
    });

    testWidgets('ошибка: «Повторить»', (tester) async {
      final f = ControlFixture();
      await openControl(tester, f);
      f.qualityThrows(const ApiServerError(500));
      await tapKey(tester, 'control-quality');
      expect(find.text('Повторить'), findsOneWidget);
    });
  });

  group('крупный шрифт и узкий экран', () {
    for (final scale in [1.0, 2.0, 3.1176]) {
      testWidgets(
        'список 320 pt, масштаб $scale: ничего не обрезано, цели не меньше 44 pt',
        (tester) async {
          await openControl(tester, ControlFixture(), scale: scale, width: 320);
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, 320);
          for (final key in [
            'finding-$cashKey',
            'control-quality',
            'control-resolved-toggle',
            'counter-important',
          ]) {
            final finder = find.byKey(Key(key));
            await tester.ensureVisible(finder);
            expect(
              tester.getSize(finder).height,
              greaterThanOrEqualTo(44),
              reason: key,
            );
          }
        },
      );

      testWidgets(
        'находка 320 pt, масштаб $scale: ничего не обрезано, кнопки не меньше 44 pt',
        (tester) async {
          await openControl(tester, ControlFixture(), scale: scale, width: 320);
          await scrollTo(tester, 'finding-$cashKey');
          await tester.tap(find.byKey(const Key('finding-$cashKey')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('finding-headline')), findsOneWidget);
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, 320);
          for (final key in ['mark-checked', 'hide']) {
            await scrollTo(tester, key);
            expect(
              tester.getSize(find.byKey(Key(key))).height,
              greaterThanOrEqualTo(44),
              reason: key,
            );
          }
        },
      );

      testWidgets('качество 320 pt, масштаб $scale: ничего не обрезано', (
        tester,
      ) async {
        await openControl(tester, ControlFixture(), scale: scale, width: 320);
        await tapKey(tester, 'control-quality');
        expect(tester.takeException(), isNull);
        expectNothingClipped(tester, 320);
      });
    }
  });

  group('разбор ответов', () {
    test('незнакомая важность и статус читаются безопасно', () {
      final f = ControlFinding.fromJson({
        ...findingJson(),
        'importance': 'critical',
        'status': 'archived',
      });
      expect(f.importance, Importance.info);
      expect(f.status, FindingStatus.open);
    });

    test('нет обязательного ключа или не тот тип: ответ повреждён', () {
      expect(
        () => ControlList.fromJson(listJson()..remove('counts')),
        throwsA(isA<ApiBadResponse>()),
      );
      expect(
        () => ControlList.fromJson({...listJson(), 'findings': 'x'}),
        throwsA(isA<ApiBadResponse>()),
      );
      expect(
        () => ControlFinding.fromJson(findingJson()..['title'] = 5),
        throwsA(isA<ApiBadResponse>()),
      );
      expect(
        () => ControlQuality.fromJson(qualityJson()..remove('manual')),
        throwsA(isA<ApiBadResponse>()),
      );
      expect(
        () => ControlFinding.fromJson(
          findingJson(full: true)..['chart'] = {'title': 'x'},
        ),
        throwsA(isA<ApiBadResponse>()),
      );
    });
  });
}
