import 'package:app/app/theme.dart';
import 'package:app/features/chat/data/chat_models.dart';
import 'package:app/features/chat/ui/chat_bubbles.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/money_fixture.dart' show moneyDisclaimer;
import '../../../support/roboto.dart';

// Оговорка прогноза в ответе чата: приходит отдельным полем `disclaimer`, показывается в пузыре и читается вслух; у остальных ответов поля нет.

const _text = moneyDisclaimer;

Map<String, dynamic> _json({String? disclaimer}) => {
  'status': 'ok',
  'intent': 'balance_forecast',
  'title': 'Показываю: прогноз остатка на 30 дней',
  'headline': {
    'label': 'Остаток на конец горизонта',
    'value': 'от 100 ₽ до 200 ₽',
  },
  'notes': <String>[],
  'items': <Object>[],
  'disclaimer': ?disclaimer,
};

void main() {
  setUpAll(loadRoboto);

  test('поле разбирается; без поля пусто', () {
    expect(ChatAnswer.fromJson(_json(disclaimer: _text)).disclaimer, _text);
    expect(ChatAnswer.fromJson(_json()).disclaimer, isEmpty);
  });

  test('читается вслух последней фразой', () {
    final spoken = answerReadout(ChatAnswer.fromJson(_json(disclaimer: _text)));
    expect(spoken, endsWith('специалиста.'));
    expect(spoken, contains('может ошибаться'));
    expect(
      answerReadout(ChatAnswer.fromJson(_json())),
      isNot(contains('может ошибаться')),
    );
  });

  testWidgets(
    'показывается в пузыре, когда есть, и не показывается, когда нет',
    (t) async {
      for (final withText in [true, false]) {
        await t.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(
              body: ChatAnswerBubble(
                answer: ChatAnswer.fromJson(
                  _json(disclaimer: withText ? _text : null),
                ),
              ),
            ),
          ),
        );
        expect(find.text(_text), withText ? findsOneWidget : findsNothing);
      }
    },
  );
}
