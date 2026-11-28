import 'package:app/app/brand/hero_stage.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/state/section.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/overview/ui/hero_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';

// Содержимое карточки компании не пропадает при обновлении (8Л). На записи iPhone 402 × 874 через ≈ 2 с после посадки карточки, пока
// шёл набор цифр, название, плитки и логотип исчезали на ≈ 0,5 с (пустая бирюзовая форма), потом появлялись сразу с итоговыми числами.
// Причина: слой приветствия снова рисовал непрозрачную форму поверх карточки, когда оканчивалось свечение по краю (передача формы, см.
// `collapse_handoff_test.dart`), и смена типа родителя содержимого при той же передаче пересоздавала его. Здесь: последовательности
// состояний секции «загружено → обновляется → загружено (другие значения)» и «загружено → обновляется → ошибка», кадр за кадром (шаг
// 16 мс): на каждом кадре есть название и все плитки, они не пересоздаются (тот же элемент), набор цифр не стартует заново, а другое
// значение подставляется плавно за время не больше 400 мс. Названия и суммы выдуманные.

const String _company = 'ООО Ромашка';
const Duration _frame = Duration(milliseconds: 16);

HighlightTile _tile(String id, String value, {String caption = 'подпись'}) =>
    HighlightTile(
      id: id,
      value: value,
      caption: caption,
      tone: HighlightTone.neutral,
      target: HighlightTarget.balance,
    );

Highlights _data(List<String> values) => Highlights(
  asOf: CalendarDate(2026, 11, 14),
  tiles: [for (var i = 0; i < values.length; i++) _tile('t$i', values[i])],
);

// Переходы секции берутся у самого `Section` (`started`, `loaded`, `failed`), а не собираются руками: сохранение прежних данных при
// обновлении и при ошибке проверяется вместе с карточкой.
Section<Highlights> _loaded(List<String> values) =>
    const Section<Highlights>().loaded(_data(values));
Section<Highlights> _refreshing(List<String> values) =>
    _loaded(values).started();
const List<String> _first = [
  '20 дней',
  '855 000 ₽',
  '1 200 000 ₽',
  '610 000 ₽',
];
const List<String> _second = [
  '21 день',
  '920 000 ₽',
  '1 530 000 ₽',
  '620 000 ₽',
];

class _Rig {
  _Rig(this.tester, this.section, {required this.stage});

  final WidgetTester tester;
  final ValueNotifier<Section<Highlights>> section;
  final HeroStage? stage;

  Finder value(int i) => find.byKey(Key('hero-value-t$i'));
  Finder get skeleton => find.byKey(const Key('hero-skeleton'));
  Finder get title =>
      stage == null ? find.byKey(const Key('hero-title')) : find.text(_company);

  String text(int i) => tester.widget<Text>(value(i)).data!;
  double alpha(int i) => tester.widget<Text>(value(i)).style!.color!.a;
  double titleAlpha() => tester.widget<Text>(title).style!.color!.a;

  Future<void> frames(int n, void Function(int frame) each) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(_frame);
      each(i);
    }
  }
}

Future<_Rig> _pump(
  WidgetTester tester,
  Section<Highlights> start, {
  HeroStage? stage,
}) async {
  tester.view.physicalSize = const Size(402, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final notifier = ValueNotifier<Section<Highlights>>(start);
  addTearDown(notifier.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.dark),
      home: Scaffold(
        body: ValueListenableBuilder<Section<Highlights>>(
          valueListenable: notifier,
          builder: (context, section, _) => OverviewHeroCard(
            key: const Key('hero-card'),
            section: section,
            companyName: _company,
            stage: stage,
            onOpen: (_) {},
          ),
        ),
      ),
    ),
  );
  return _Rig(tester, notifier, stage: stage);
}

void _enableMotion() {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
}

int _digits(String s) => int.parse(s.replaceAll(RegExp(r'[^0-9]'), ''));

void main() {
  setUpAll(loadRoboto);

  group('загружено → обновляется → загружено (другие значения)', () {
    testWidgets(
      'на каждом кадре есть название и все плитки, элементы те же, перерисованное значение доходит до нового за ≤ 400 мс',
      (tester) async {
        _enableMotion();
        final rig = await _pump(tester, _loaded(_first));
        await tester.pump(
          const Duration(milliseconds: 400),
        ); // первое появление
        final ids = [for (var i = 0; i < 4; i++) tester.element(rig.value(i))];
        final titleElement = tester.element(rig.title);
        for (var i = 0; i < 4; i++) {
          expect(rig.text(i), _first[i]);
          expect(rig.alpha(i), 1.0);
        }

        void everyFrame(int frame) {
          expect(
            rig.skeleton,
            findsNothing,
            reason: 'кадр $frame: заглушки нет',
          );
          expect(rig.titleAlpha(), 1.0, reason: 'кадр $frame: название');
          expect(
            tester.element(rig.title),
            same(titleElement),
            reason: 'кадр $frame: название не пересоздано',
          );
          for (var i = 0; i < 4; i++) {
            expect(rig.alpha(i), 1.0, reason: 'кадр $frame: плитка $i видна');
            expect(
              tester.element(rig.value(i)),
              same(ids[i]),
              reason: 'кадр $frame: плитка $i не пересоздана',
            );
          }
        }

        // обновляется, значения те же: ничего не стартует заново и не прерывается
        rig.section.value = _refreshing(_first);
        await rig.frames(10, (frame) {
          everyFrame(frame);
          for (var i = 0; i < 4; i++) {
            expect(
              rig.text(i),
              _first[i],
              reason: 'кадр $frame: набор не заново',
            );
          }
        });

        // пришли другие значения: плавный переход от показанного к новому
        rig.section.value = rig.section.value.loaded(_data(_second));
        var settledAt = -1;
        final seen = <List<String>>[];
        await rig.frames(30, (frame) {
          everyFrame(frame);
          seen.add([for (var i = 0; i < 4; i++) rig.text(i)]);
          if (settledAt < 0 &&
              [for (var i = 0; i < 4; i++) rig.text(i)].toString() ==
                  _second.toString()) {
            settledAt = frame;
          }
        });
        expect(
          settledAt,
          greaterThanOrEqualTo(0),
          reason: 'дошло до новых значений',
        );
        expect((settledAt + 1) * 16, lessThanOrEqualTo(400));
        // промежуточные числа лежат между прежним и новым и не уходят к нулю
        for (final frame in seen) {
          for (final i in [1, 2, 3]) {
            final n = _digits(frame[i]);
            expect(
              n,
              inInclusiveRange(_digits(_first[i]), _digits(_second[i])),
            );
          }
        }
        expect(
          seen.any((f) => f[1] != _first[1] && f[1] != _second[1]),
          isTrue,
          reason: 'был хотя бы один промежуточный кадр (переход, а не прыжок)',
        );
        // и после перехода всё на месте
        for (var i = 0; i < 4; i++) {
          expect(rig.text(i), _second[i]);
        }
      },
    );

    testWidgets(
      'то же значение в новом ответе: ничего не меняется ни на одном кадре',
      (tester) async {
        _enableMotion();
        final rig = await _pump(tester, _loaded(_first));
        await tester.pump(const Duration(milliseconds: 400));
        final ids = [for (var i = 0; i < 4; i++) tester.element(rig.value(i))];
        rig.section.value = _refreshing(_first);
        await tester.pump(_frame);
        rig.section.value = rig.section.value.loaded(_data(_first));
        await rig.frames(30, (frame) {
          for (var i = 0; i < 4; i++) {
            expect(rig.text(i), _first[i], reason: 'кадр $frame');
            expect(rig.alpha(i), 1.0);
            expect(tester.element(rig.value(i)), same(ids[i]));
          }
        });
      },
    );
  });

  group('переход числа не перезапускается пересборкой', () {
    testWidgets(
      'во время перехода приходят пересборки с теми же значениями (обновление / загружено по кадрам): доходит до нового за ≤ 400 мс',
      (tester) async {
        _enableMotion();
        final rig = await _pump(tester, _loaded(_first));
        await tester.pump(const Duration(milliseconds: 400));
        rig.section.value = _refreshing(_first).loaded(_data(_second));
        var settled = -1;
        await rig.frames(30, (frame) {
          // чередуем состояния с одними и теми же данными: карточка пересобирается на каждом кадре
          rig.section.value = frame.isEven
              ? _refreshing(_second)
              : _loaded(_second);
          if (settled < 0 && rig.text(1) == _second[1]) settled = frame;
        });
        expect(settled, greaterThanOrEqualTo(0));
        expect((settled + 1) * 16, lessThanOrEqualTo(400));
      },
    );

    testWidgets(
      'другое значение приходит посреди набора цифр: набор идёт дальше к новому значению без скачка к старому итогу',
      (tester) async {
        _enableMotion();
        final stage = HeroStage()..reveal.value = 0.84;
        final rig = await _pump(tester, _loaded(_first), stage: stage);
        await tester.pump(_frame);
        final before = _digits(rig.text(1));
        expect(before, greaterThan(0));
        expect(before, lessThan(_digits(_first[1])), reason: 'набор ещё идёт');
        rig.section.value = _refreshing(_first).loaded(_data(_second));
        await tester.pump(_frame);
        final after = _digits(rig.text(1));
        expect(after, greaterThanOrEqualTo(before), reason: 'не назад');
        expect(
          after,
          lessThanOrEqualTo((before * 1.2).round()),
          reason: 'без скачка к итогу старого значения',
        );
      },
    );
  });

  group('загружено → обновляется → ошибка', () {
    testWidgets(
      'данные не стираются ни на одном кадре: плитки, значения и название на месте, заглушки нет',
      (tester) async {
        _enableMotion();
        final rig = await _pump(tester, _loaded(_first));
        await tester.pump(const Duration(milliseconds: 400));
        final ids = [for (var i = 0; i < 4; i++) tester.element(rig.value(i))];
        void everyFrame(int frame) {
          expect(rig.skeleton, findsNothing, reason: 'кадр $frame');
          expect(rig.titleAlpha(), 1.0, reason: 'кадр $frame: название');
          for (var i = 0; i < 4; i++) {
            expect(rig.text(i), _first[i], reason: 'кадр $frame: плитка $i');
            expect(rig.alpha(i), 1.0);
            expect(tester.element(rig.value(i)), same(ids[i]));
          }
          expect(find.byKey(const Key('hero-date')), findsOneWidget);
        }

        rig.section.value = _refreshing(_first);
        await rig.frames(10, everyFrame);
        rig.section.value = rig.section.value.failed(SectionFailure.network);
        await rig.frames(30, everyFrame);
        // повторная попытка после ошибки: опять обновляется, потом удалось
        rig.section.value = _refreshing(_first);
        await rig.frames(10, everyFrame);
        rig.section.value = rig.section.value.loaded(_data(_first));
        await rig.frames(10, everyFrame);
      },
    );
  });

  group('после схлопывания (сцена приветствия)', () {
    testWidgets(
      'передача формы и конец проявления посреди набора цифр: содержимое не пересоздаётся, не гаснет, цифры идут вперёд; обновление поверх не сбрасывает набор',
      (tester) async {
        _enableMotion();
        final stage = HeroStage()..reveal.value = -1;
        final rig = await _pump(tester, _loaded(_first), stage: stage);
        // до SH всё скрыто
        expect(rig.titleAlpha(), 0);
        // SH: проявление идёт, фон рисует карточка по данным слоя (форма), потом обычный фон; в конце сцена отпускает карточку
        const total = 2.2;
        var seconds = 0.0;
        List<Element>? ids;
        Element? titleElement;
        var lastDigits = -1;
        var frame = 0;
        while (seconds <= total) {
          stage.reveal.value = seconds;
          // свечение по краю кончается раньше конца набора цифр: форма карточки становится обычным фоном посреди набора
          stage.bloom.value = seconds < 1.2
              ? BloomPaint(
                  rect: const Rect.fromLTWH(16, 20, 370, 220),
                  radius: 24,
                )
              : null;
          // обновление приходит посреди набора: после передачи формы, до его конца
          if (frame == 80) rig.section.value = _refreshing(_first);
          if (frame == 90) rig.section.value = _loaded(_first);
          await tester.pump(_frame);
          if (seconds >= 1.0) {
            // плитки уже появились: дальше их не пересоздают ни передача формы, ни обновление
            ids ??= [for (var i = 0; i < 4; i++) tester.element(rig.value(i))];
            titleElement ??= tester.element(rig.title);
            expect(rig.titleAlpha(), 1.0, reason: 'кадр $frame: название');
            expect(tester.element(rig.title), same(titleElement));
            for (var i = 0; i < 4; i++) {
              expect(
                rig.alpha(i),
                greaterThan(0.0),
                reason: 'кадр $frame: плитка $i',
              );
              expect(
                tester.element(rig.value(i)),
                same(ids[i]),
                reason: 'кадр $frame: плитка $i',
              );
            }
            final n = _digits(rig.text(1));
            expect(
              n,
              greaterThanOrEqualTo(lastDigits),
              reason: 'кадр $frame: набор не сброшен',
            );
            lastDigits = n;
          }
          seconds += 0.016;
          frame++;
        }
        // сцена отпустила карточку (конец схлопывания): содержимое на месте с первого кадра, без нового появления
        stage.reveal.value = null;
        stage.bloom.value = null;
        stage.landing.value = null;
        await tester.pump(_frame);
        expect(rig.titleAlpha(), 1.0);
        for (var i = 0; i < 4; i++) {
          expect(
            rig.alpha(i),
            1.0,
            reason: 'плитка $i сразу после конца схлопывания',
          );
          expect(rig.text(i), _first[i]);
          expect(tester.element(rig.value(i)), same(ids![i]));
        }
        await rig.frames(20, (f) {
          for (var i = 0; i < 4; i++) {
            expect(rig.alpha(i), 1.0, reason: 'кадр $f');
          }
        });
      },
    );
  });
}
